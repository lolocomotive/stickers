#include "sticker_encoder.h"

#include <algorithm>
#include <bitset>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <thread>

#include "src/webp/encode.h"
#include "src/webp/mux.h"

int threadCount() {
    return std::clamp(static_cast<int>(std::thread::hardware_concurrency()), 1, 8);
}

void parallelFor(int count, const std::function<void(int)> &work) {
    std::atomic<int> next{0};
    const auto run = [&] {
        for (int i = next++; i < count; i = next++) work(i);
    };
    std::vector<std::thread> threads;
    for (int i = 1; i < std::min(threadCount(), count); i++) threads.emplace_back(run);
    run();
    for (auto &thread: threads) thread.join();
}

namespace {

using Frame = StickerEncoder::Frame;
using Bytes = std::vector<uint8_t>;

constexpr int kPixels = kStickerSize * kStickerSize;
constexpr int kHalf = kStickerSize / 2;

// What changes from one frame to the next is found in blocks, as large as the macroblocks of WebP.
constexpr int kBlock = 16;
constexpr int kBlocks = kStickerSize / kBlock;

constexpr float kMaxQuality = 90;

/** What each frame adds to the file, besides its image. */
constexpr double kFrameOverhead = 32;

const uint8_t *yOf(const Frame &frame) { return frame.yuv.data(); }

const uint8_t *uOf(const Frame &frame) { return frame.yuv.data() + kPixels; }

const uint8_t *vOf(const Frame &frame) { return uOf(frame) + kHalf * kHalf; }

int alphaAt(const Frame &frame, int i) { return frame.alpha ? (*frame.alpha)[i] : 255; }

/** Converts premultiplied [rgba] pixels, which are changed. */
bool convert(Bytes &rgba, Frame &frame) {
    for (size_t i = 0; i < rgba.size(); i += 4) {
        const int alpha = rgba[i + 3];
        if (alpha == 0 || alpha == 255) continue;
        for (int c = 0; c < 3; c++) {
            rgba[i + c] = static_cast<uint8_t>(std::min((rgba[i + c] * 255 + alpha / 2) / alpha, 255));
        }
    }
    WebPPicture picture;
    if (!WebPPictureInit(&picture)) return false;
    picture.width = kStickerSize;
    picture.height = kStickerSize;
    picture.use_argb = 0;
    if (!WebPPictureImportRGBA(&picture, rgba.data(), kStickerSize * 4)) {
        WebPPictureFree(&picture);
        return false;
    }
    // Transparent pixels still have a color. This picks one that is cheap to encode.
    WebPCleanupTransparentArea(&picture);

    const auto copy = [](const uint8_t *from, int stride, uint8_t *to, int size) {
        for (int y = 0; y < size; y++) memcpy(to + y * size, from + y * stride, size);
    };
    frame.yuv.resize(kPixels + 2 * kHalf * kHalf);
    copy(picture.y, picture.y_stride, frame.yuv.data(), kStickerSize);
    copy(picture.u, picture.uv_stride, frame.yuv.data() + kPixels, kHalf);
    copy(picture.v, picture.uv_stride, frame.yuv.data() + kPixels + kHalf * kHalf, kHalf);
    if (picture.a != nullptr) {
        auto alpha = std::make_shared<Bytes>(kPixels);
        copy(picture.a, picture.a_stride, alpha->data(), kStickerSize);
        frame.alpha = alpha;
    }
    WebPPictureFree(&picture);
    return true;
}

/** Whether no pixel differs by more than [tolerance], and they differ a lot less on average. */
bool isSimilar(const uint8_t *a, const uint8_t *b, int stride, int size, int tolerance) {
    int sum = 0, highest = 0;
    for (int y = 0; y < size; y++, a += stride, b += stride) {
        for (int x = 0; x < size; x++) {
            const int difference = std::abs(a[x] - b[x]);
            sum += difference;
            highest = std::max(highest, difference);
        }
    }
    return highest <= tolerance && sum * 3 <= tolerance * size * size;
}

bool isBlockSimilar(const Frame &a, const Frame &b, int blockX, int blockY, int tolerance) {
    const int i = (blockY * kStickerSize + blockX) * kBlock;
    if (a.alpha || b.alpha) {
        bool isTransparent = true;
        for (int y = 0; y < kBlock; y++) {
            for (int x = 0; x < kBlock; x++) {
                const int j = i + y * kStickerSize + x, alpha = alphaAt(a, j);
                if (alpha != alphaAt(b, j)) return false;
                isTransparent = isTransparent && alpha == 0;
            }
        }
        if (isTransparent) return true;
    }
    const int j = (blockY * kHalf + blockX) * kBlock / 2;
    return isSimilar(yOf(a) + i, yOf(b) + i, kStickerSize, kBlock, tolerance)
           && isSimilar(uOf(a) + j, uOf(b) + j, kHalf, kBlock / 2, tolerance)
           && isSimilar(vOf(a) + j, vOf(b) + j, kHalf, kBlock / 2, tolerance);
}

/** A frame of the sticker, which only contains what changed. */
struct Part {
    const Frame *frame;
    int duration;
    /** In blocks. */
    int left = 0, top = 0, right = kBlocks, bottom = kBlocks;
    std::bitset<kBlocks * kBlocks> changed;
    /** Whether the unchanged blocks are transparent, to keep what was there before. */
    bool isBlended = false;

