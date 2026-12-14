package de.loicezt.stickers.audio

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTimestamp
import android.media.MediaRecorder
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max

/**
 * Records the microphone to the WAV file [output].
 *
 * Unlike with MediaRecorder, the time of the first sample is known, which is needed to sync the sound with a video.
 */
class SoundRecorder(private val output: File) {
    @Volatile
    private var isStopping = false
    private val startTime = CompletableDeferred<Long>()

    /** Completes the file, and returns when its first sample was recorded, in microseconds of System.nanoTime. */
    suspend fun stop(): Long {
        isStopping = true
        return startTime.await()
    }

    /** Records until [stop] is called, and sends the volume from 0 to 1. Deletes the file if it's cancelled. */
    suspend fun record(onLevel: suspend (Double) -> Unit) {
        try {
            startTime.complete(withContext(Dispatchers.IO) { recordTo(onLevel) })
        } catch (e: Throwable) {
            output.delete()
            startTime.completeExceptionally(e)
            throw e
        }
    }

    // It's asked for before recording.
    @SuppressLint("MissingPermission")
    private suspend fun recordTo(onLevel: suspend (Double) -> Unit): Long {
        val minSize = AudioRecord.getMinBufferSize(SAMPLE_RATE, CHANNEL, ENCODING)
        // Up to a second, so that nothing is lost while the app is busy.
        val recorder = AudioRecord(
            MediaRecorder.AudioSource.MIC, SAMPLE_RATE, CHANNEL, ENCODING, max(minSize, SAMPLE_RATE * 2)
        )
        try {
            if (recorder.state != AudioRecord.STATE_INITIALIZED) throw IOException("The microphone isn't available")
            recorder.startRecording()
            if (recorder.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                throw IOException("The microphone is being used")
            }
            return RandomAccessFile(output, "rw").use { file ->
                file.setLength(0)
                file.write(ByteArray(HEADER_SIZE))
                val start = readTo(file, recorder, onLevel)
                file.seek(0)
                file.write(createHeader((file.length() - HEADER_SIZE).toInt()))
                start
            }
        } finally {
            recorder.release()
        }
    }

    private suspend fun readTo(file: RandomAccessFile, recorder: AudioRecord, onLevel: suspend (Double) -> Unit): Long {
        val samples = ShortArray(CHUNK)
        val bytes = ByteBuffer.allocate(CHUNK * 2).order(ByteOrder.LITTLE_ENDIAN)
        val timestamp = AudioTimestamp()
        var start: Long? = null
        var fallbackStart = Long.MAX_VALUE
        var total = 0L
        var chunks = 0
        var peak = 0
        while (!isStopping) {
            currentCoroutineContext().ensureActive()
            val count = recorder.read(samples, 0, CHUNK)
            if (count < 0) throw IOException("Couldn't read from the microphone ($count)")
            if (count == 0) continue
            total += count
            // Samples are never read before they are recorded, so the earliest is the closest one.
            fallbackStart = minOf(fallbackStart, System.nanoTime() / 1000 - total * 1_000_000 / SAMPLE_RATE)
            if (recorder.getTimestamp(timestamp, AudioTimestamp.TIMEBASE_MONOTONIC) == AudioRecord.SUCCESS) {
                start = timestamp.nanoTime / 1000 - timestamp.framePosition * 1_000_000 / SAMPLE_RATE
            }
            bytes.clear()
            for (i in 0 until count) {
                bytes.putShort(samples[i])
                peak = max(peak, abs(samples[i].toInt()))
            }
            file.write(bytes.array(), 0, count * 2)
            if (++chunks % CHUNKS_PER_LEVEL == 0) {
                onLevel(peak / 32768.0)
                peak = 0
            }
        }
        return start ?: fallbackStart
    }

    private fun createHeader(size: Int): ByteArray =
        ByteBuffer.allocate(HEADER_SIZE).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray())
            putInt(HEADER_SIZE - 8 + size)
            put("WAVEfmt ".toByteArray())
            putInt(16)
            // PCM, mono
            putShort(1)
            putShort(1)
            putInt(SAMPLE_RATE)
            putInt(SAMPLE_RATE * 2)
            putShort(2)
            putShort(16)
            put("data".toByteArray())
            putInt(size)
        }.array()

    private companion object {
        const val SAMPLE_RATE = 48000
        const val CHANNEL = AudioFormat.CHANNEL_IN_MONO
        const val ENCODING = AudioFormat.ENCODING_PCM_16BIT
        const val HEADER_SIZE = 44

        /** 10 ms */
        const val CHUNK = SAMPLE_RATE / 100
        const val CHUNKS_PER_LEVEL = 5
    }
}
