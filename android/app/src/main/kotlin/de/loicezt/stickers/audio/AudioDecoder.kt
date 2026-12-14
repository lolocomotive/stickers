package de.loicezt.stickers.audio

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Decodes the first audio track of audio and video files. */
object AudioDecoder {
    private const val TIMEOUT_US = 10_000L

    /** Returns the duration of the audio track of the file at [path] in microseconds, or null if it has none. */
    fun durationUs(path: String): Long? {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            val format = extractor.selectAudioTrack() ?: return null
            if (format.containsKey(MediaFormat.KEY_DURATION)) {
                val duration = format.getLong(MediaFormat.KEY_DURATION)
                if (duration > 0) return duration
            }
        } catch (e: IOException) {
            return null
        } finally {
            extractor.release()
        }
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(path)
            return retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull()?.takeIf { it > 0 }?.times(1000)
        } catch (e: RuntimeException) {
            return null
        } finally {
            retriever.release()
        }
    }

    /**
     * Decodes the audio at [path] between [startUs] and [endUs], mixed down to one channel.
     *
     * [onSamples] gets the samples, how many of them are valid, the sample rate, and the time of the first one, which
     * can be before [startUs]. The array is reused for the next ones.
     */
    suspend fun decode(
        path: String,
        startUs: Long = 0,
        endUs: Long = Long.MAX_VALUE,
        onSamples: suspend (samples: FloatArray, count: Int, sampleRate: Int, timeUs: Long) -> Unit
    ) {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(path)
            val inputFormat = extractor.selectAudioTrack() ?: throw IOException("No audio track")
            if (startUs > 0) extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            codec = MediaCodec.createDecoderByType(inputFormat.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(inputFormat, null, null, 0)
            codec.start()

            var format = codec.outputFormat
            var samples = FloatArray(0)
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            while (true) {
                currentCoroutineContext().ensureActive()
                // Keeps the codec busy, and only waits for its output.
                while (!inputDone) {
                    val index = codec.dequeueInputBuffer(0)
                    if (index < 0) break
                    val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
                    val timeUs = extractor.sampleTime
                    if (size < 0 || timeUs > endUs) {
                        codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        codec.queueInputBuffer(index, 0, size, timeUs, 0)
                        extractor.advance()
                    }
                }
                val index = codec.dequeueOutputBuffer(info, TIMEOUT_US)
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) format = codec.outputFormat
                if (index < 0) continue
                if (info.size > 0 && info.presentationTimeUs < endUs) {
                    val buffer = codec.getOutputBuffer(index)!!
                    buffer.position(info.offset)
                    buffer.limit(info.offset + info.size)
                    val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    val isFloat = format.isFloat()
                    val count = info.size / channels / (if (isFloat) 4 else 2)
                    if (samples.size < count) samples = FloatArray(count)
                    mixDown(buffer, channels, isFloat, samples, count)
                    onSamples(samples, count, format.getInteger(MediaFormat.KEY_SAMPLE_RATE), info.presentationTimeUs)
                }
                codec.releaseOutputBuffer(index, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
            }
        } finally {
            codec?.release()
            extractor.release()
        }
    }

    private fun MediaExtractor.selectAudioTrack(): MediaFormat? {
        for (i in 0 until trackCount) {
            val format = getTrackFormat(i)
            if (format.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                selectTrack(i)
                return format
            }
        }
        return null
    }

    private fun MediaFormat.isFloat() = containsKey(MediaFormat.KEY_PCM_ENCODING) &&
            getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT

    private fun mixDown(buffer: ByteBuffer, channels: Int, isFloat: Boolean, output: FloatArray, count: Int) {
        buffer.order(ByteOrder.nativeOrder())
        // Copied at once, as reading buffers one value at a time is slow.
        if (isFloat) {
            val values = FloatArray(count * channels).also { buffer.asFloatBuffer().get(it) }
            for (i in 0 until count) {
                var sum = 0f
                for (c in 0 until channels) sum += values[i * channels + c]
                output[i] = sum / channels
            }
        } else {
            val values = ShortArray(count * channels).also { buffer.asShortBuffer().get(it) }
            for (i in 0 until count) {
                var sum = 0
                for (c in 0 until channels) sum += values[i * channels + c]
                output[i] = sum / (32768f * channels)
            }
        }
    }
}