    /** How large it is compared to others, in blocks. */
    [[nodiscard]] double weight() const {
        return 3 + (isBlended ? static_cast<double>(changed.count()) : (right - left) * (bottom - top));
    }
};

/**
 * Whether the changed blocks of [part] can be drawn over those of [references], which they replace. All that isn't
 * opaque is left out, so it must already be there.
 */
bool canBlend(const Part &part, const std::vector<const Frame *> &references) {
    const Frame &frame = *part.frame;
    if (!frame.alpha) return true;
    for (int block = 0; block < kBlocks * kBlocks; block++) {
        if (!part.changed[block]) continue;
        const Frame &reference = *references[block];
        const int start = (block / kBlocks * kStickerSize + block % kBlocks) * kBlock;
        for (int y = 0; y < kBlock; y++) {
            for (int i = start + y * kStickerSize, end = i + kBlock; i < end; i++) {
                const int alpha = (*frame.alpha)[i];
                if (alpha == 255) continue;
                if (alpha != alphaAt(reference, i)) return false;
                if (alpha > 0 && std::abs(yOf(frame)[i] - yOf(reference)[i]) > 4) return false;
            }
        }
    }
    return true;
}

/** Every [step]th frame, or on average if it isn't whole. */
std::vector<Part> plan(const std::vector<Frame> &frames, int end, double step, int tolerance) {
    std::vector<Part> parts;
    // Where what is shown comes from. Comparing with that instead of the previous frame keeps small changes from
    // adding up.
    std::vector<const Frame *> references(kBlocks * kBlocks, nullptr);
    const auto at = [&](int k) { return static_cast<size_t>(k * step + 1e-6); };
    for (int k = 0; at(k) < frames.size(); k++) {
        const Frame &frame = frames[at(k)];
        const int next = at(k + 1) < frames.size() ? frames[at(k + 1)].time : end;
        Part part{&frame, next - frame.time};
        if (k == 0) {
            part.changed.set();
        } else {
            part.left = part.top = kBlocks;
            part.right = part.bottom = 0;
            for (int block = 0; block < kBlocks * kBlocks; block++) {
                const int x = block % kBlocks, y = block / kBlocks;
                if (isBlockSimilar(frame, *references[block], x, y, tolerance)) continue;
                part.changed.set(block);
                part.left = std::min(part.left, x);
                part.top = std::min(part.top, y);
                part.right = std::max(part.right, x + 1);
                part.bottom = std::max(part.bottom, y + 1);
            }
            if (part.changed.none()) {
                parts.back().duration += part.duration;
                continue;
            }
            const int area = (part.right - part.left) * (part.bottom - part.top);
            // Leaving out a few blocks isn't worth a transparency channel.
            part.isBlended = static_cast<int>(part.changed.count()) * 10 < area * 9 && canBlend(part, references);
        }
        for (int y = part.top; y < part.bottom; y++) {
            for (int x = part.left; x < part.right; x++) {
                const int block = y * kBlocks + x;
                if (!part.isBlended || part.changed[block]) references[block] = &frame;
            }
        }
        parts.push_back(part);
    }
    return parts;
}

/** Fills a square with its average. */
void flatten(uint8_t *pixels, int stride, int size) {
    int sum = 0;
    for (int y = 0; y < size; y++) {
        for (int x = 0; x < size; x++) sum += pixels[y * stride + x];
    }
    for (int y = 0; y < size; y++) memset(pixels + y * stride, sum / (size * size), size);
}

Bytes encodePart(const Part &part, float quality, int method) {
    const Frame &frame = *part.frame;
    const int left = part.left * kBlock, top = part.top * kBlock;
    const int width = part.right * kBlock - left, height = part.bottom * kBlock - top;
    const int start = top * kStickerSize + left, halfStart = top / 2 * kHalf + left / 2;

    WebPConfig config;
    WebPPicture picture;
    if (!WebPConfigInit(&config) || !WebPPictureInit(&picture)) return {};
    config.quality = quality;
    config.method = method;
    // The color of transparent pixels was already chosen.
    config.exact = 1;
    picture.width = width;
    picture.height = height;
    picture.y_stride = picture.a_stride = kStickerSize;
    picture.uv_stride = kHalf;

    Bytes yuv, alpha;
    const uint8_t *source = frame.yuv.data();
    if (part.isBlended) {
        yuv = frame.yuv;
        alpha.assign(kPixels, 0);
        for (int y = part.top; y < part.bottom; y++) {
            for (int x = part.left; x < part.right; x++) {
                const int i = (y * kStickerSize + x) * kBlock, j = (y * kHalf + x) * kBlock / 2;
                if (part.changed[y * kBlocks + x]) {
                    for (int row = i; row < i + kBlock * kStickerSize; row += kStickerSize) {
                        for (int p = row; p < row + kBlock; p++) alpha[p] = alphaAt(frame, p) == 255 ? 255 : 0;
                    }
                } else {
                    // Similar to its surroundings, as it can bleed into them.
                    flatten(yuv.data() + i, kStickerSize, kBlock);
                    flatten(yuv.data() + kPixels + j, kHalf, kBlock / 2);
                    flatten(yuv.data() + kPixels + kHalf * kHalf + j, kHalf, kBlock / 2);
                }
            }
        }
        source = yuv.data();
        picture.a = alpha.data() + start;
    } else if (frame.alpha) {
        bool isOpaque = true;
        for (int y = 0; y < height && isOpaque; y++) {
            const uint8_t *row = frame.alpha->data() + start + y * kStickerSize;
            isOpaque = std::all_of(row, row + width, [](uint8_t value) { return value == 255; });
        }
        // Only read by libwebp, like the other channels.
        if (!isOpaque) picture.a = const_cast<uint8_t *>(frame.alpha->data()) + start;
    }
    picture.colorspace = picture.a != nullptr ? WEBP_YUV420A : WEBP_YUV420;
    picture.y = const_cast<uint8_t *>(source) + start;
    picture.u = const_cast<uint8_t *>(source) + kPixels + halfStart;
    picture.v = picture.u + kHalf * kHalf;

    WebPMemoryWriter writer;
    WebPMemoryWriterInit(&writer);
    picture.writer = WebPMemoryWrite;
    picture.custom_ptr = &writer;
    Bytes result;
    if (WebPEncode(&config, &picture)) result.assign(writer.mem, writer.mem + writer.size);
    WebPMemoryWriterClear(&writer);
    return result;
}

Bytes assemble(const std::vector<Part> &parts, const std::vector<Bytes> &encoded) {
    if (parts.size() == 1) {
        // WhatsApp only considers a sticker animated if it has several frames.
        Part half = parts[0];
        half.duration = std::max(half.duration / 2, kMinFrameDuration);
        return assemble({half, half}, {encoded[0], encoded[0]});
    }
    Bytes result;
    WebPMux *mux = WebPMuxNew();
    if (mux == nullptr) return result;
    bool ok = WebPMuxSetCanvasSize(mux, kStickerSize, kStickerSize) == WEBP_MUX_OK;
    for (size_t i = 0; ok && i < parts.size(); i++) {
        if (encoded[i].empty()) {
            ok = false;
            break;
        }
        WebPMuxFrameInfo info{};
        info.bitstream.bytes = encoded[i].data();
        info.bitstream.size = encoded[i].size();
        info.x_offset = parts[i].left * kBlock;
        info.y_offset = parts[i].top * kBlock;
        info.duration = parts[i].duration;
        info.id = WEBP_CHUNK_ANMF;
        info.dispose_method = WEBP_MUX_DISPOSE_NONE;
        info.blend_method = parts[i].isBlended ? WEBP_MUX_BLEND : WEBP_MUX_NO_BLEND;
        ok = WebPMuxPushFrame(mux, &info, 1) == WEBP_MUX_OK;
    }
    const WebPMuxAnimParams animation = {0, 0}; // Transparent, repeated forever
    WebPData data;
    WebPDataInit(&data);
    if (ok && WebPMuxSetAnimationParams(mux, &animation) == WEBP_MUX_OK && WebPMuxAssemble(mux, &data) == WEBP_MUX_OK) {
        result.assign(data.bytes, data.bytes + data.size);
    }
    WebPDataClear(&data);
    WebPMuxDelete(mux);
    return result;
}

/** How much a block may change without being encoded again. Stricter than libwebp, which starts at 31. */
int toleranceFor(float quality) {
    return static_cast<int>(std::lround(12 - 10 * std::sqrt(quality / 100)));
}

/**
 * Removes details smaller than [cell] pixels from a channel of [size] squared, by averaging squares of that size and
 * interpolating between them. Pixels count as much as their [alpha], which is [alphaStep] times as large as the channel.
 */
void softenChannel(const uint8_t *from, uint8_t *to, int size, double cell, const uint8_t *alpha, int alphaStep) {
    const int cells = std::max(static_cast<int>(std::ceil(size / cell)), 1);
    const double scale = static_cast<double>(cells) / size;
    std::vector<float> sums(cells * cells), weights(cells * cells);
    for (int y = 0; y < size; y++) {
        const int row = static_cast<int>(y * scale) * cells;
        for (int x = 0; x < size; x++) {
            const int i = row + static_cast<int>(x * scale);
            const float weight = alpha ? alpha[(y * kStickerSize + x) * alphaStep] + .01f : 1.f;
            sums[i] += weight * from[y * size + x];
            weights[i] += weight;
        }
    }
    for (size_t i = 0; i < sums.size(); i++) sums[i] /= weights[i];

    struct Position {
        int a, b;
        float t;
    };
    std::vector<Position> positions(size);
    for (int i = 0; i < size; i++) {
        const double position = std::clamp((i + .5) * scale - .5, 0., cells - 1.);
        const int a = static_cast<int>(position);
        positions[i] = {a, std::min(a + 1, cells - 1), static_cast<float>(position - a)};
    }
    for (int y = 0; y < size; y++) {
        const auto &v = positions[y];
        const float *above = &sums[v.a * cells], *below = &sums[v.b * cells];
        for (int x = 0; x < size; x++) {
            const auto &h = positions[x];
            const float first = above[h.a] + (above[h.b] - above[h.a]) * h.t;
            const float second = below[h.a] + (below[h.b] - below[h.a]) * h.t;
            to[y * size + x] = static_cast<uint8_t>(first + (second - first) * v.t + .5f);
        }
    }
}

Frame soften(const Frame &frame, double cell) {
    Frame result;
    result.time = frame.time;
    result.yuv.resize(frame.yuv.size());
    const uint8_t *alpha = frame.alpha ? frame.alpha->data() : nullptr;
    softenChannel(yOf(frame), result.yuv.data(), kStickerSize, cell, alpha, 1);
    // The colors already have half the resolution.
    softenChannel(uOf(frame), result.yuv.data() + kPixels, kHalf, cell / 2, alpha, 2);
    softenChannel(vOf(frame), result.yuv.data() + kPixels + kHalf * kHalf, kHalf, cell / 2, alpha, 2);
    if (alpha) {
        auto softened = std::make_shared<Bytes>(kPixels);
        softenChannel(alpha, softened->data(), kStickerSize, cell, nullptr, 1);
        // Transparency is encoded without loss, for which gradients are expensive.
        for (auto &value: *softened) value = value < 128 ? 0 : 255;
        result.alpha = softened;
    }
    return result;
}

/** Estimates how large a sticker gets, by encoding a few of its frames. */
class Probe {
public:
    Probe(const std::vector<Part> &parts, int method) : parts(parts), method(method) {
        for (size_t i = 1; i < parts.size(); i++) totalWeight += parts[i].weight();
        // The first one is always whole, so the others may be smaller.
        samples.push_back(0);
        const int others = static_cast<int>(parts.size()) - 1;
        const int count = std::min(others, std::max(8, threadCount()) - 1);
        for (int i = 0; i < count; i++) samples.push_back(1 + static_cast<int>((i + .5) * others / count));
    }

