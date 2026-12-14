package de.loicezt.stickers.audio

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

private typealias Send = suspend (Any) -> Unit

/** Gives Flutter access to everything needed to add sounds to stickers. The other side is in sound_service.dart. */
class SoundChannels(private val activity: Activity, messenger: BinaryMessenger, private val scope: CoroutineScope) {
    private var recorder: SoundRecorder? = null
    private var permissionResult: MethodChannel.Result? = null

    /** The result of the file being picked, and where to copy it. */
    private var pickResult: Pair<MethodChannel.Result, File>? = null

    init {
        MethodChannel(messenger, "de.loicezt.stickers/sound").setMethodCallHandler { call, result ->
            when (call.method) {
                "duration" -> scope.launch {
                    result.success(withContext(Dispatchers.IO) { AudioDecoder.durationUs(call.arguments as String) })
                }

                "encode" -> scope.launch {
                    try {
                        val file = withContext(Dispatchers.Default) {
                            SoundEncoder.encode(
                                call.argument("input")!!,
                                call.argument("outputBase")!!,
                                call.argument<Number>("startUs")!!.toLong(),
                                call.argument<Number>("endUs")!!.toLong(),
                                call.argument("speed")!!
                            )
                        }
                        result.success(file.path)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        result.error("ENCODE_FAILED", e.message ?: e.toString(), null)
                    }
                }

                "pickFile" -> pickFile(File(call.arguments as String), result)
                "requestMicrophone" -> requestMicrophone(result)
                "stopRecording" -> scope.launch { stopRecording(result) }
                "nanoTime" -> result.success(System.nanoTime() / 1000)
                else -> result.notImplemented()
            }
        }
        EventChannel(messenger, "de.loicezt.stickers/waveform").setStreamHandler(JobStreamHandler(::streamWaveform))
        EventChannel(messenger, "de.loicezt.stickers/record").setStreamHandler(JobStreamHandler(::record))
    }

    /**
     * Copies the audio or video file the user picks to [target], and returns whether there is one.
     *
     * Not with the file_picker package, which can't show both. It filters by extension, and Android thinks that M4A
     * files are audio/mpeg, so they can't be selected.
     */
    private fun pickFile(target: File, result: MethodChannel.Result) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("audio/*", "video/*", "application/ogg"))
        pickResult?.first?.success(false)
        pickResult = Pair(result, target)
        try {
            activity.startActivityForResult(intent, PICK_REQUEST)
        } catch (e: Exception) {
            pickResult = null
            result.error("PICK_FAILED", e.message ?: e.toString(), null)
        }
    }

    /** Must be called by the activity. */
    fun onActivityResult(requestCode: Int, data: Intent?) {
        if (requestCode != PICK_REQUEST) return
        val (result, target) = pickResult ?: return
        pickResult = null
        val uri = data?.data ?: return result.success(false)
        scope.launch {
            try {
                withContext(Dispatchers.IO) { copy(uri, target) }
                result.success(true)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                result.error("PICK_FAILED", e.message ?: e.toString(), null)
            }
        }
    }

    private fun copy(uri: Uri, target: File) {
        try {
            val input = activity.contentResolver.openInputStream(uri) ?: throw IOException("Can't open $uri")
            input.use { target.outputStream().use { output -> it.copyTo(output) } }
        } catch (e: Exception) {
            target.delete()
            throw e
        }
    }

    private fun requestMicrophone(result: MethodChannel.Result) {
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        permissionResult?.success(false)
        permissionResult = result
        activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION_REQUEST)
    }

    /** Must be called by the activity. */
    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != PERMISSION_REQUEST) return
        permissionResult?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        permissionResult = null
    }

    /** Sends the peak of every [LEVEL_DURATION_US], from 0 to 255, in chunks while the file is being decoded. */
    private suspend fun streamWaveform(path: String, send: Send) = withContext(Dispatchers.Default) {
        var levels = ByteArray(1024)
        var count = 0
        var sentCount = 0
        var peak = 0f
        var sentAt = System.nanoTime()

        fun endLevel() {
            if (count == levels.size) levels = levels.copyOf(2 * count)
            levels[count++] = min(255, (peak * 255).roundToInt()).toByte()
            peak = 0f
        }

        suspend fun sendLevels() {
            if (sentCount == count) return
            val chunk = levels.copyOfRange(sentCount, count)
            sentCount = count
            sentAt = System.nanoTime()
            withContext(Dispatchers.Main) { send(chunk) }
        }

        AudioDecoder.decode(path) { samples, sampleCount, sampleRate, timeUs ->
            for (i in 0 until sampleCount) {
                val index = (timeUs + i * 1_000_000L / sampleRate) / LEVEL_DURATION_US
                while (count < index) endLevel()
                peak = max(peak, abs(samples[i]))
            }
            if (System.nanoTime() - sentAt > 60_000_000) sendLevels()
        }
        endLevel()
        sendLevels()
    }

    /** Records to the WAV file at [path] until "stopRecording" is called, and sends the volume from 0 to 1. */
    private suspend fun record(path: String, send: Send) {
        val recorder = SoundRecorder(File(path))
        this.recorder = recorder
        try {
            recorder.record { level -> withContext(Dispatchers.Main) { send(level) } }
        } finally {
            if (this.recorder === recorder) this.recorder = null
        }
    }

    private suspend fun stopRecording(result: MethodChannel.Result) {
        try {
            val recorder = recorder ?: throw IOException("Nothing is being recorded")
            result.success(recorder.stop())
        } catch (e: Exception) {
            result.error("RECORD_FAILED", e.message ?: e.toString(), null)
        }
    }

    /** Runs [block], which gets the path given by Flutter, while Flutter listens to the stream. */
    private inner class JobStreamHandler(private val block: suspend (path: String, send: Send) -> Unit) :
        EventChannel.StreamHandler {
        private var job: Job? = null

        override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
            job?.cancel()
            job = scope.launch {
                try {
                    block(arguments as String) { if (isActive) events.success(it) }
                    events.endOfStream()
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    events.error("SOUND_FAILED", e.message ?: e.toString(), null)
                }
            }
        }

        override fun onCancel(arguments: Any?) {
            job?.cancel()
            job = null
        }
    }

    private companion object {
        const val PERMISSION_REQUEST = 7301
        const val PICK_REQUEST = 7302
        const val LEVEL_DURATION_US = 20_000L
    }
}
