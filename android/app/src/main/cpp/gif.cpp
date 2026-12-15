#include "gif.h"

#include <algorithm>
#include <cstring>

namespace {

constexpr int64_t kMaxPixels = 50'000'000;

/** Reads the bytes of an image. They are in blocks that start with their size, the last one is empty. */
class Blocks {
public:
    Blocks(const std::vector<uint8_t> &file, size_t position) : file(file), position(position) {}

    /** Returns -1 at the end. */
    int read() {
        if (left == 0) {
            if (position >= file.size() || file[position] == 0) return -1;
            left = file[position++];
        }
        if (position >= file.size()) return -1;
        left--;
        return file[position++];
    }

private:
    const std::vector<uint8_t> &file;
    size_t position;
    int left = 0;
};

} // namespace

bool Gif::parse(std::vector<uint8_t> bytes) {
    file = std::move(bytes);
    images.clear();
    position = 0;
    const size_t size = file.size();
    const auto word = [&](size_t i) { return file[i] | file[i + 1] << 8; };
    if (size < 13 || (memcmp(file.data(), "GIF87a", 6) != 0 && memcmp(file.data(), "GIF89a", 6) != 0)) return false;
    width = word(6);
    height = word(8);
    size_t i = 13, globalPalette = 0;
    int globalPaletteSize = 0;
    if (file[10] & 0x80) {
        globalPalette = i;
        globalPaletteSize = 2 << (file[10] & 7);
        i += globalPaletteSize * 3;
    }
    const auto skipBlocks = [&] {
        while (i < size && file[i] != 0) i += file[i] + 1;
        i++;
    };

    int disposal = 0, transparent = -1, duration = 100;
    while (i < size) {
        const int type = file[i++];
        if (type == 0x21) {
            if (i + 6 < size && file[i] == 0xf9 && file[i + 1] >= 4) {
                disposal = file[i + 2] >> 2 & 7;
                transparent = file[i + 2] & 1 ? file[i + 5] : -1;
                // In hundredths of a second. Browsers also slow down the shortest ones, which many GIFs rely on.
                duration = word(i + 3) > 1 ? word(i + 3) * 10 : 100;
            }
            i++;
            skipBlocks();
        } else if (type == 0x2c) {
            if (i + 9 >= size) break;
            Image image{};
            image.x = word(i);
            image.y = word(i + 2);
            image.width = word(i + 4);
            image.height = word(i + 6);
            const int flags = file[i + 8];
            i += 9;
            image.isInterlaced = flags & 0x40;
            image.disposal = disposal;
            image.transparent = transparent;
            image.duration = duration;
            image.palette = globalPalette;
            image.paletteSize = globalPaletteSize;
            if (flags & 0x80) {
                image.palette = i;
                image.paletteSize = 2 << (flags & 7);
                i += image.paletteSize * 3;
            }
            if (i >= size) break;
            image.data = i++;
            skipBlocks();
            images.push_back(image);
            disposal = 0;
            transparent = -1;
            duration = 100;
        } else {
            break; // The end, or damaged
        }
    }
    if (images.empty()) return false;
    if (width == 0 || height == 0) {
        width = images[0].width;
        height = images[0].height;
    }
    return width > 0 && height > 0 && static_cast<int64_t>(width) * height <= kMaxPixels;
}

const uint8_t *Gif::next() {
    if (position >= images.size()) return nullptr;
    if (position == 0) {
        canvas.assign(static_cast<size_t>(width) * height * 4, 0);
    } else {
        const Image &last = images[position - 1];
        if (last.disposal == 3) {
            canvas = previous;
        } else if (last.disposal == 2) {
            const int right = std::min(last.x + last.width, width), bottom = std::min(last.y + last.height, height);
            for (int y = last.y; y < bottom && last.x < right; y++) {
                memset(&canvas[(static_cast<size_t>(y) * width + last.x) * 4], 0, (right - last.x) * 4);
            }
        }
    }
    const Image &image = images[position++];
    if (image.disposal == 3) previous = canvas;
    draw(image, decode(image));
    return canvas.data();
}