    /** The size at [quality] in bytes, or 0 on failure. */
    double size(float quality) {
        std::vector<size_t> sizes(samples.size());
        parallelFor(static_cast<int>(samples.size()), [&](int i) {
            sizes[i] = encodePart(parts[samples[i]], quality, method).size();
        });
        if (std::find(sizes.begin(), sizes.end(), 0u) != sizes.end()) return 0;
        double sampled = 0, weight = 0;
        for (size_t i = 1; i < samples.size(); i++) {
            sampled += static_cast<double>(sizes[i]);
            weight += parts[samples[i]].weight();
        }
        first = static_cast<double>(sizes[0]);
        perWeight = weight > 0 ? sampled / weight : 0;
        return first + perWeight * totalWeight + kFrameOverhead * static_cast<double>(parts.size());
    }

    /** The best quality that fits in [budget], knowing that [low] does and results in [lowSize]. */
    float bestQuality(float low, double lowSize, double budget) {
        float high = kMaxQuality;
        double highSize = size(high);
        if (highSize <= budget) return high;
        for (int i = 0; i < 2 && high - low > 2 && highSize > lowSize; i++) {
            const float guess = interpolate(low, lowSize, high, highSize, budget);
            const double guessSize = size(guess);
            if (guessSize <= budget) {
                low = guess;
                lowSize = guessSize;
            } else {
                high = guess;
                highSize = guessSize;
            }
        }
        return highSize > lowSize && high > low ? interpolate(low, lowSize, high, highSize, budget) : low;
    }

