package de.loicezt.stickers.video

import kotlin.math.ceil

/**
 * Drops frames of a video of [sourceFps] to not exceed [maxFps].
 *
 * One of every few frames is kept, so that the result is as regular as the source. For example, 50 fps become 25 and
 * not 30, which would repeat some frames for longer than others.
 */
class FrameRateLimiter(sourceFps: Double, maxFps: Int) {
    /** 29.97 fps and the like are close enough to the limit. */
    val fps = sourceFps / ceil(sourceFps / maxFps - 0.05).coerceAtLeast(1.0)

    private val intervalUs = 1_000_000 / fps
    private var nextUs = 0.0

    /** Must be called with the time of every frame, in order. */
    fun keeps(timeUs: Long): Boolean {
        // Times aren't exact, so frames can be a bit early.
        if (timeUs < nextUs - intervalUs * 0.25) return false
        nextUs += intervalUs
        // After a gap, or if the first frame is late.
        if (nextUs < timeUs + intervalUs * 0.5) nextUs = timeUs + intervalUs
        return true
    }
}
