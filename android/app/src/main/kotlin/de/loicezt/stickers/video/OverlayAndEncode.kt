package de.loicezt.stickers.video

import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.graphics.createBitmap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeoutException


class OverlayAndEncode {

    enum class State {
        IDLE, RUNNING, SUCCESS, FAILED, CANCELLED
    }

    private val _status = MutableStateFlow(State.IDLE)
    val status = _status.asStateFlow()

    private val _progress = MutableStateFlow(ProgressState())
    val progress = _progress.asStateFlow()

    private val scope = CoroutineScope(Dispatchers.Default + SupervisorJob())
    private var encodeJob: Job? = null

    companion object {
        private const val LOG_TAG = "OverlayAndEncode"
        private const val OUTPUT_DIMENSION = 512

        /** Of the progress, the rest is for encoding. */
        private const val DECODING = 0.4f
    }

    /**
     * Starts the video overlay and WebP encoding process.
     * @param videoFile The source video file.
     * @param overlayFile The static WebP image to overlay.
     * @param outputFile The destination file for the animated WebP.
     * @param maxBytes The size the result must fit in.
     */
    fun start(
        videoFile: File,
        overlayFile: File,
        outputFile: File,
        maxBytes: Int
    ) {
        if (_status.value == State.RUNNING) {
            Log.w(LOG_TAG, "Encoding is already in progress. Ignoring new request.")
            return
        }

        // Set before returning: Flutter listens for updates right after, and would
        // otherwise mistake the result of the previous run for this one's.
        _progress.value = ProgressState()
        _status.value = State.RUNNING
        encodeJob = scope.launch {
            try {
                val webpData = doOverlayAndEncode(videoFile, overlayFile, maxBytes)
                if (webpData != null) {
                    outputFile.writeBytes(webpData)
                    _status.value = State.SUCCESS
                    Log.d(LOG_TAG, "Encoding finished successfully.")
                } else {
                    throw IllegalStateException("Encoding produced no data.")
                }
            } catch (e: CancellationException) {
                _status.value = State.CANCELLED
                Log.d(LOG_TAG, "Encoding was cancelled.")
            } catch (e: Exception) {
                _status.value = State.FAILED
                Log.e(LOG_TAG, "Encoding failed with an exception.", e)
            } finally {
                val finalState = _progress.value
                _progress.value =
                    finalState.copy(progress = 1f, currentFrame = finalState.totalFrames)
            }
        }
    }

    fun cancel() {
        encodeJob?.cancel()
    }

    fun release() {
        scope.cancel()
    }