    /** How fast the logarithm of the size grows with the quality. */
    double slope = .015;

    /** The size of the first frame, and that of the others per weight, at the quality last tried. */
    double first = 0, perWeight = 0;

private:
    const std::vector<Part> &parts;
    const int method;
    std::vector<int> samples;
    double totalWeight = 0;

    float interpolate(float low, double lowSize, float high, double highSize, double size) {
        slope = std::max(std::log(highSize / lowSize) / (high - low), .005);
        return std::clamp(low + static_cast<float>(std::log(size / lowSize) / slope), low, high);
    }
};

bool isCancelled(const TaskState *state) {
    return state != nullptr && state->cancelled != 0;
}

void report(TaskState *state, double progress) {
    // Doesn't go back when it has to be encoded again.
    const auto value = static_cast<int32_t>(progress * 1000);
    if (state != nullptr && value > state->progress) state->progress = value;
}

/**
 * Encodes every [step]th frame of [source] into [result], with the best quality from [low] that fits in [maxBytes]. It's
 * left empty if that isn't possible, which is found out by encoding a few frames, or can still be slightly too large.
 * [estimate] is the size with the quality [low].
 *
 * Returns false on failure or when cancelled.
 */
bool encodeFrames(const std::vector<Frame> &source, int end, double step, float low, size_t maxBytes, TaskState *state,
                  Bytes &result, double &estimate) {
    constexpr int method = 4;
    constexpr double probing = .2; // Of the progress
    const auto limit = static_cast<double>(maxBytes);
    const double budget = limit * .97;
    result.clear();
    if (isCancelled(state)) return false;
    auto parts = plan(source, end, step, toleranceFor(low));
    Probe probe(parts, method);
    const double lowSize = probe.size(low);
    if (lowSize == 0) return false;
    report(state, probing / 2);
    estimate = lowSize;
    // It's only an estimate, so it's still worth a try if that is close.
    if (lowSize > (low > 0 ? budget : limit * 1.1)) return true;
    float quality = lowSize > budget ? low : probe.bestQuality(low, lowSize, budget);
    if (isCancelled(state)) return false;
    // With a better quality, less can be left out.
    parts = plan(source, end, step, toleranceFor(quality));
    Probe finalProbe(parts, method);
    if (finalProbe.size(quality) == 0) return false;
    const double slope = probe.slope;
    report(state, probing);

    const int count = static_cast<int>(parts.size());
    std::vector<Bytes> encoded(count);
    std::vector<float> qualities(count);
    double weightLeft = 0;
    for (int i = 1; i < count; i++) weightLeft += parts[i].weight();
    double used = 64, perWeight = finalProbe.perWeight;
    std::atomic<int> done{0};
    // After each group, the quality is adjusted to the space that is left.
    for (int start = 0; start < count;) {
        const double left = perWeight * weightLeft + (start == 0 ? finalProbe.first : 0);
        const double available = std::max(limit * .985 - used - kFrameOverhead * (count - start), 1.0);
        const auto change = static_cast<float>(std::log(available / left) / slope);
        const float next = std::clamp(quality + std::clamp(change, -12.f, 3.f), 0.f, kMaxQuality);
        perWeight *= std::exp((next - quality) * slope);
        quality = next;

        const int size = std::min(count - start, std::max(threadCount() * 2, 12));
        parallelFor(size, [&](int i) {
            if (isCancelled(state)) return;
            encoded[start + i] = encodePart(parts[start + i], quality, method);
            report(state, probing + (1 - probing) * ++done / count);
        });
        if (isCancelled(state)) return false;
        double bytes = 0, weight = 0;
        for (int i = start; i < start + size; i++) {
            if (encoded[i].empty()) return false;
            qualities[i] = quality;
            used += static_cast<double>(encoded[i].size()) + kFrameOverhead;
            if (i == 0) continue;
            bytes += static_cast<double>(encoded[i].size());
            weight += parts[i].weight();
        }
        weightLeft -= weight;
        // The next ones are likely similar to the last ones, but may be like the rest.
        if (weight > 0) perWeight = (perWeight + 2 * bytes / weight) / 3;
        start += size;
    }

    result = assemble(parts, encoded);
    // Rarely needed: lowers the quality of the largest frames until it fits.
    while (result.size() > maxBytes) {
        std::vector<int> order;
        for (int i = 0; i < count; i++) {
            if (qualities[i] > 0) order.push_back(i);
        }
        if (isCancelled(state)) return false;
        if (order.empty()) break;
        std::sort(order.begin(), order.end(), [&](int a, int b) { return encoded[a].size() > encoded[b].size(); });
        order.resize((order.size() + 3) / 4);
        parallelFor(static_cast<int>(order.size()), [&](int i) {
            const int k = order[i];
            qualities[k] = std::max(qualities[k] - 8, 0.f);
            encoded[k] = encodePart(parts[k], qualities[k], method);
        });
        result = assemble(parts, encoded);
    }
    return !isCancelled(state);
}

} // namespace

