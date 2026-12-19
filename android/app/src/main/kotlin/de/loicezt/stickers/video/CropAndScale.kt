package de.loicezt.stickers.video

import android.graphics.RectF
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.util.Log
import androidx.annotation.RequiresApi
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeoutException
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Data class to hold all progress information.
 * @param progress A float between 0.0 and 1.0 representing the overall progress.
 * @param currentFrame The number of frames processed so far.
 * @param totalFrames The estimated total number of frames in the source video.
 */

class CropAndScale {

    /**
     * Represents the current state of the transcoder.
     */
    enum class State {
        IDLE,       // Not doing anything
        RUNNING,    // Transcoding is in progress
        SUCCESS,    // Transcoding finished successfully
        FAILED,     // Transcoding failed with an error
        CANCELLED   // Transcoding was cancelled by the user
    }

    private val _status = MutableStateFlow(State.IDLE)
    val status = _status.asStateFlow()

    private val _progress = MutableStateFlow(ProgressState())
    val progress = _progress.asStateFlow()

    private val scope = CoroutineScope(Dispatchers.Default + SupervisorJob())
    private var transcodeJob: Job? = null

    companion object {
        private const val LOG_TAG = "CropAndScale"
        private const val TARGET_LONGEST_SIDE = 512

        /** The sticker can have less, which is chosen when it's encoded. */
        private const val MAX_FPS = 30
    }

    /**
     * Starts the video transcoding process.
     * This function is non-blocking. Observe the `status` and `progress` flows for updates.
     * @param inputFile The source video file.
     * @param outputFile The destination for the transcoded MP4 file.
     * @param startTimeUs The start time for the trim in microseconds. If null, starts from the beginning.
     * @param endTimeUs The end time for the trim in microseconds. If null, goes to the end.
     * @param cropLeft The crop is a fraction of the video after it's rotated clockwise by [rotationDegrees].
     */
    fun start(
        inputFile: File,
        outputFile: File,
        startTimeUs: Long,
        endTimeUs: Long,
        speed: Double = 1.0,
        cropLeft: Float = 0f,
        cropTop: Float = 0f,
        cropRight: Float = 1f,
        cropBottom: Float = 1f,
        rotationDegrees: Int = 0,
        stretch: Boolean = false
    ) {
        if (_status.value == State.RUNNING) {
            Log.w(LOG_TAG, "Transcoding is already in progress. Ignoring new request.")
            return
        }

        // Set before returning: Flutter listens for updates right after, and would
        // otherwise mistake the result of the previous run for this one's.
        _progress.value = ProgressState()
        _status.value = State.RUNNING
        transcodeJob = scope.launch {
            try {
                doTranscode(
                    inputFile,
                    outputFile,
                    startTimeUs,
                    endTimeUs,
                    speed,
                    cropLeft,
                    cropTop,
                    cropRight,
                    cropBottom,
                    rotationDegrees,
                    stretch
                )
                _status.value = State.SUCCESS
                Log.d(LOG_TAG, "Transcoding finished successfully.")
            } catch (e: CancellationException) {
                _status.value = State.CANCELLED
                Log.d(LOG_TAG, "Transcoding was cancelled.")
            } catch (e: Exception) {
                _status.value = State.FAILED
                Log.e(LOG_TAG, "Transcoding failed with an exception.", e)
            } finally {
                val finalState = _progress.value
                _progress.value =
                    finalState.copy(progress = 1f, currentFrame = finalState.totalFrames)
            }
        }
    }

    /**
     * Cancels the currently running transcoding job.
     */
    fun cancel() {
        transcodeJob?.cancel()
    }

    /**
     * Cleans up resources. Should be called when the transcoder is no longer needed.
     */
    fun release() {
        scope.cancel()
    }

