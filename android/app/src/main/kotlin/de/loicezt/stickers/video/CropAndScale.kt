package de.loicezt.stickers.video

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
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeoutException
import kotlin.math.min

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
    }

    /**
     * Starts the video transcoding process.
     * This function is non-blocking. Observe the `status` and `progress` flows for updates.
     * @param inputFile The source video file.
     * @param outputFile The destination for the transcoded MP4 file.
     * @param startTimeUs The start time for the trim in microseconds. If null, starts from the beginning.
     * @param endTimeUs The end time for the trim in microseconds. If null, goes to the end.
     * @param maxFps The maximum frames per second for the output video. If null, uses original FPS.
     */
    fun start(
        inputFile: File,
        outputFile: File,
        startTimeUs: Long,
        endTimeUs: Long,
        maxFps: Int,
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
                    maxFps,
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
        maxFps: Int,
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
                24
            }
            val targetFrameRate = min(maxFps, originalFrameRate)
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

            val cropWidthRatio = (cropRight - cropLeft).coerceIn(0.01f, 1.0f)
            val cropHeightRatio = (cropBottom - cropTop).coerceIn(0.01f, 1.0f)

            val effectiveRotatedWidth: Int
            val effectiveRotatedHeight: Int
            val normRotation = ((rotationDegrees % 360) + 360) % 360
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
            glProcessor.setCropAndRotation(cropLeft, cropTop, cropRight, cropBottom, normRotation)
            decoder = MediaCodec.createDecoderByType(inputFormat.getString(MediaFormat.KEY_MIME)!!)
            decoder.configure(inputFormat, glProcessor.decoderInputSurface, null, 0)
            decoder.start()

            var videoTrackMuxerIndex = -1
            var isMuxerStarted = false
            val encoderDone = Job()
            scope.launch(transcoderExecutor.asCoroutineDispatcher()) {
                val bufferInfo = MediaCodec.BufferInfo()
                while (isActive) {
                    val bufferIndex = encoder.dequeueOutputBuffer(bufferInfo, 10000L)
                    if (bufferIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        videoTrackMuxerIndex = muxer.addTrack(encoder.outputFormat)
                        muxer.start()
                        isMuxerStarted = true
                    } else if (bufferIndex >= 0) {
                        if (!isMuxerStarted) throw IllegalStateException("Muxer not started")
                        val encodedData = encoder.getOutputBuffer(bufferIndex)!!
                        muxer.writeSampleData(videoTrackMuxerIndex, encodedData, bufferInfo)
                        encoder.releaseOutputBuffer(bufferIndex, false)
                        if (bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                    }
                }
                encoderDone.complete()
            }

            val decoderBufferInfo = MediaCodec.BufferInfo()
            var isInputDone = false
            var isDecoderOutputDone = false
            var currentFrame = 0
            var lastRenderedTimestampNs = -1L
            val frameIntervalNs = 1_000_000_000L / targetFrameRate

            while (!isDecoderOutputDone && currentCoroutineContext().isActive) {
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

                    // Frame dropping
                    var renderThisFrame = isFrameInRange
                    if (isFrameInRange) {
                        val currentTimestampNs =
                            (((decoderBufferInfo.presentationTimeUs - effectiveStartTimeUs) * 1000L) / safeSpeed).toLong()
                        if (lastRenderedTimestampNs != -1L && currentTimestampNs - lastRenderedTimestampNs < frameIntervalNs) {
                            renderThisFrame = false
                        } else {
                            lastRenderedTimestampNs = currentTimestampNs
                        }
                    }

                    decoder.releaseOutputBuffer(outputBufferIndex, renderThisFrame)

                    if (renderThisFrame) {
                        try {
                            glProcessor.awaitNewFrame()
                            val adjustedTimestampUs =
                                ((decoderBufferInfo.presentationTimeUs - effectiveStartTimeUs) / safeSpeed).toLong()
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
            encoderDone.join()
        } finally {
            extractor.release()
            decoder?.stop(); decoder?.release()
            encoder?.stop(); encoder?.release()
            muxer?.stop(); muxer?.release()
            glProcessor.release()
            transcoderExecutor.shutdown()
        }
    }
}