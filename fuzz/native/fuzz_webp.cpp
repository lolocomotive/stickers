// Plays animated stickers, and encodes them again with something drawn over them.

#include <condition_variable>
#include <cstring>
#include <mutex>
#include <vector>

#include "common.h"

// The types only matter to sticker_player.cpp.
extern "C" {
void sticker_free(void *pointer);
uint8_t *sticker_add_overlay(const uint8_t *webp, int32_t webpSize, const uint8_t *overlay, int32_t maxBytes,
                             TaskState *state, int32_t *size);
void *sticker_player_new(const uint8_t *path, int32_t length);
void sticker_player_delete(void *player);
void *sticker_players_decode(void **players, int32_t count, int32_t size, int64_t port, bool (*post)(int64_t, void *));
void sticker_job_delete(void *job);
}

namespace {

std::mutex mutex;
std::condition_variable changed;
bool isDecoded = false;

/** Called from the thread of the player, instead of sending a message to Dart. */
bool onDecoded(int64_t, void *) {
    std::lock_guard<std::mutex> lock(mutex);
    isDecoded = true;
    changed.notify_all();
    return true;
}

void play(const char *path, int frames, int size) {
    void *players[2];
    for (auto &player: players) {
        player = sticker_player_new(reinterpret_cast<const uint8_t *>(path), static_cast<int32_t>(strlen(path)));
    }
    for (int i = 0; i < frames; i++) {
        isDecoded = false;
        void *job = sticker_players_decode(players, 2, size, 0, onDecoded);
        std::unique_lock<std::mutex> lock(mutex);
        changed.wait(lock, [] { return isDecoded; });
        lock.unlock();
        sticker_job_delete(job);
    }
    for (void *player: players) sticker_player_delete(player);
}

} // namespace

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    const WebPData webp = {data, size};
    WebPDemuxer *demuxer = WebPDemux(&webp);
    if (demuxer == nullptr) return 0;
    const int64_t pixels = static_cast<int64_t>(WebPDemuxGetI(demuxer, WEBP_FF_CANVAS_WIDTH))
                           * WebPDemuxGetI(demuxer, WEBP_FF_CANVAS_HEIGHT);
    const int frames = static_cast<int>(WebPDemuxGetI(demuxer, WEBP_FF_FRAME_COUNT));
    WebPDemuxDelete(demuxer);
    // Large ones are just slow.
    if (pixels * frames > 1'000'000) return 0;

    Choices choices(data, size);
    play(writeInput(data, size), std::min(frames + 1, 8), choices.number(1, 200));

    // Encoding takes most of the time, especially when it has to fit.
    if (frames > 6 || choices.number(0, 49) > 0) return 0;
    std::vector<uint8_t> overlay;
    if (choices.number(0, 1) == 1) {
        overlay.resize(static_cast<size_t>(kStickerSize) * kStickerSize * 4);
        for (size_t i = 0; i < overlay.size() / 2; i += 4) {
            overlay[i + 3] = static_cast<uint8_t>(i >> 9);
            overlay[i] = overlay[i + 3] / 2; // Premultiplied
        }
    }
    const int maxBytes = choices.number(0, 3) == 0 ? choices.number(20, 500) * 1024 : 0;
    TaskState state{};
    int32_t length = 0;
    uint8_t *result = sticker_add_overlay(data, static_cast<int32_t>(size), overlay.empty() ? nullptr : overlay.data(),
                                          maxBytes, &state, &length);
    // Fails if none of the frames can be decoded.
    if (result != nullptr) checkSticker(result, length);
    sticker_free(result);
    return 0;
}
