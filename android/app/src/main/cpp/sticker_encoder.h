#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <vector>

constexpr int kStickerSize = 512;

/** WhatsApp rejects longer stickers, and shorter frames. In milliseconds. */
constexpr int kMaxStickerDuration = 10000;
constexpr int kMinFrameDuration = 8;

/** More would take too much memory, and can hardly be noticed within [kMaxStickerDuration]. */
constexpr size_t kMaxStickerFrames = 300;

/** Shared with the caller, who may be on another thread. */
struct TaskState {
    /** From 0 to 1000. */
    std::atomic<int32_t> progress;
    /** Set by the caller. */
    std::atomic<int32_t> cancelled;
};

int threadCount();

/** Calls [work] with each number below [count], on several threads. */
void parallelFor(int count, const std::function<void(int)> &work);

/**
 * Encodes an animated WebP of [kStickerSize] squared.
 *
 * All frames are kept in memory, so that the frame rate and quality that make the result fit can be chosen by encoding
 * a few of them, instead of encoding all of them repeatedly.
 */
class StickerEncoder {
public:
    /** Adds a frame of premultiplied RGBA pixels, shown from [time] in milliseconds. The first must be at 0. */
    void add(const uint8_t *rgba, int time);

    /**
     * Encodes the added frames. The last one is shown until [end], or as long as the others on average if it's negative.
     *
     * If [maxBytes] is 0, all frames are encoded in high quality, for stickers that will be edited again.
     *
     * Otherwise the frame rate and quality are lowered to not exceed it, and at last the amount of details.
     *
     * Returns an empty vector on failure or when cancelled.
     */
    std::vector<uint8_t> encode(int end, size_t maxBytes, TaskState *state);

    struct Frame {
        int time = 0;
        std::vector<uint8_t> yuv;
        /** Null if the frame is opaque. Successive frames with the same one share it. */
        std::shared_ptr<const std::vector<uint8_t>> alpha;
    };

private:
    std::vector<Frame> frames;

    // Converted in groups, on several threads.
    std::vector<std::vector<uint8_t>> pending;
    std::vector<int> pendingTimes;
    bool failed = false;

    void convertPending();

    std::vector<uint8_t> encodeMaster(int end, TaskState *state);

    std::vector<uint8_t> encodeSticker(int end, size_t maxBytes, TaskState *state);
};
