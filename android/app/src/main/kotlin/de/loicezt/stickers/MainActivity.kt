package de.loicezt.stickers

import android.content.Intent
import android.graphics.Rect
import android.net.Uri
import android.os.Bundle
import android.os.Build
import android.os.Process
import androidx.activity.enableEdgeToEdge
import androidx.annotation.NonNull
import androidx.annotation.RequiresApi
import de.loicezt.stickers.audio.SoundChannels
import de.loicezt.stickers.video.CropAndScale
import de.loicezt.stickers.video.LibWebP
import de.loicezt.stickers.video.OverlayAndEncode
import de.loicezt.stickers.video.VideoThumbnails
import de.loicezt.stickers.video.WebPConfig
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

// Not a FlutterActivity, which enableEdgeToEdge doesn't support.
class MainActivity : FlutterFragmentActivity() {
    private val METHOD_CHANNEL_NAME = "de.loicezt.stickers/methods"
    private val TRIM_CHANNEL_NAME = "de.loicezt.stickers/progress_trim"
    private val ECODE_CHANNEL_NAME = "de.loicezt.stickers/progress_encode"
    private val THUMBNAILS_CHANNEL_NAME = "de.loicezt.stickers/thumbnails"

    private lateinit var cropAndScale: CropAndScale
    private lateinit var overlayAndEncode: OverlayAndEncode
    private var sound: SoundChannels? = null
    private val scope = CoroutineScope(
        Dispatchers.Main + SupervisorJob()
    )

