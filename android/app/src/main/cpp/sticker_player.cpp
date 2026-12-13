// Plays many animated WebPs at once, for lib/src/widgets/sticker_player.dart.
//
// Flutter decodes all animated images on a single thread and uploads every
// frame on its own. Here, the frames of all stickers are decoded on several
// threads, into a single image.

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <string>
#include <thread>
#include <vector>

#include <sys/resource.h>
#include <unistd.h>

#include "src/webp/demux.h"

#define EXPORT extern "C" __attribute__((visibility("default"), used))

namespace {

struct Player {
    std::string path;
    bool opened = false;
    std::vector<char> file; // Used by the decoder
    WebPAnimDecoder *decoder = nullptr;
    WebPAnimInfo info{};
    uint8_t *frame = nullptr; // Owned by the decoder
    int duration = 0;         // Of the current frame
    int end = 0;              // Of the current frame, since the start of the animation
    int left = 0;             // Time until the next frame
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

bool decodeNext(Player &player) {
    if (!WebPAnimDecoderHasMoreFrames(player.decoder)) {
        WebPAnimDecoderReset(player.decoder);
        player.end = 0;
    }
    const int start = player.end;
    if (!WebPAnimDecoderGetNext(player.decoder, &player.frame, &player.end)) {
        WebPAnimDecoderDelete(player.decoder);
        player.decoder = nullptr;
        player.frame = nullptr;
        return false;
    }
    player.duration = std::max(player.end - start, 10);
    return true;
}

void advance(Player &player, int elapsed) {
    if (!player.opened) open(player);
    if (player.decoder == nullptr) return;
    if (player.frame == nullptr) {
        if (decodeNext(player)) player.left = player.duration;
        return;
    }
    player.left -= elapsed;
    // Frames due soon are shown now, so that stickers of the same speed end up changing at the same time.
    for (int decoded = 0; player.left <= std::min(player.duration / 2, 20); decoded++) {
        if (decoded == 4) {
            // Too slow to keep up, so it plays slower instead.
            player.left = player.duration;
            return;
        }
        if (!decodeNext(player)) return;
        player.left += player.duration;
    }
}

/** Draws the frame of [player] in the [size]x[size] square at [target]. */
void draw(const Player &player, uint8_t *target, int size, int stride) {
    const int width = static_cast<int>(player.info.canvas_width);
    const int height = static_cast<int>(player.info.canvas_height);
    if (player.frame != nullptr && width == size && height == size) {
        for (int y = 0; y < size; y++) memcpy(target + y * stride, player.frame + y * size * 4, size * 4);
        return;
    }
    for (int y = 0; y < size; y++) memset(target + y * stride, 0, size * 4);
    if (player.frame == nullptr || width < 2 || height < 2) return;

    // Bilinear, with positions in 1/256 of a pixel.
    const float scale = static_cast<float>(size) / static_cast<float>(std::max(width, height));
    const int outWidth = static_cast<int>(width * scale), outHeight = static_cast<int>(height * scale);
    target += (size - outHeight) / 2 * stride + (size - outWidth) / 2 * 4;
    const auto position = [scale](int i, int length) {
        return std::clamp(static_cast<int>(((i + .5f) / scale - .5f) * 256), 0, (length - 1) * 256 - 1);
    };
    for (int y = 0; y < outHeight; y++) {
        const int top = position(y, height), bottomWeight = top & 255;
        const uint8_t *row = player.frame + (top >> 8) * width * 4, *nextRow = row + width * 4;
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

// Pixels of the last two calls of sticker_players_render.
std::vector<uint8_t> buffers[2];
int currentBuffer = 0;

} // namespace

/** Prepares playing the file at [path]. It's only opened when rendered. */
EXPORT Player *sticker_player_new(const uint8_t *path, int32_t length) {
    auto *player = new Player();
    player->path.assign(reinterpret_cast<const char *>(path), length);
    return player;
}

EXPORT void sticker_player_delete(Player *player) {
    WebPAnimDecoderDelete(player->decoder);
    delete player;
}

/**
 * Moves the [players] forward by [elapsed] milliseconds, and draws them in squares of [size] pixels, in rows of
 * [columns]. Must not be called by several threads at the same time.
 *
 * @param next Set to the number of milliseconds until a player shows another frame.
 * @return The RGBA pixels, valid until the end of the next call.
 */
EXPORT const uint8_t *sticker_players_render(
        Player **players, int32_t count, int32_t elapsed, int32_t size, int32_t columns, int32_t *next) {
    const int rows = (count + columns - 1) / columns;
    const int stride = columns * size * 4;
    currentBuffer = 1 - currentBuffer;
    auto &pixels = buffers[currentBuffer];
    pixels.resize(static_cast<size_t>(stride) * rows * size);

    std::atomic<int> index{0};
    // Drawing the app comes before playing stickers, but not before showing them at all.
    const int priority = players[0]->opened ? 10 : 0;
    const auto work = [&] {
        setpriority(PRIO_PROCESS, gettid(), priority);
        for (int i; (i = index++) < count;) {
            advance(*players[i], elapsed);
            draw(*players[i], pixels.data() + i / columns * size * stride + i % columns * size * 4, size, stride);
        }
    };
    std::vector<std::thread> threads;
    for (int i = 0; i < std::min(4, count); i++) threads.emplace_back(work);
    for (auto &thread: threads) thread.join();

    *next = 1000;
    for (int i = 0; i < count; i++) {
        if (players[i]->frame != nullptr) *next = std::min(*next, players[i]->left);
    }
    return pixels.data();
}