    private suspend fun doTranscode(
        inputFile: File,
        outputFile: File,
        startTimeUs: Long,
        endTimeUs: Long,
        speed: Double,
        cropLeft: Float,
        cropTop: Float,
        cropRight: Float,
        cropBottom: Float,
        rotationDegrees: Int,
        stretch: Boolean
    ) {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        var encoder: MediaCodec? = null
        var muxer: MediaMuxer? = null
        val glProcessor = CropScaleGL()
        val transcoderExecutor = Executors.newSingleThreadExecutor()

        try {
            extractor.setDataSource(inputFile.absolutePath)
            var videoTrackIndex = -1
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                if (format.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true) {
                    videoTrackIndex = i
                    break
                }
            }
            if (videoTrackIndex == -1) throw IllegalStateException("No video track found")

            val inputFormat = extractor.getTrackFormat(videoTrackIndex)
            extractor.selectTrack(videoTrackIndex)

            val originalDurationUs = inputFormat.getLong(MediaFormat.KEY_DURATION)
            val effectiveStartTimeUs = startTimeUs
            val effectiveEndTimeUs = min(endTimeUs, originalDurationUs)
            val originalTrimmedDurationUs = effectiveEndTimeUs - effectiveStartTimeUs
            if (originalTrimmedDurationUs <= 0) throw IllegalArgumentException("End time must be after start time.")
            val safeSpeed = if (speed <= 0.0) 1.0 else speed
            val trimmedDurationUs = (originalTrimmedDurationUs / safeSpeed).toLong()
            if (trimmedDurationUs <= 0) throw IllegalArgumentException("Trimmed duration must be positive.")

            extractor.seekTo(effectiveStartTimeUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)

            val videoWidth = inputFormat.getInteger(MediaFormat.KEY_WIDTH)
            val videoHeight = inputFormat.getInteger(MediaFormat.KEY_HEIGHT)

            val originalFrameRate = if (inputFormat.containsKey(MediaFormat.KEY_FRAME_RATE)) {
                inputFormat.getInteger(MediaFormat.KEY_FRAME_RATE)
            } else {
                MAX_FPS
            }
            val limiter = FrameRateLimiter(originalFrameRate * safeSpeed, MAX_FPS)
            val targetFrameRate = limiter.fps.roundToInt().coerceAtLeast(1)
            val totalFrames = ((trimmedDurationUs / 1_000_000.0) * targetFrameRate).toInt()
            _progress.value = ProgressState(totalFrames = totalFrames)

            val rotation = if (inputFormat.containsKey(MediaFormat.KEY_ROTATION)) {
                inputFormat.getInteger(MediaFormat.KEY_ROTATION)
            } else {
                0
            }

            val rotatedWidth: Int
            val rotatedHeight: Int
            if (rotation == 90 || rotation == 270) {
                rotatedWidth = videoHeight
                rotatedHeight = videoWidth
            } else {
                rotatedWidth = videoWidth
                rotatedHeight = videoHeight
            }

            val normRotation = ((rotationDegrees % 360) + 360) % 360
            // The crop in the video before it's rotated.
            val sourceCrop = when (normRotation) {
                90 -> RectF(cropTop, 1 - cropRight, cropBottom, 1 - cropLeft)
                180 -> RectF(1 - cropRight, 1 - cropBottom, 1 - cropLeft, 1 - cropTop)
                270 -> RectF(1 - cropBottom, cropLeft, 1 - cropTop, cropRight)
                else -> RectF(cropLeft, cropTop, cropRight, cropBottom)
            }
            val cropWidthRatio = sourceCrop.width().coerceIn(0.01f, 1.0f)
            val cropHeightRatio = sourceCrop.height().coerceIn(0.01f, 1.0f)

            val effectiveRotatedWidth: Int
            val effectiveRotatedHeight: Int
            if (normRotation == 90 || normRotation == 270) {
                effectiveRotatedWidth = (rotatedHeight * cropHeightRatio).toInt()
                effectiveRotatedHeight = (rotatedWidth * cropWidthRatio).toInt()
            } else {
                effectiveRotatedWidth = (rotatedWidth * cropWidthRatio).toInt()
                effectiveRotatedHeight = (rotatedHeight * cropHeightRatio).toInt()
            }

            val outputWidth: Int
            val outputHeight: Int
            if (stretch) {
                outputWidth = TARGET_LONGEST_SIDE
                outputHeight = TARGET_LONGEST_SIDE
            } else if (effectiveRotatedWidth > effectiveRotatedHeight) {
                outputWidth = TARGET_LONGEST_SIDE
                outputHeight =
                    (TARGET_LONGEST_SIDE * (effectiveRotatedHeight.toFloat() / effectiveRotatedWidth.toFloat())).toInt()
            } else {
                outputHeight = TARGET_LONGEST_SIDE
                outputWidth =
                    (TARGET_LONGEST_SIDE * (effectiveRotatedWidth.toFloat() / effectiveRotatedHeight.toFloat())).toInt()
            }
            val finalOutputWidth = if (outputWidth % 2 == 1) outputWidth - 1 else outputWidth
            val finalOutputHeight = if (outputHeight % 2 == 1) outputHeight - 1 else outputHeight

            muxer = MediaMuxer(outputFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            val outputFormat = MediaFormat.createVideoFormat(
                MediaFormat.MIMETYPE_VIDEO_AVC, finalOutputWidth, finalOutputHeight
            ).apply {
                setInteger(
                    MediaFormat.KEY_COLOR_FORMAT,
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
                )
                setInteger(MediaFormat.KEY_BIT_RATE, 6_000_000)
                setInteger(MediaFormat.KEY_FRAME_RATE, targetFrameRate)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
            }
            encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            encoder.configure(outputFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            val encoderInputSurface = encoder.createInputSurface()
            encoder.start()

            glProcessor.setup(encoderInputSurface, finalOutputWidth, finalOutputHeight)
            glProcessor.setCropAndRotation(
                sourceCrop.left, sourceCrop.top, sourceCrop.right, sourceCrop.bottom, normRotation
            )
            decoder = MediaCodec.createDecoderByType(inputFormat.getString(MediaFormat.KEY_MIME)!!)
            decoder.configure(inputFormat, glProcessor.decoderInputSurface, null, 0)
            decoder.start()

            // The writer is a child of this job, so that its errors end up here instead of crashing the
            // app, and so that it's done with the codecs before they are released.
            coroutineScope {
                launch(transcoderExecutor.asCoroutineDispatcher()) {
                    writeEncodedFrames(encoder, muxer) { isActive }
                }

                val decoderBufferInfo = MediaCodec.BufferInfo()
                var isInputDone = false
                var isDecoderOutputDone = false
                var currentFrame = 0

                while (!isDecoderOutputDone && isActive) {
                    if (!isInputDone) {
                        val inputBufferIndex = decoder.dequeueInputBuffer(10000L)
                        if (inputBufferIndex >= 0) {
                            val sampleTime = extractor.sampleTime
                            if (sampleTime < 0 || sampleTime > effectiveEndTimeUs) {
                                decoder.queueInputBuffer(
                                    inputBufferIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )
                                isInputDone = true
                            } else {
                                val sampleSize = extractor.readSampleData(
                                    decoder.getInputBuffer(inputBufferIndex)!!, 0
                                )
                                decoder.queueInputBuffer(
                                    inputBufferIndex, 0, sampleSize, sampleTime, 0
                                )
                                extractor.advance()
                            }
                        }
                    }

                    val outputBufferIndex = decoder.dequeueOutputBuffer(decoderBufferInfo, 10000L)
                    if (outputBufferIndex >= 0) {
                        if (decoderBufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                            encoder.signalEndOfInputStream()
                            isDecoderOutputDone = true
                        }

                        val isFrameInRange = decoderBufferInfo.size > 0 &&
                                decoderBufferInfo.presentationTimeUs >= effectiveStartTimeUs

                        val adjustedTimestampUs =
                            ((decoderBufferInfo.presentationTimeUs - effectiveStartTimeUs) / safeSpeed).toLong()
                        val renderThisFrame = isFrameInRange && limiter.keeps(adjustedTimestampUs)

                        decoder.releaseOutputBuffer(outputBufferIndex, renderThisFrame)

                        if (renderThisFrame) {
                            try {
                                glProcessor.awaitNewFrame()
                                val timestampNs = adjustedTimestampUs * 1000L
                                glProcessor.drawFrame(timestampNs)

                                currentFrame++
                                val progressPercentage =
                                    (adjustedTimestampUs.toFloat() / trimmedDurationUs.toFloat()).coerceIn(0f, 1f)
                                _progress.value =
                                    ProgressState(progressPercentage, currentFrame, totalFrames)

                            } catch (e: TimeoutException) {
                                Log.w(LOG_TAG, "Timeout waiting for frame.")
                            }
                        }
                    }
                }
            }
            // Finishes the file. Fails if it's incomplete, unlike when releasing.
            muxer.stop()
        } finally {
            // Each can fail if something went wrong before, which must not hide the original error
            // or keep the others from being released.
            release("extractor") { extractor.release() }
            release("decoder") { decoder?.release() }
            release("encoder") { encoder?.release() }
            release("muxer") { muxer?.release() }
            release("OpenGL") { glProcessor.release() }
            transcoderExecutor.shutdown()
        }
    }

    /** Writes what comes out of [encoder] to [muxer] until the end of the stream. */
    private fun writeEncodedFrames(encoder: MediaCodec, muxer: MediaMuxer, isActive: () -> Boolean) {
        val bufferInfo = MediaCodec.BufferInfo()
        var trackIndex = -1
        while (isActive()) {
            val bufferIndex = encoder.dequeueOutputBuffer(bufferInfo, 10000L)
            if (bufferIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                trackIndex = muxer.addTrack(encoder.outputFormat)
                muxer.start()
            } else if (bufferIndex >= 0) {
                // The codec config is already in the output format, and some encoders send it before
                // the format. The buffer that ends the stream can be empty and without a valid time.
                val isConfig = bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                if (!isConfig && bufferInfo.size > 0) {
                    if (trackIndex == -1) throw IllegalStateException("Muxer not started")
                    val encodedData = encoder.getOutputBuffer(bufferIndex)!!
                    muxer.writeSampleData(trackIndex, encodedData, bufferInfo)
                }
                encoder.releaseOutputBuffer(bufferIndex, false)
                if (bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
            }
        }
    }

    private inline fun release(name: String, block: () -> Unit) {
        try {
            block()
        } catch (e: Exception) {
            Log.w(LOG_TAG, "Could not release the $name", e)
        }
    }
}