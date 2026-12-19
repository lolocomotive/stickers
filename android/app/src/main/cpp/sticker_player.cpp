// Plays many animated WebPs at once, for lib/src/widgets/sticker_player.dart.
//
// Flutter decodes all animated images on a single thread and uploads every
// frame on its own. Here, frames are decoded on several threads, and those of a
// few stickers are put into a single image.

#include <algorithm>
#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <deque>
#include <fstream>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include <sys/resource.h>
#include <unistd.h>

#include "draw_fitted.h"
#include "src/webp/demux.h"

#define EXPORT extern "C" __attribute__((visibility("default"), used))

void drawFitted(const uint8_t *pixels, int width, int height, uint8_t *target, int size, int stride) {
    if (width == size && height == size) {
        for (int y = 0; y < size; y++) memcpy(target + y * stride, pixels + y * size * 4, size * 4);
        return;
    }
    for (int y = 0; y < size; y++) memset(target + y * stride, 0, size * 4);
    if (width < 2 || height < 2) return;

    // Bilinear, with positions in 1/256 of a pixel.
    const float scale = static_cast<float>(size) / static_cast<float>(std::max(width, height));
    const int outWidth = static_cast<int>(width * scale), outHeight = static_cast<int>(height * scale);
    target += (size - outHeight) / 2 * stride + (size - outWidth) / 2 * 4;
    const auto position = [scale](int i, int length) {
        return std::clamp(static_cast<int>(((i + .5f) / scale - .5f) * 256), 0, (length - 1) * 256 - 1);
    };
    for (int y = 0; y < outHeight; y++) {
        const int top = position(y, height), bottomWeight = top & 255;
        const uint8_t *row = pixels + (top >> 8) * width * 4, *nextRow = row + width * 4;
        for (int x = 0; x < outWidth; x++) {
            const int left = position(x, width), rightWeight = left & 255;
            const uint8_t *a = row + (left >> 8) * 4, *b = nextRow + (left >> 8) * 4;
            for (int c = 0; c < 4; c++) {
                const int above = a[c] * (256 - rightWeight) + a[c + 4] * rightWeight;
                const int below = b[c] * (256 - rightWeight) + b[c + 4] * rightWeight;
                target[y * stride + x * 4 + c] = (above * (256 - bottomWeight) + below * bottomWeight) >> 16;
            }
        }
    }
}

namespace {

struct Player {
    std::string path;
    bool opened = false;
    std::vector<char> file; // Used by the decoder
    WebPAnimDecoder *decoder = nullptr;
    WebPAnimInfo info{};
    uint8_t *frame = nullptr; // Owned by the decoder
    int end = 0;              // Of the current frame, since the start of the animation
};

void open(Player &player) {
    player.opened = true;
    std::ifstream stream(player.path, std::ios::binary | std::ios::ate);
    if (!stream) return;
    player.file.resize(stream.tellg());
    stream.seekg(0);
    stream.read(player.file.data(), static_cast<std::streamsize>(player.file.size()));
    const WebPData data = {reinterpret_cast<const uint8_t *>(player.file.data()), player.file.size()};
    WebPAnimDecoderOptions options;
    WebPAnimDecoderOptionsInit(&options);
    options.color_mode = MODE_rgbA; // Premultiplied, as expected by Flutter
    player.decoder = WebPAnimDecoderNew(&data, &options);
    if (player.decoder != nullptr) WebPAnimDecoderGetInfo(player.decoder, &player.info);
}

/** Returns the duration of the next frame in milliseconds, or 0 if it can't be decoded. */
int decodeNext(Player &player) {
    if (!player.opened) open(player);
    if (player.decoder == nullptr) return 0;
    if (!WebPAnimDecoderHasMoreFrames(player.decoder)) {
        WebPAnimDecoderReset(player.decoder);
        player.end = 0;
    }
    const int start = player.end;
    if (!WebPAnimDecoderGetNext(player.decoder, &player.frame, &player.end)) {
        WebPAnimDecoderDelete(player.decoder);
        player.decoder = nullptr;
        player.frame = nullptr;
        return 0;
    }
    return std::max(player.end - start, 10);
}

constexpr int kMaxCount = 4;

/** The next frames of a few players. The first fields are read by Dart. */
struct Job {
    uint8_t *pixels;
    int32_t durations[kMaxCount];
    Player *players[kMaxCount];
    int count, size;
    int64_t port;
    std::atomic<int> left;
};

// Same layout as Dart_CObject in dart_native_api.h, for integers.
struct Message {
    int32_t type = 3; // Dart_CObject_kInt64
    int64_t value[5] = {};
};

bool (*post)(int64_t port, Message *message) = nullptr;

void deleteJob(Job *job) {
    delete[] job->pixels;
    delete job;
}

// Never destroyed, as the threads still use them when the process exits, which could then wait for them forever.
auto &mutex = *new std::mutex();
auto &added = *new std::condition_variable();
auto &tasks = *new std::deque<std::pair<Job *, int>>();

[[noreturn]] void work() {
    // Drawing the app comes first.
    setpriority(PRIO_PROCESS, gettid(), 10);
    while (true) {
        std::unique_lock<std::mutex> lock(mutex);
        added.wait(lock, [] { return !tasks.empty(); });
        const auto [job, i] = tasks.front();
        tasks.pop_front();
        lock.unlock();

        job->durations[i] = decodeNext(*job->players[i]);
        if (job->durations[i] > 0) {
            const Player &player = *job->players[i];
            drawFitted(player.frame, static_cast<int>(player.info.canvas_width),
                       static_cast<int>(player.info.canvas_height), job->pixels + i * job->size * 4, job->size,
                       job->count * job->size * 4);
        }
        if (--job->left > 0) continue;
        Message message;
        message.value[0] = reinterpret_cast<int64_t>(job);
        // Fails once the app is closed.
        if (!post(job->port, &message)) deleteJob(job);
    }
}

} // namespace

/** Prepares playing the file at [path]. It's only opened when decoded. */
EXPORT Player *sticker_player_new(const uint8_t *path, int32_t length) {
    auto *player = new Player();
    player->path.assign(reinterpret_cast<const char *>(path), length);
    return player;
}

/** Must not be called while the player is being decoded. */
EXPORT void sticker_player_delete(Player *player) {
    WebPAnimDecoderDelete(player->decoder);
    delete player;
}

/**
 * Decodes the next frame of up to 4 [players], which must not be being decoded already, and draws them next to each
 * other in squares of [size] pixels. Then sends the address of the returned job to [port], using [postCObject].
 */
EXPORT Job *sticker_players_decode(
        Player **players, int32_t count, int32_t size, int64_t port, bool (*postCObject)(int64_t, Message *)) {
    auto *job = new Job();
    job->pixels = new uint8_t[static_cast<size_t>(count) * size * size * 4];
    std::copy_n(players, count, job->players);
    job->count = count;
    job->size = size;
    job->port = port;
    job->left = count;

    std::lock_guard<std::mutex> lock(mutex);
    if (post == nullptr) {
        post = postCObject;
        const int threads = std::clamp(static_cast<int>(std::thread::hardware_concurrency()) / 2, 1, 4);
        for (int i = 0; i < threads; i++) std::thread(work).detach();
    }
    for (int i = 0; i < count; i++) tasks.emplace_back(job, i);
    added.notify_all();
    return job;
}

EXPORT void sticker_job_delete(Job *job) {
    deleteJob(job);
}