size_t Gif::decode(const Image &image) {
    const size_t pixelCount = static_cast<size_t>(image.width) * image.height;
    const int colorBits = file[image.data];
    if (pixelCount == 0 || pixelCount > kMaxPixels || colorBits < 1 || colorBits > 8) return 0;
    indices.resize(pixelCount);

    // Codes are colors, or stand for the pixels of another code (the prefix) followed by one more.
    uint16_t prefixes[4096], lengths[4096];
    uint8_t lasts[4096], firsts[4096];
    const int clear = 1 << colorBits, end = clear + 1;
    for (int i = 0; i < clear; i++) {
        firsts[i] = lasts[i] = static_cast<uint8_t>(i);
        lengths[i] = 1;
    }
    Blocks blocks(file, image.data + 1);
    int codeSize = colorBits + 1, nextCode = end + 1, previousCode = -1;
    uint32_t bits = 0;
    int bitCount = 0;
    size_t count = 0;
    while (count < pixelCount) {
        while (bitCount < codeSize) {
            const int byte = blocks.read();
            if (byte < 0) return count;
            bits |= static_cast<uint32_t>(byte) << bitCount;
            bitCount += 8;
        }
        const int code = static_cast<int>(bits & ((1u << codeSize) - 1));
        bits >>= codeSize;
        bitCount -= codeSize;
        if (code == end) break;
        if (code == clear) {
            codeSize = colorBits + 1;
            nextCode = end + 1;
            previousCode = -1;
            continue;
        }
        if (previousCode < 0) {
            if (code > clear) break; // Damaged
        } else if (nextCode < 4096) {
            if (code > nextCode) break;
            // The code being added can already be used.
            firsts[nextCode] = firsts[previousCode];
            lasts[nextCode] = firsts[code == nextCode ? previousCode : code];
            prefixes[nextCode] = static_cast<uint16_t>(previousCode);
            lengths[nextCode] = static_cast<uint16_t>(lengths[previousCode] + 1);
            nextCode++;
            if (nextCode == 1 << codeSize && codeSize < 12) codeSize++;
        }
        // From the last pixel to the first.
        const size_t length = lengths[code];
        int current = code;
        for (size_t i = length; i-- > 0;) {
            if (count + i < pixelCount) indices[count + i] = lasts[current];
            if (i > 0) current = prefixes[current];
        }
        count += length;
        previousCode = code;
    }
    return std::min(count, pixelCount);
}

void Gif::draw(const Image &image, size_t count) {
    const size_t paletteEnd = std::min(image.palette + static_cast<size_t>(image.paletteSize) * 3, file.size());
    const int columns = std::min(image.width, width - image.x);
    constexpr int starts[] = {0, 4, 2, 1}, strides[] = {8, 8, 4, 2};
    int interlacedLine = 0, pass = 0;
    for (size_t row = 0; row * image.width < count; row++) {
        int line = static_cast<int>(row);
        if (image.isInterlaced) {
            while (interlacedLine >= image.height && pass < 3) interlacedLine = starts[++pass];
            line = interlacedLine;
            interlacedLine += strides[pass];
        }
        if (image.y + line >= height || columns <= 0) continue;
        const uint8_t *source = &indices[row * image.width];
        uint8_t *target = &canvas[(static_cast<size_t>(image.y + line) * width + image.x) * 4];
        const size_t length = std::min(static_cast<size_t>(columns), count - row * image.width);
        for (size_t x = 0; x < length; x++, target += 4) {
            const size_t color = image.palette + source[x] * 3;
            if (source[x] == image.transparent || color + 3 > paletteEnd) continue;
            memcpy(target, &file[color], 3);
            target[3] = 255;
        }
    }
}
