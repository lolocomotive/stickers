// Opens GIFs, and makes stickers from them.

#include "common.h"
#include "gif.h"

extern "C" {
void sticker_free(void *pointer);
int32_t *gif_info(const char *path);
uint8_t *gif_thumbnails(const char *path, int32_t count, int32_t shortSide, int32_t *size);
uint8_t *gif_to_webp(const char *path, const double *edges, int32_t rotation, int32_t stretch, double speed,
                     double start, double end, TaskState *state, int32_t *size);
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    Gif gif;
    if (!gif.parse(std::vector<uint8_t>(data, data + size))) return 0;
    // Large ones are just slow.
    const int64_t canvas = static_cast<int64_t>(gif.width) * gif.height;
    int64_t pixels = canvas * static_cast<int64_t>(gif.images.size());
    for (const auto &image: gif.images) pixels += static_cast<int64_t>(image.width) * image.height;
    if (pixels > 3'000'000) return 0;

    size_t count = 0;
    while (gif.next() != nullptr) count++;
    check(count == gif.images.size(), "each image is a frame");

    const char *path = writeInput(data, size);
    Choices choices(data, size);
    int32_t *info = gif_info(path);
    check(info != nullptr && info[2] == static_cast<int32_t>(count), "the same file is read again");
    double duration = 0;
    for (int i = 0; i < info[2]; i++) duration += info[3 + i];
    sticker_free(info);

    int32_t dimensions[2];
    const int shortSide = choices.number(1, 128);
    // The other side has no limit.
    if (canvas <= 100'000) sticker_free(gif_thumbnails(path, choices.number(1, 12), shortSide, dimensions));

    // Encoding takes most of the time.
    if (count > 6 || choices.number(0, 49) > 0) return 0;
    const double left = choices.fraction(), top = choices.fraction(), start = choices.fraction() * duration;
    const double edges[] = {left, top, left + choices.fraction() * (1 - left), top + choices.fraction() * (1 - top)};
    TaskState state{};
    int32_t length = 0;
    uint8_t *webp = gif_to_webp(path, edges, choices.number(0, 3) * 90, choices.number(0, 1),
                                choices.number(1, 16) / 4., start, start + choices.fraction() * (duration - start),
                                &state, &length);
    check(webp != nullptr, "a GIF that can be read can be made into a sticker");
    checkSticker(webp, length);
    sticker_free(webp);
    return 0;
}