void StickerEncoder::add(const uint8_t *rgba, int time) {
    if (time > kMaxStickerDuration - kMinFrameDuration || frames.size() + pending.size() >= kMaxStickerFrames) return;
    pending.emplace_back(rgba, rgba + static_cast<size_t>(kPixels) * 4);
    pendingTimes.push_back(time);
    if (static_cast<int>(pending.size()) >= threadCount()) convertPending();
}

void StickerEncoder::convertPending() {
    const size_t start = frames.size();
    frames.resize(start + pending.size());
    std::atomic<bool> ok{true};
    parallelFor(static_cast<int>(pending.size()), [&](int i) {
        frames[start + i].time = pendingTimes[i];
        if (!convert(pending[i], frames[start + i])) ok = false;
    });
    if (!ok) failed = true;
    for (size_t i = std::max<size_t>(start, 1); i < frames.size(); i++) {
        auto &alpha = frames[i].alpha;
        const auto &previous = frames[i - 1].alpha;
        if (alpha && previous && *alpha == *previous) alpha = previous;
    }
    pending.clear();
    pendingTimes.clear();
}

std::vector<uint8_t> StickerEncoder::encode(int end, size_t maxBytes, TaskState *state) {
    convertPending();
    if (failed || frames.empty()) return {};
    const int lastTime = frames.back().time;
    if (end < 0) end = frames.size() > 1 ? lastTime + lastTime / static_cast<int>(frames.size() - 1) : 1000;
    end = std::clamp(end, lastTime + kMinFrameDuration, kMaxStickerDuration);
    return maxBytes == 0 ? encodeMaster(end, state) : encodeSticker(end, maxBytes, state);
}

