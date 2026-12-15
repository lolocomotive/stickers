package de.loicezt.stickers.video

import androidx.annotation.Keep
import java.nio.ByteBuffer

@Keep
enum class WebPImageHint {
    DEFAULT,
    PICTURE,
    PHOTO,
    GRAPH,
    LAST
}

@Keep
data class WebPConfig(
    val lossless: Boolean?,
    val quality: Float?,
    val method: Int?,
    val imageHint: WebPImageHint?,
    val targetSize: Int?,
    val targetPSNR: Float?,
    val segments: Int?,
    val snsStrength: Int?,
    val filterStrength: Int?,
    val filterSharpness: Int?,
    val filterType: Int?,
    val autofilter: Int?,
    val alphaCompression: Int?,
    val alphaFiltering: Int?,
    val alphaQuality: Int?,
    val pass: Int?,
    val showCompressed: Int?,
    val preprocessing: Int?,
    val partitions: Int?,
    val partitionLimit: Int?,
    val emulateJpegSize: Int?,
    val threadLevel: Int?,
    val lowMemory: Int?,
    val nearLossless: Int?,
    val exact: Int?,
){
    companion object {
        fun fromMap(map: Map<*, *>): WebPConfig {
            fun boolToInt(value: Any?): Int? = (value as? Boolean)?.let { if (it) 1 else 0 }

            val imageHint = (map["imageHint"] as? String)?.let {
                when (it) {
                    "defaultHint" -> WebPImageHint.DEFAULT
                    "picture" -> WebPImageHint.PICTURE
                    "photo" -> WebPImageHint.PHOTO
                    "graph" -> WebPImageHint.GRAPH
                    else -> null
                }
            }

            return WebPConfig(
                lossless = map["lossless"] as? Boolean,
                quality = (map["quality"] as? Double)?.toFloat(),
                method = map["method"] as? Int,
                imageHint = imageHint,
                targetSize = map["targetSize"] as? Int,
                targetPSNR = (map["targetPSNR"] as? Double)?.toFloat(),
                segments = map["segments"] as? Int,
                snsStrength = map["snsStrength"] as? Int,
                filterStrength = map["filterStrength"] as? Int,
                filterSharpness = map["filterSharpness"] as? Int,
                filterType = map["filterType"] as? Int,
                autofilter = boolToInt(map["autofilter"]),
                alphaCompression = map["alphaCompression"] as? Int,
                alphaFiltering = map["alphaFiltering"] as? Int,
                alphaQuality = map["alphaQuality"] as? Int,
                pass = map["pass"] as? Int,
                showCompressed = boolToInt(map["showCompressed"]),
                preprocessing = map["preprocessing"] as? Int,
                partitions = map["partitions"] as? Int,
                partitionLimit = map["partitionLimit"] as? Int,
                emulateJpegSize = boolToInt(map["emulateJpegSize"]),
                threadLevel = boolToInt(map["threadLevel"]),
                lowMemory = boolToInt(map["lowMemory"]),
                nearLossless = map["nearLossless"] as? Int,
                exact = boolToInt(map["exact"])
            )
        }
    }
}

class LibWebP {
    /**
     * Retrieves the width and height of a WebP image.
     * @param data The raw byte array of the .webp file.
     * @return An IntArray containing [width, height], or null on failure.
     */
    external fun nativeGetInfo(data: ByteArray): IntArray?

    /**
     * Decodes a WebP image into a pre-allocated raw RGBA pixel buffer.
     * @param data The raw byte array of the .webp file.
     * @param outBuffer A direct ByteBuffer to write the RGBA pixel data into.
     * @param stride The number of bytes per row in the output buffer (width * 4).
     * @return True if decoding was successful.
     */
    external fun nativeDecode(data: ByteArray, outBuffer: ByteBuffer, stride: Int): Boolean

    /** Returns an encoder for a sticker, which must be given to [nativeDeleteEncoder]. See sticker_encoder.h. */
    external fun nativeNewEncoder(): Long

    /**
     * Adds a frame.
     * @param pixels A direct ByteBuffer containing 512x512 premultiplied RGBA pixels.
     * @param timeMs When the frame is shown, in milliseconds. The first one must be at 0.
     */
    external fun nativeAddFrame(encoder: Long, pixels: ByteBuffer, timeMs: Int)

    /**
     * Encodes the frames once, with the best frame rate and quality that fit in [maxBytes].
     * @param state A direct ByteBuffer of two integers: the progress from 0 to 1000, and 1 to cancel.
     * @return The WebP bytes, or null on failure or when cancelled.
     */
    external fun nativeEncode(encoder: Long, maxBytes: Int, state: ByteBuffer): ByteArray?

    external fun nativeDeleteEncoder(encoder: Long)

    /**
     * Encodes a single straight-alpha RGBA image to a still WebP.
     * @return The WebP bytes, or null on failure.
     */
    external fun nativeEncodeStill(rgba: ByteArray, width: Int, height: Int, config: WebPConfig): ByteArray?

    /**
     * Re-encodes an animated WebP scaled to [size]x[size], to be decoded as fast as possible.
     * @return The WebP bytes, or null if the image isn't animated or on failure.
     */
    external fun nativeCreatePreview(webp: ByteArray, size: Int): ByteArray?

    companion object {
        init {
            System.loadLibrary("stickers")
        }
    }
}