    private suspend fun doOverlayAndEncode(
        videoFile: File,
        overlayFile: File,
        maxBytes: Int
    ): ByteArray? {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        val glProcessor = OverlayGL()
        val webpEncoder = LibWebP()
        val encoder = webpEncoder.nativeNewEncoder()
        var overlayBitmap: Bitmap? = null

        return withContext(Dispatchers.IO) {
            try {
                // 1. Extractor Setup
                extractor.setDataSource(videoFile.absolutePath)
                val videoTrackIndex = (0 until extractor.trackCount).indexOfFirst {
                    extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)
                        ?.startsWith("video/") == true
                }
                if (videoTrackIndex == -1) throw IllegalStateException("No video track found")

                val inputFormat = extractor.getTrackFormat(videoTrackIndex)
                extractor.selectTrack(videoTrackIndex)

                val videoWidth = inputFormat.getInteger(MediaFormat.KEY_WIDTH)
                val videoHeight = inputFormat.getInteger(MediaFormat.KEY_HEIGHT)
                val durationUs = inputFormat.getLong(MediaFormat.KEY_DURATION)

                val frameRate = if (inputFormat.containsKey(MediaFormat.KEY_FRAME_RATE)) {
                    inputFormat.getInteger(MediaFormat.KEY_FRAME_RATE)
                } else {
                    30
                }
                val totalFrames = ((durationUs / 1_000_000.0) * frameRate).toInt()
                _progress.value = ProgressState(totalFrames = totalFrames)

                val webpBytes = overlayFile.readBytes()
                val webpInfo = webpEncoder.nativeGetInfo(webpBytes)
                    ?: throw IllegalStateException("Could not read WebP overlay info.")
                val overlayWidth = webpInfo[0]
                val overlayHeight = webpInfo[1]

                overlayBitmap = createBitmap(overlayWidth, overlayHeight)
                val pixelBufferForOverlay = ByteBuffer.allocateDirect(overlayWidth * overlayHeight * 4)
                if (!webpEncoder.nativeDecode(webpBytes, pixelBufferForOverlay, overlayWidth * 4)) {
                    throw IllegalStateException("Failed to decode WebP overlay image.")
                }
                pixelBufferForOverlay.rewind()
                overlayBitmap.copyPixelsFromBuffer(pixelBufferForOverlay)

                glProcessor.setup(OUTPUT_DIMENSION, OUTPUT_DIMENSION, videoWidth, videoHeight)

                decoder = MediaCodec.createDecoderByType(inputFormat.getString(MediaFormat.KEY_MIME)!!)
                decoder.configure(inputFormat, glProcessor.decoderInputSurface, null, 0)
                decoder.start()

                val decoderBufferInfo = MediaCodec.BufferInfo()
                var isInputDone = false
                var isDecoderOutputDone = false
                var currentFrame = 0
                val pixelBufferForReadback =
                    ByteBuffer.allocateDirect(OUTPUT_DIMENSION * OUTPUT_DIMENSION * 4)

                var firstTimestampMs = -1

                while (!isDecoderOutputDone) {
                    ensureActive()
                    if (!isInputDone) {
                        val inputBufferIndex = decoder.dequeueInputBuffer(10000L)
                        if (inputBufferIndex >= 0) {
                            val sampleSize =
                                extractor.readSampleData(decoder.getInputBuffer(inputBufferIndex)!!, 0)
                            if (sampleSize < 0) {
                                decoder.queueInputBuffer(
                                    inputBufferIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )
                                isInputDone = true
                            } else {
                                decoder.queueInputBuffer(
                                    inputBufferIndex, 0, sampleSize, extractor.sampleTime, 0
                                )
                                extractor.advance()
                            }
                        }
                    }

                    val outputBufferIndex = decoder.dequeueOutputBuffer(decoderBufferInfo, 10000L)
                    if (outputBufferIndex >= 0) {
                        if (decoderBufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                            isDecoderOutputDone = true
                        }

                        val processThisFrame = decoderBufferInfo.size > 0
                        val timestampMs = (decoderBufferInfo.presentationTimeUs / 1000).toInt()
                        decoder.releaseOutputBuffer(outputBufferIndex, processThisFrame)

                        if (processThisFrame) {
                            try {
                                glProcessor.awaitNewFrame()
                                glProcessor.drawFrame(overlayBitmap)
                                glProcessor.readPixels(pixelBufferForReadback)

                                if (firstTimestampMs == -1) firstTimestampMs = timestampMs
                                webpEncoder.nativeAddFrame(
                                    encoder, pixelBufferForReadback, timestampMs - firstTimestampMs
                                )

                                currentFrame++
                                val progressPercentage =
                                    decoderBufferInfo.presentationTimeUs.toFloat() / durationUs.toFloat()
                                _progress.value =
                                    ProgressState(progressPercentage * DECODING, currentFrame, totalFrames)

                            } catch (e: TimeoutException) {
                                Log.w(LOG_TAG, "Timeout waiting for frame.")
                            }
                        }
                    }
                }
                encode(webpEncoder, encoder, maxBytes)
            } finally {
                webpEncoder.nativeDeleteEncoder(encoder)
                extractor.release()
                decoder?.stop(); decoder?.release()
                glProcessor.release()
                overlayBitmap?.recycle()
            }
        }
    }

    /** Encodes the frames given to [encoder] while reporting the progress. */
    private suspend fun encode(webp: LibWebP, encoder: Long, maxBytes: Int): ByteArray? = coroutineScope {
        val state = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val reporting = launch {
            try {
                while (true) {
                    delay(50)
                    val encoded = state.getInt(0) / 1000f
                    _progress.value = _progress.value.copy(progress = DECODING + (1 - DECODING) * encoded)
                }
            } finally {
                // Only has an effect if the export was cancelled, as the encoder is done otherwise.
                state.putInt(4, 1)
            }
        }
        val result = webp.nativeEncode(encoder, maxBytes, state)
        reporting.cancel()
        result
    }
}