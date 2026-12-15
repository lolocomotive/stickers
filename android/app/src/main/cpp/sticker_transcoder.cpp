// Creates animated stickers from GIFs and other stickers, for lib/src/video/gif_transcoder.dart.
//
// All returned pointers must be freed with sticker_free.

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <vector>

#include "gif.h"
#include "sticker_encoder.h"
#include "src/webp/demux.h"

#ifdef _WIN32
#define EXPORT extern "C" __declspec(dllexport)
#else
#define EXPORT extern "C" __attribute__((visibility("default"), used))
#endif

namespace {

using Bytes = std::vector<uint8_t>;

/** Frames are dropped if there are more than one within this time, in milliseconds. */
constexpr int kMinInterval = 15;

Bytes readFile(const char *path) {
    std::ifstream stream(path, std::ios::binary | std::ios::ate);
    if (!stream) return {};
    Bytes bytes(static_cast<size_t>(stream.tellg()));
    stream.seekg(0);
    stream.read(reinterpret_cast<char *>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
    return bytes;
}

template<typename T>
T *allocate(size_t count) {
    return static_cast<T *>(malloc(count * sizeof(T)));
}

uint8_t *toResult(const Bytes &bytes, int32_t *size) {
    *size = static_cast<int32_t>(bytes.size());
    if (bytes.empty()) return nullptr;
    auto *result = allocate<uint8_t>(bytes.size());
    if (result != nullptr) memcpy(result, bytes.data(), bytes.size());
    return result;
}

struct Pixels {
    int width, height;
    Bytes rgba;
};

/** What each pixel of a resized row is made of. */
struct Kernel {
    int start;
    std::vector<float> weights;
};

std::vector<Kernel> kernels(int from, int to) {
    const float scale = static_cast<float>(from) / static_cast<float>(to);
    const float radius = std::max(scale, 1.f); // Linear interpolation, or an average when it gets smaller
    std::vector<Kernel> result(to);
    for (int i = 0; i < to; i++) {
        const float center = (static_cast<float>(i) + .5f) * scale - .5f;
        const int start = std::max(static_cast<int>(std::ceil(center - radius)), 0);
        const int end = std::min(static_cast<int>(std::floor(center + radius)), from - 1);
        Kernel &kernel = result[i];
        kernel.start = start;
        float sum = 0;
        for (int j = start; j <= end; j++) {
            const float weight = std::max(1 - std::abs(static_cast<float>(j) - center) / radius, 0.f);
            kernel.weights.push_back(weight);
            sum += weight;
        }
        for (float &weight: kernel.weights) weight /= sum;
    }
    return result;
}

/** Draws premultiplied [source] pixels resized to [width]x[height], at [x], [y] of a transparent square. */
Bytes resize(const Pixels &source, int x, int y, int width, int height, int canvasWidth, int canvasHeight) {
    Bytes canvas(static_cast<size_t>(canvasWidth) * canvasHeight * 4, 0);
    const auto columns = kernels(source.width, width), rows = kernels(source.height, height);
    // First makes rows narrower or wider, then combines them.
    std::vector<float> resized(static_cast<size_t>(width) * source.height * 4);
    for (int row = 0; row < source.height; row++) {
        const uint8_t *from = &source.rgba[static_cast<size_t>(row) * source.width * 4];
        float *to = &resized[static_cast<size_t>(row) * width * 4];
        for (const Kernel &kernel: columns) {
            const uint8_t *pixel = from + kernel.start * 4;
            float sum[4] = {};
            for (const float weight: kernel.weights) {
                for (int c = 0; c < 4; c++) sum[c] += static_cast<float>(pixel[c]) * weight;
                pixel += 4;
            }
            for (const float value: sum) *to++ = value;
        }
    }
    std::vector<float> line(static_cast<size_t>(width) * 4);
    for (int row = 0; row < height; row++) {
        std::fill(line.begin(), line.end(), .5f);
        const Kernel &kernel = rows[row];
        for (size_t i = 0; i < kernel.weights.size(); i++) {
            const float weight = kernel.weights[i];
            const float *from = &resized[(kernel.start + i) * width * 4];
            for (size_t j = 0; j < line.size(); j++) line[j] += from[j] * weight;
        }
        uint8_t *to = &canvas[(static_cast<size_t>(y + row) * canvasWidth + x) * 4];
        for (size_t j = 0; j < line.size(); j++) to[j] = static_cast<uint8_t>(std::min(line[j], 255.f));
    }
    return canvas;
}

/** Draws [source] in the center of a sticker, as large as possible. If [stretch] is set, it covers it. */
Bytes toSticker(const Pixels &source, bool stretch) {
    int width = kStickerSize, height = kStickerSize;
    if (!stretch) {
        const double scale = static_cast<double>(kStickerSize) / std::max(source.width, source.height);
        width = std::clamp(static_cast<int>(std::lround(source.width * scale)), 1, kStickerSize);
        height = std::clamp(static_cast<int>(std::lround(source.height * scale)), 1, kStickerSize);
    }
    return resize(source, (kStickerSize - width) / 2, (kStickerSize - height) / 2, width, height, kStickerSize,
                  kStickerSize);
}

struct Crop {
    /** Fractions of the image after it's rotated. */
    double left, top, right, bottom;
    /** Clockwise, a multiple of 90. */
    int rotation;
};

Pixels crop(const uint8_t *rgba, int width, int height, const Crop &crop) {
    const bool isSideways = crop.rotation % 180 != 0;
    const int rotatedWidth = isSideways ? height : width, rotatedHeight = isSideways ? width : height;
    const auto position = [](double fraction, int size, int low) {
        return std::clamp(static_cast<int>(std::lround(fraction * size)), low, low == 0 ? size - 1 : size);
    };
    const int left = position(crop.left, rotatedWidth, 0), top = position(crop.top, rotatedHeight, 0);
    const int right = position(crop.right, rotatedWidth, left + 1);
    const int bottom = position(crop.bottom, rotatedHeight, top + 1);

    Pixels result{right - left, bottom - top, {}};
    result.rgba.resize(static_cast<size_t>(result.width) * result.height * 4);
    uint8_t *to = result.rgba.data();
    for (int y = top; y < bottom; y++) {
        for (int x = left; x < right; x++, to += 4) {
            int sourceX = x, sourceY = y;
            if (crop.rotation == 90) {
                sourceX = y;
                sourceY = height - 1 - x;
            } else if (crop.rotation == 180) {
                sourceX = width - 1 - x;
                sourceY = height - 1 - y;
            } else if (crop.rotation == 270) {
                sourceX = width - 1 - y;
                sourceY = x;
            }
            memcpy(to, rgba + (static_cast<size_t>(sourceY) * width + sourceX) * 4, 4);
        }
    }
    return result;
}

/** Chooses which frames of an animation to keep, given their start in milliseconds. */
std::vector<bool> chooseFrames(const std::vector<double> &times, double end) {
    std::vector<size_t> kept;
    for (size_t i = 0; i < times.size() && times[i] <= kMaxStickerDuration - kMinFrameDuration; i++) {
        // The last one is also dropped if it would be too short.
        if (kept.empty() || (times[i] - times[kept.back()] >= kMinInterval && end - times[i] >= kMinFrameDuration)) {
            kept.push_back(i);
        }
    }
    std::vector<bool> result(times.size(), false);
    const size_t step = (kept.size() + kMaxStickerFrames - 1) / kMaxStickerFrames;
    for (size_t i = 0; i < kept.size(); i += step) result[kept[i]] = true;
    return result;
}

/** Draws frames on several threads, before they are given to an encoder in order. */
template<typename Draw>
class FrameQueue {
public:
    FrameQueue(StickerEncoder &encoder, Draw draw) : encoder(encoder), draw(draw) {}

    void add(Pixels source, double time) {
        sources.push_back(std::move(source));
        times.push_back(static_cast<int>(std::lround(time)));
        if (static_cast<int>(sources.size()) >= threadCount()) flush();
    }

    void flush() {
        std::vector<Bytes> drawn(sources.size());
        parallelFor(static_cast<int>(sources.size()), [&](int i) { drawn[i] = draw(sources[i]); });
        for (size_t i = 0; i < drawn.size(); i++) encoder.add(drawn[i].data(), times[i]);
        sources.clear();
        times.clear();
    }

private:
    StickerEncoder &encoder;
    Draw draw;
    std::vector<Pixels> sources;
    std::vector<int> times;
};

} // namespace

EXPORT void sticker_free(void *pointer) {
    free(pointer);
}

/** Returns the width, the height, the count of frames, and the duration of each. Null if it can't be read. */
EXPORT int32_t *gif_info(const char *path) {
    Gif gif;
    if (!gif.parse(readFile(path))) return nullptr;
    auto *result = allocate<int32_t>(3 + gif.images.size());
    if (result == nullptr) return nullptr;
    result[0] = gif.width;
    result[1] = gif.height;
    result[2] = static_cast<int32_t>(gif.images.size());
    for (size_t i = 0; i < gif.images.size(); i++) result[3 + i] = gif.images[i].duration;
    return result;
}

/**
 * Returns the premultiplied RGBA pixels of [count] evenly spaced frames, one after the other. Their shorter side is at
 * most [shortSide]. Sets [size] to their width and height.
 */
EXPORT uint8_t *gif_thumbnails(const char *path, int32_t count, int32_t shortSide, int32_t *size) {
    Gif gif;
    if (count <= 0 || shortSide <= 0 || !gif.parse(readFile(path))) return nullptr;
    const double scale = std::min(static_cast<double>(shortSide) / std::min(gif.width, gif.height), 1.0);
    const int width = std::max(static_cast<int>(std::lround(gif.width * scale)), 1);
    const int height = std::max(static_cast<int>(std::lround(gif.height * scale)), 1);
    size[0] = width;
    size[1] = height;
    int64_t total = 0, end = 0;
    for (const auto &image: gif.images) total += image.duration;

    std::vector<Pixels> sources;
    std::vector<int> slots(count); // Which of the sources each one shows
    int slot = 0;
    for (size_t i = 0; i < gif.images.size() && slot < count; i++) {
        const uint8_t *pixels = gif.next();
        end += gif.images[i].duration;
        bool isUsed = false;
        // The middle of the time it stands for.
        while (slot < count && (i + 1 == gif.images.size() || total * (2 * slot + 1) < end * 2 * count)) {
            slots[slot++] = static_cast<int>(sources.size());
            isUsed = true;
        }
        if (isUsed) sources.push_back({gif.width, gif.height, Bytes(pixels, pixels + gif.width * 4ull * gif.height)});
    }
    std::vector<Bytes> thumbnails(sources.size());
    parallelFor(static_cast<int>(sources.size()), [&](int i) {
        thumbnails[i] = resize(sources[i], 0, 0, width, height, width, height);
    });
    const size_t length = static_cast<size_t>(width) * height * 4;
    auto *result = allocate<uint8_t>(length * count);
    if (result == nullptr) return nullptr;
    for (int i = 0; i < count; i++) memcpy(result + i * length, thumbnails[slots[i]].data(), length);
    return result;
}

/**
 * Creates a sticker in high quality from the part of a GIF from [start] to [end], in milliseconds, which the caller
 * must not give to WhatsApp as it can be too large. [edges] are the left, top, right and bottom of the crop.
 */
EXPORT uint8_t *gif_to_webp(const char *path, const double *edges, int32_t rotation, int32_t stretch, double speed,
                            double start, double end, TaskState *state, int32_t *size) {
    *size = 0;
    Gif gif;
    if (speed <= 0 || !gif.parse(readFile(path))) return nullptr;
    const Crop area{edges[0], edges[1], edges[2], edges[3], ((rotation % 360) + 360) % 360};

    // The frame that is already shown at the start comes first.
    std::vector<double> times;
    size_t first = 0;
    double time = 0;
    for (size_t i = 0; i < gif.images.size(); i++) {
        const double next = time + gif.images[i].duration;
        if (next <= start && i + 1 < gif.images.size()) {
            first = i + 1;
        } else if (time < end || times.empty()) {
            times.push_back(std::max(time - start, 0.0) / speed);
        }
        time = next;
    }
    const double duration = std::max(std::min(end, time) - start, 1.0) / speed;
    const auto isKept = chooseFrames(times, duration);

    StickerEncoder encoder;
    FrameQueue queue(encoder, [&](const Pixels &pixels) { return toSticker(pixels, stretch != 0); });
    for (size_t i = 0; i < first + times.size(); i++) {
        if (state->cancelled != 0) return nullptr;
        const uint8_t *pixels = gif.next();
        if (pixels == nullptr) break;
        if (i >= first && isKept[i - first]) queue.add(crop(pixels, gif.width, gif.height, area), times[i - first]);
    }
    queue.flush();
    return toResult(encoder.encode(static_cast<int>(std::lround(std::min(duration, 1e6))), 0, state), size);
}

/**
 * Encodes the sticker [webp] again so that it fits in [maxBytes], with the premultiplied RGBA pixels [overlay] drawn
 * over it, unless it's null.
 */
EXPORT uint8_t *sticker_add_overlay(const uint8_t *webp, int32_t webpSize, const uint8_t *overlay, int32_t maxBytes,
                                    TaskState *state, int32_t *size) {
    *size = 0;
    const WebPData data = {webp, static_cast<size_t>(webpSize)};

    // The durations are needed first, to know which frames to keep.
    std::vector<double> times;
    double duration = 0;
    WebPDemuxer *demuxer = WebPDemux(&data);
    if (demuxer == nullptr) return nullptr;
    WebPIterator frame;
    if (WebPDemuxGetFrame(demuxer, 1, &frame)) {
        do {
            times.push_back(duration);
            duration += frame.duration > 0 ? frame.duration : 100;
        } while (WebPDemuxNextFrame(&frame));
    }
    WebPDemuxReleaseIterator(&frame);
    WebPDemuxDelete(demuxer);
    const auto isKept = chooseFrames(times, duration);

    WebPAnimDecoderOptions options;
    if (!WebPAnimDecoderOptionsInit(&options)) return nullptr;
    options.color_mode = MODE_rgbA; // Premultiplied
    WebPAnimDecoder *decoder = WebPAnimDecoderNew(&data, &options);
    WebPAnimInfo info;
    if (decoder == nullptr || !WebPAnimDecoderGetInfo(decoder, &info)) {
        WebPAnimDecoderDelete(decoder);
        return nullptr;
    }
    const int width = static_cast<int>(info.canvas_width), height = static_cast<int>(info.canvas_height);

    StickerEncoder encoder;
    FrameQueue queue(encoder, [&](Pixels &pixels) {
        Bytes sticker = width == kStickerSize && height == kStickerSize ? std::move(pixels.rgba)
                                                                        : toSticker(pixels, false);
        for (size_t i = 0; overlay != nullptr && i < sticker.size(); i += 4) {
            const int visible = 255 - overlay[i + 3];
            if (visible == 255) continue;
            for (int c = 0; c < 4; c++) {
                sticker[i + c] = static_cast<uint8_t>(std::min(overlay[i + c] + (sticker[i + c] * visible + 127) / 255, 255));
            }
        }
        return sticker;
    });
    for (size_t i = 0; i < times.size() && WebPAnimDecoderHasMoreFrames(decoder) && state->cancelled == 0; i++) {
        uint8_t *pixels;
        int end;
        if (!WebPAnimDecoderGetNext(decoder, &pixels, &end)) break;
        if (isKept[i]) queue.add(Pixels{width, height, Bytes(pixels, pixels + width * 4ull * height)}, times[i]);
    }
    queue.flush();
    WebPAnimDecoderDelete(decoder);
    if (state->cancelled != 0) return nullptr;
    return toResult(encoder.encode(static_cast<int>(std::min(duration, 1e6)), static_cast<size_t>(maxBytes), state), size);
}
