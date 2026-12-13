#pragma once

#include <cstdint>

/** Draws premultiplied RGBA [pixels] in the center of the [size]x[size] square at [target], as large as possible. */
void drawFitted(const uint8_t *pixels, int width, int height, uint8_t *target, int size, int stride);
