#pragma once

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <unistd.h>

#include "sticker_encoder.h"
#include "src/webp/demux.h"

/**
 * Chooses the options of what is tested. They depend on the whole file, so that the files found by the fuzzer are
 * normal ones, which can also be opened with the app.
 */
class Choices {
public:
    Choices(const uint8_t *data, size_t size) {
        for (size_t i = 0; i < size; i++) state = (state ^ data[i]) * 1099511628211u;
    }

    /** Returns a number from [low] to [high]. */
    int number(int low, int high) {
        state = state * 6364136223846793005u + 1442695040888963407u;
        return low + static_cast<int>((state >> 33) % static_cast<uint64_t>(high - low + 1));
    }

    double fraction() { return number(0, 1000) / 1000.; }

private:
    uint64_t state = 14695981039346656037u;
};

/** The file with the input, for the functions that read one. */
inline const char *writeInput(const uint8_t *data, size_t size) {
    // Several fuzzers can run at once.
    static const std::string path = [] {
        const char *directory = getenv("TMPDIR");
        return std::string(directory ? directory : "/tmp") + "/fuzz_input_" + std::to_string(getpid());
    }();
    FILE *file = fopen(path.c_str(), "wb");
    if (file == nullptr || fwrite(data, 1, size, file) != size) {
        perror("Can't write the input");
        exit(1);
    }
    fclose(file);
    return path.c_str();
}

inline void check(bool condition, const char *message) {
    if (condition) return;
    fprintf(stderr, "Check failed: %s\n", message);
    abort();
}

/** Stickers must have the right size, and more than one frame, or WhatsApp doesn't accept them as animated. */
inline void checkSticker(const uint8_t *webp, int32_t size) {
    const WebPData data = {webp, static_cast<size_t>(size)};
    WebPAnimDecoder *decoder = WebPAnimDecoderNew(&data, nullptr);
    check(decoder != nullptr, "the sticker is valid");
    WebPAnimInfo info;
    WebPAnimDecoderGetInfo(decoder, &info);
    check(info.canvas_width == kStickerSize && info.canvas_height == kStickerSize, "the sticker has the right size");
    check(info.frame_count > 1, "the sticker is animated");
    uint8_t *pixels;
    int previous = 0, end;
    while (WebPAnimDecoderHasMoreFrames(decoder)) {
        check(WebPAnimDecoderGetNext(decoder, &pixels, &end), "all frames are valid");
        check(end - previous >= kMinFrameDuration, "no frame is too short");
        previous = end;
    }
    check(previous <= kMaxStickerDuration, "the sticker isn't too long");
    WebPAnimDecoderDelete(decoder);
}