    // Of low priority, to not slow down the stickers being played meanwhile. Not THREAD_PRIORITY_BACKGROUND, which
    // only uses the slowest cores.
    private val previewDispatcher = Executors.newFixedThreadPool(3) { task ->
        Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND - 1)
            task.run()
        }, "previews")
    }.asCoroutineDispatcher()

    override fun onCreate(savedInstanceState: Bundle?) {
        handleViewIntent(intent)
        super.onCreate(savedInstanceState)
        // Flutter also does it, but in a way that isn't recognized by the Play Console, which shows a warning.
        enableEdgeToEdge()
    }

    override fun onNewIntent(intent: Intent) {
        handleViewIntent(intent)
        setIntent(intent)
        super.onNewIntent(intent)
    }

    private fun handleViewIntent(intent: Intent?) {
        if (intent == null || intent.action != Intent.ACTION_VIEW) return

        val uris = ArrayList<Uri>()
        intent.data?.let { uris.add(it) }
        intent.clipData?.let { clipData ->
            for (i in 0 until clipData.itemCount) {
                val itemUri = clipData.getItemAt(i).uri
                if (itemUri != null && !uris.contains(itemUri)) {
                    uris.add(itemUri)
                }
            }
        }

        if (uris.isEmpty()) return

        if (uris.size == 1) {
            intent.action = Intent.ACTION_SEND
            intent.putExtra(Intent.EXTRA_STREAM, uris[0])
        } else {
            intent.action = Intent.ACTION_SEND_MULTIPLE
            intent.putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
        }
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        cropAndScale = CropAndScale()
        overlayAndEncode = OverlayAndEncode()
        sound = SoundChannels(this, flutterEngine.dartExecutor.binaryMessenger, scope)
        KeyboardGifInput(this, flutterEngine.dartExecutor.binaryMessenger, scope)

        // 1. Setup the MethodChannel to receive commands from Flutter
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            METHOD_CHANNEL_NAME
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "excludeBackGesture" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        val area = call.arguments as List<*>?
                        window.decorView.systemGestureExclusionRects = listOfNotNull(
                            area?.map { (it as Number).toInt() }?.let { (left, top, right, bottom) ->
                                Rect(left, top, right, bottom)
                            }
                        )
                    }
                    result.success(null)
                }

                "startTrim" -> {
                    val args = call.arguments as Map<*, *>
                    val inputFile = File(args["inputFile"] as String)
                    val outputFile = File(args["outputFile"] as String)
                    val startTimeUs = (args["startTimeUs"] as String).toLong()
                    val endTimeUs = (args["endTimeUs"] as String).toLong()
                    val speed = (args["speed"] as? Number)?.toDouble() ?: 1.0
                    val cropLeft = (args["cropLeft"] as? Number)?.toFloat() ?: 0f
                    val cropTop = (args["cropTop"] as? Number)?.toFloat() ?: 0f
                    val cropRight = (args["cropRight"] as? Number)?.toFloat() ?: 1f
                    val cropBottom = (args["cropBottom"] as? Number)?.toFloat() ?: 1f
                    val rotation = (args["rotation"] as? Number)?.toInt() ?: 0
                    val stretch = (args["stretch"] as? Boolean) ?: false
                    cropAndScale.start(
                        inputFile,
                        outputFile,
                        startTimeUs,
                        endTimeUs,
                        speed,
                        cropLeft,
                        cropTop,
                        cropRight,
                        cropBottom,
                        rotation,
                        stretch
                    )
                    result.success(null)
                }

                "startOverlay" -> {
                    val args = call.arguments as? Map<*, *>;
                    if (args == null) {
                        result.error("INVALID_ARGUMENTS", "Arguments must be a map", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val videoFile = File(args["videoFile"]!! as String)
                        val overlayFile = File(args["overlayFile"]!! as String)
                        val outputFile = File(args["outputFile"]!! as String)
                        overlayAndEncode.start(
                            videoFile,
                            overlayFile,
                            outputFile,
                            args["maxBytes"]!! as Int
                        )
                        result.success(null)
                    } catch (e: NullPointerException) {
                        result.error(
                            "MISSING_ARGUMENT",
                            "Missing a required file path argument.",
                            null
                        )
                    }
                }

                "encodeWebp" -> {
                    val args = call.arguments as Map<*, *>
                    val rgba = args["rgba"] as ByteArray
                    val width = args["width"] as Int
                    val height = args["height"] as Int
                    val config = WebPConfig.fromMap(args["config"] as Map<*, *>)
                    scope.launch {
                        val bytes = withContext(Dispatchers.Default) {
                            LibWebP().nativeEncodeStill(rgba, width, height, config)
                        }
                        if (bytes == null) {
                            result.error("ENCODE_FAILED", "Could not encode WebP", null)
                        } else {
                            result.success(bytes)
                        }
                    }
                }

                "createPreview" -> {
                    val args = call.arguments as Map<*, *>
                    val source = File(args["source"] as String)
                    val target = File(args["target"] as String)
                    val size = args["size"] as Int
                    scope.launch {
                        val created = withContext(previewDispatcher) {
                            createPreview(source, target, size)
                        }
                        result.success(created)
                    }
                }

                "cancelOverlay" -> {
                    overlayAndEncode.cancel()
                    result.success(null)
                }

                "cancelTrim" -> {
                    cropAndScale.cancel()
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }

        // Streams {index, bytes} thumbnails for the video given in the listen arguments
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            THUMBNAILS_CHANNEL_NAME
        ).setStreamHandler(
            object : EventChannel.StreamHandler {
                private var job: Job? = null

                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    if (events == null) return
                    val args = arguments as Map<*, *>
                    val path = args["path"] as String
                    val count = (args["count"] as Number).toInt()
                    val shortSide = (args["shortSide"] as Number).toInt()
                    job?.cancel()
                    job = scope.launch {
                        try {
                            withContext(Dispatchers.IO) {
                                VideoThumbnails.extract(path, count, shortSide) { index, bytes ->
                                    withContext(Dispatchers.Main) {
                                        events.success(mapOf("index" to index, "bytes" to bytes))
                                    }
                                }
                            }
                            events.endOfStream()
                        } catch (e: CancellationException) {
                            throw e
                        } catch (e: Exception) {
                            events.error("THUMBNAIL_FAILED", e.message, null)
                        }
                    }
                }

                override fun onCancel(arguments: Any?) {
                    job?.cancel()
                    job = null
                }
            }
        )

        // 2. Setup the EventChannel to stream updates to Flutter
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            TRIM_CHANNEL_NAME
        ).setStreamHandler(
            object : EventChannel.StreamHandler {
                private var eventScope: CoroutineScope? = null

                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    if (events == null) return
                    // Combine both state and progress flows into a single stream
                    eventScope = CoroutineScope(Dispatchers.Main + SupervisorJob())
                    eventScope?.launch {
                        merge(cropAndScale.status, cropAndScale.progress).collect {
                            // Read the current values, as the emitted one may predate a call to start
                            val progress = cropAndScale.progress.value
                            events.success(
                                mapOf(
                                    "status" to cropAndScale.status.value.name,
                                    "progress" to progress.progress,
                                    "currentFrame" to progress.currentFrame,
                                    "totalFrames" to progress.totalFrames
                                )
                            )
                        }
                    }
                }

                override fun onCancel(arguments: Any?) {
                    eventScope?.cancel()
                    eventScope = null
                }
            }
        )
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            ECODE_CHANNEL_NAME
        ).setStreamHandler(
            object : EventChannel.StreamHandler {
                private var eventScope: CoroutineScope? = null

                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    if (events == null) return

                    eventScope = CoroutineScope(Dispatchers.Main + SupervisorJob())
                    eventScope?.launch {
                        merge(overlayAndEncode.status, overlayAndEncode.progress).collect {
                            // Read the current values, as the emitted one may predate a call to start
                            val progress = overlayAndEncode.progress.value
                            events.success(
                                mapOf(
                                    "status" to overlayAndEncode.status.value.name,
                                    "progress" to progress.progress,
                                    "currentFrame" to progress.currentFrame,
                                    "totalFrames" to progress.totalFrames
                                )
                            )
                        }
                    }
                }

                override fun onCancel(arguments: Any?) {
                    eventScope?.cancel()
                    eventScope = null
                }
            }
        )
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        sound?.onActivityResult(requestCode, data)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        sound?.onRequestPermissionsResult(requestCode, grantResults)
    }

    /** Returns whether [target] was created, which isn't the case if [source] isn't animated. */
    private fun createPreview(source: File, target: File, size: Int): Boolean {
        try {
            val bytes = LibWebP().nativeCreatePreview(source.readBytes(), size) ?: return false
            target.parentFile?.mkdirs()
            // Renamed once complete, so a partial file is never used.
            val temporary = File("${target.path}.tmp")
            temporary.writeBytes(bytes)
            return temporary.renameTo(target)
        } catch (e: IOException) {
            return false
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        previewDispatcher.close()
        // The engine is only configured once the activity starts.
        if (::cropAndScale.isInitialized) cropAndScale.release()
        scope.cancel()
    }
}

