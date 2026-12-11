package de.loicezt.stickers

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File

/**
 * Parte Android de la telemetría (el envío a Loki lo hace Dart, en lib/src/telemetry):
 * entrega la configuración de la build y recoge lo que Dart no puede ver.
 */
object NativeTelemetry {
    private const val TAG = "NativeTelemetry"
    private const val CHANNEL = "de.loicezt.stickers/telemetry"
    private const val CRASH_FILE = "native_crash.json"
    private const val PREFS = "stickers_telemetry"
    private const val LAST_EXIT = "last_exit_ts"

    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var crashHandlerInstalled = false

    fun attach(context: Context, messenger: BinaryMessenger) {
        installCrashHandler(context.applicationContext)
        channel = MethodChannel(messenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "info" -> result.success(info(context.applicationContext))
                    "network" -> result.success(network(context))
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    /** Registra un error nativo en logcat y en Grafana. */
    fun e(tag: String, message: String, t: Throwable? = null) {
        Log.e(tag, message, t)
        report("error", tag, message, t)
    }

    fun w(tag: String, message: String, t: Throwable? = null) {
        Log.w(tag, message, t)
        report("warn", tag, message, t)
    }

    private fun report(level: String, tag: String, message: String, t: Throwable?) {
        val data = mapOf(
            "level" to level,
            "tag" to tag,
            "message" to if (t == null) message else "$message: $t",
            "stack" to t?.stackTraceToString()
        )
        main.post { channel?.invokeMethod("nativeError", data) }
    }

    /** El proceso muere a continuación: la traza se guarda en disco y se envía al volver a abrir. */
    private fun installCrashHandler(context: Context) {
        if (crashHandlerInstalled) return
        crashHandlerInstalled = true
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            runCatching {
                val json = JSONObject()
                    .put("ts", System.currentTimeMillis())
                    .put("message", "Excepción no controlada en ${thread.name}: $throwable")
                    .put("stack", throwable.stackTraceToString())
                File(context.filesDir, CRASH_FILE).writeText(json.toString())
            }
            previous?.uncaughtException(thread, throwable)
        }
    }

    private fun info(context: Context): Map<String, Any?> = mapOf(
        "url" to BuildConfig.LOKI_URL,
        "token" to BuildConfig.LOKI_PUSH_TOKEN,
        "version" to BuildConfig.VERSION_NAME,
        "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
        "android" to Build.VERSION.SDK_INT,
        "network" to network(context),
        "exits" to if (BuildConfig.LOKI_PUSH_TOKEN.isEmpty()) emptyList() else exits(context)
    )

    /** Cierres de ejecuciones anteriores: excepciones de Android y, desde API 30, ANR y cierres nativos. */
    private fun exits(context: Context): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        try {
            val file = File(context.filesDir, CRASH_FILE)
            if (file.exists()) {
                val json = JSONObject(file.readText())
                file.delete()
                out += mapOf(
                    "kind" to "crash",
                    "ts" to json.getLong("ts"),
                    "message" to json.getString("message"),
                    "stack" to json.getString("stack")
                )
            }
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return out
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val lastSeen = prefs.getLong(LAST_EXIT, 0L)
            var newest = lastSeen
            val am = context.getSystemService(ActivityManager::class.java)
            for (exit in am.getHistoricalProcessExitReasons(context.packageName, 0, 10)) {
                if (exit.timestamp <= lastSeen) continue
                newest = maxOf(newest, exit.timestamp)
                val kind = when (exit.reason) {
                    ApplicationExitInfo.REASON_ANR -> "anr"
                    ApplicationExitInfo.REASON_CRASH_NATIVE -> "crash"
                    else -> continue
                }
                out += mapOf(
                    "kind" to kind,
                    "ts" to exit.timestamp,
                    "message" to "${kind.uppercase()}: ${exit.description}"
                )
            }
            prefs.edit().putLong(LAST_EXIT, newest).apply()
        } catch (e: Exception) {
            Log.w(TAG, "No se pudieron leer los cierres anteriores", e)
        }
        return out
    }

    private fun network(context: Context): String = try {
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val caps = cm.getNetworkCapabilities(cm.activeNetwork)
        when {
            caps == null -> "none"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            else -> "other"
        }
    } catch (e: Exception) {
        "unknown"
    }
}
