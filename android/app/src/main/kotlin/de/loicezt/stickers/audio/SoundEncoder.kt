package de.loicezt.stickers.audio

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Creates the sounds of stickers, in the formats WhatsApp accepts. */
object SoundEncoder {
    private const val SAMPLE_RATE = 48000
    private const val MAX_DURATION_US = 10_000_000
    private const val MAX_SAMPLES = 10 * SAMPLE_RATE

    /** AAC files are a bit longer than their content, as it's encoded in blocks and starts with silence. */
    private const val MAX_AAC_SAMPLES = MAX_SAMPLES * 98 / 100

    /** Some readers count the silence before the content of Opus files too, which is at most one packet. */
    private const val MAX_OPUS_SAMPLES = MAX_SAMPLES - 960
    private const val OPUS_BIT_RATE = 48000
    private const val AAC_BIT_RATE = 80000

    /** 20 ms, the duration of the packets of Android's encoder. */
    private const val OPUS_FRAME = 960
    private const val AAC_FRAME = 1024

    /** The delay added by the Opus encoder, unless it says otherwise. */
    private const val DEFAULT_PRE_SKIP = 312

    /**
     * Encodes the audio of [input] between [startUs] and [endUs], sped up by [speed], to a file named [outputBase]
     * followed by the extension of its format. Returns that file.
     */
    suspend fun encode(input: String, outputBase: String, startUs: Long, endUs: Long, speed: Double): File {
        val lastUs = min(endUs, startUs + (MAX_DURATION_US * speed).toLong())
        val (decoded, sampleRate) = decodeRange(input, startUs, lastUs)
        val atSpeed = AudioProcessing.changeSpeed(decoded, sampleRate, speed)
        currentCoroutineContext().ensureActive()
        var samples = AudioProcessing.resample(atSpeed, sampleRate, SAMPLE_RATE)
        if (samples.isEmpty()) throw IOException("No audio in this range")
        if (samples.size > MAX_SAMPLES) samples = samples.copyOf(MAX_SAMPLES)
        AudioProcessing.normalize(samples)
        currentCoroutineContext().ensureActive()

        // WhatsApp recommends Opus, but devices can only encode it since Android 10.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                val bytes = encodeOpus(samples.copyOf(min(samples.size, MAX_OPUS_SAMPLES)).also(::fade))
                return File("$outputBase.opus").apply { writeBytes(bytes) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w("SoundEncoder", "Couldn't encode to Opus", e)
            }
        }
        if (samples.size > MAX_AAC_SAMPLES) samples = samples.copyOf(MAX_AAC_SAMPLES)
        fade(samples)
        return File("$outputBase.m4a").also { encodeAac(samples, it) }
    }

    private fun fade(samples: FloatArray) = AudioProcessing.fadeEdges(samples, SAMPLE_RATE / 333, SAMPLE_RATE / 100)

    /** The samples between [startUs] and [endUs] and their rate. Gaps are silent, to stay in sync with a video. */
    private suspend fun decodeRange(path: String, startUs: Long, endUs: Long): Pair<FloatArray, Int> {
        var output = FloatArray(0)
        var rate = 0
        var end = 0
        var next: Int? = null
        AudioDecoder.decode(path, startUs, endUs) { samples, count, sampleRate, timeUs ->
            if (rate == 0) {
                rate = sampleRate
                output = FloatArray(((endUs - startUs) * rate / 1_000_000).toInt())
            }
            var position = ((timeUs - startUs) * rate / 1_000_000.0).roundToInt()
            // The times aren't exact.
            next?.let { if (abs(position - it) < rate / 50) position = it }
            next = position + count
            val from = max(0, -position)
            val to = min(count, output.size - position)
            if (from < to) {
                samples.copyInto(output, position + from, from, to)
                end = max(end, position + to)
            }
        }
        return Pair(output.copyOf(end), max(rate, 1))
    }

    private suspend fun encodeOpus(samples: FloatArray): ByteArray {
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, SAMPLE_RATE, 1)
        format.setInteger(MediaFormat.KEY_BIT_RATE, OPUS_BIT_RATE)
        var preSkip = DEFAULT_PRE_SKIP
        val packets = mutableListOf<ByteArray>()
        // Up to two more packets, as the encoder delays the sound.
        val padded = samples.copyOf((samples.size / OPUS_FRAME + 2) * OPUS_FRAME)
        runEncoder(
            format, padded, OPUS_FRAME,
            onFormat = { preSkip = it.getByteBuffer("csd-0")?.let(::readPreSkip) ?: preSkip },
            onPacket = { packet, _ -> packets.add(packet) }
        )
        return OggOpus.mux(packets, preSkip, samples.size)
    }

    /** Reads the delay of the encoder from its header, which some versions of Android put into another structure. */
    private fun readPreSkip(header: ByteBuffer): Int? {
        val bytes = ByteArray(header.remaining()).also { header.duplicate().get(it) }
        val start = String(bytes, Charsets.ISO_8859_1).indexOf("OpusHead")
        if (start < 0 || start + 12 > bytes.size) return null
        val preSkip = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).getShort(start + 10).toInt()
        return preSkip.takeIf { it in 1..OPUS_FRAME }
    }

    private suspend fun encodeAac(samples: FloatArray, output: File) {
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, SAMPLE_RATE, 1)
        format.setInteger(MediaFormat.KEY_BIT_RATE, AAC_BIT_RATE)
        format.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
        val muxer = MediaMuxer(output.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            var track = -1
            runEncoder(
                format, samples, AAC_FRAME,
                onFormat = {
                    if (track < 0) {
                        track = muxer.addTrack(it)
                        muxer.start()
                    }
                },
                onPacket = { packet, info ->
                    info.offset = 0
                    muxer.writeSampleData(track, ByteBuffer.wrap(packet), info)
                }
            )
            muxer.stop()
        } finally {
            muxer.release()
        }
        val bytes = output.readBytes()
        // WhatsApp rejects files of any other brand, like the one Android writes.
        "ftypM4A ".toByteArray().copyInto(bytes, 4)
        hideEditLists(bytes, 0, bytes.size)
        output.writeBytes(bytes)
    }

    /**
     * WhatsApp rejects files with edit lists (moov/trak/edts), which Android adds in some cases. They are turned into
     * unused space, so nothing else in the file moves.
     */
    private fun hideEditLists(bytes: ByteArray, start: Int, end: Int) {
        val buffer = ByteBuffer.wrap(bytes)
        var offset = start
        while (offset + 8 <= end) {
            // Android always writes the size of the audio in 64 bits.
            val isLong = buffer.getInt(offset) == 1 && offset + 16 <= end
            val header = if (isLong) 16 else 8
            val size = if (isLong) buffer.getLong(offset + 8) else buffer.getInt(offset).toLong()
            if (size < header || size > end - offset) break
            val boxEnd = offset + size.toInt()
            when (String(bytes, offset + 4, 4, Charsets.ISO_8859_1)) {
                "moov", "trak" -> hideEditLists(bytes, offset + header, boxEnd)
                "edts" -> "free".toByteArray().copyInto(bytes, offset + 4)
            }
            offset = boxEnd
        }
    }

    /** Encodes [samples] in buffers of [frameSize], so that each one becomes one packet. */
    private suspend fun runEncoder(
        format: MediaFormat,
        samples: FloatArray,
        frameSize: Int,
        onFormat: (MediaFormat) -> Unit,
        onPacket: (ByteArray, MediaCodec.BufferInfo) -> Unit
    ) {
        val codec = MediaCodec.createEncoderByType(format.getString(MediaFormat.KEY_MIME)!!)
        try {
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            val info = MediaCodec.BufferInfo()
            var position = 0
            var inputDone = false
            while (true) {
                currentCoroutineContext().ensureActive()
                while (!inputDone) {
                    val index = codec.dequeueInputBuffer(0)
                    if (index < 0) break
                    val count = min(frameSize, samples.size - position)
                    val buffer = codec.getInputBuffer(index)!!.order(ByteOrder.nativeOrder())
                    for (i in 0 until count) {
                        val value = (samples[position + i] * Short.MAX_VALUE).roundToInt()
                        buffer.putShort(value.coerceIn(-32768, 32767).toShort())
                    }
                    inputDone = count == 0
                    codec.queueInputBuffer(
                        index, 0, count * 2, position * 1_000_000L / SAMPLE_RATE,
                        if (inputDone) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0
                    )
                    position += count
                }
                val index = codec.dequeueOutputBuffer(info, 10_000)
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) onFormat(codec.outputFormat)
                if (index < 0) continue
                val isLast = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                    val packet = ByteArray(info.size)
                    val buffer = codec.getOutputBuffer(index)!!
                    buffer.position(info.offset)
                    buffer.get(packet)
                    onPacket(packet, info)
                }
                codec.releaseOutputBuffer(index, false)
                if (isLast) break
            }
        } finally {
            codec.release()
        }
    }
}