std::vector<uint8_t> StickerEncoder::encodeMaster(int end, TaskState *state) {
    // Only leaves out what is exactly the same.
    const auto parts = plan(frames, end, 1, 0);
    std::vector<Bytes> encoded(parts.size());
    std::atomic<int> done{0};
    parallelFor(static_cast<int>(parts.size()), [&](int i) {
        if (isCancelled(state)) return;
        encoded[i] = encodePart(parts[i], 92, 2);
        report(state, static_cast<double>(++done) / static_cast<double>(parts.size()));
    });
    return isCancelled(state) ? Bytes() : assemble(parts, encoded);
}

std::vector<uint8_t> StickerEncoder::encodeSticker(int end, size_t maxBytes, TaskState *state) {
    const auto limit = static_cast<double>(maxBytes);
    const double fps = 1000.0 * static_cast<double>(frames.size()) / end;

    // Besides whole ones, only 1.5 is regular enough to look smooth.
    std::vector<double> steps;
    for (const double step: {1., 1.5, 2., 3., 4., 5., 6., 8., 10.}) {
        if (step == 1 || (fps / step >= 3.5 && static_cast<double>(frames.size()) / step >= 2)) steps.push_back(step);
    }

    Bytes result;
    for (size_t s = 0; s < steps.size(); s++) {
        const double step = steps[s];
        const bool isLast = s + 1 == steps.size();
        const double nextFps = isLast ? 0 : fps / steps[s + 1];
        // Below this quality, it looks better with less frames.
        const float low = isLast ? 0.f : fps / step > 16 ? 50.f : nextFps > 9 ? 40.f : nextFps > 6 ? 25.f : 10.f;
        double estimate = 0;
        if (!encodeFrames(frames, end, step, low, maxBytes, state, result, estimate)) return {};
        if (!result.empty() && result.size() <= maxBytes) break;
        // Also skips those that won't fit either.
        while (s + 2 < steps.size() && estimate * step / steps[s + 1] > limit * 1.25) s++;
    }

    if (result.empty() || result.size() > maxBytes) {
        // Only for noise and the like: less details is all that is left.
        std::vector<const Frame *> kept;
        for (int k = 0; static_cast<size_t>(k * steps.back() + 1e-6) < frames.size(); k++) {
            kept.push_back(&frames[static_cast<size_t>(k * steps.back() + 1e-6)]);
        }
        for (const double cell: {1.5, 2., 3., 4., 6., 8., 12., 16., 32., 64.}) {
            std::vector<Frame> softened(kept.size());
            parallelFor(static_cast<int>(kept.size()), [&](int i) { softened[i] = soften(*kept[i], cell); });
            double estimate = 0;
            // Details that are encoded too badly look worse than none.
            if (!encodeFrames(softened, end, 1, 10, maxBytes, state, result, estimate)) return {};
            if (!result.empty() && result.size() <= maxBytes) break;
        }
    }
    report(state, 1);
    return result;
}
