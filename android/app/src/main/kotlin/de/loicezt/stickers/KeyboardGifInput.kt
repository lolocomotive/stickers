package de.loicezt.stickers

import android.app.Activity
import android.content.Context
import android.net.Uri
import android.text.InputType
import android.util.Log
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import androidx.core.view.inputmethod.EditorInfoCompat
import androidx.core.view.inputmethod.InputConnectionCompat
import androidx.core.view.inputmethod.InputContentInfoCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

private const val GIF = "image/gif"

/**
 * Receives GIFs from the keyboard, and saves them to files.
 *
 * Text fields of Flutter also can, but they send each byte as a number in JSON, which runs out of memory with large
 * GIFs.
 */
class KeyboardGifInput(private val activity: Activity, messenger: BinaryMessenger, private val scope: CoroutineScope) {
    private val channel = MethodChannel(messenger, "de.loicezt.stickers/keyboard_gif")
    private var view: GifView? = null
    private var job: Job? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    show()
                    result.success(null)
                }

                "hide" -> {
                    hide()
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun show() {
        val view = view ?: GifView(activity).also {
            view = it
            activity.addContentView(it, ViewGroup.LayoutParams(1, 1))
        }
        view.requestFocus()
        // Once the keyboard knows about the focus.
        view.post { inputMethodManager.showSoftInput(view, 0) }
    }

    private fun hide() {
        job?.cancel()
        job = null
        val view = view ?: return
        this.view = null
        inputMethodManager.hideSoftInputFromWindow(view.windowToken, 0)
        (view.parent as? ViewGroup)?.removeView(view)
        activity.findViewById<View>(FlutterActivity.FLUTTER_VIEW_ID)?.requestFocus()
    }

    private val inputMethodManager
        get() = activity.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager

    private fun receive(content: InputContentInfoCompat, flags: Int): Boolean {
        if (!content.description.hasMimeType(GIF)) return false
        // Only one at a time.
        if (job?.isActive == true) return false
        val needsPermission = flags and InputConnectionCompat.INPUT_CONTENT_GRANT_READ_URI_PERMISSION != 0
        if (needsPermission) {
            try {
                content.requestPermission()
            } catch (e: Exception) {
                Log.w("KeyboardGifInput", "No permission to read the GIF", e)
                return false
            }
        }
        job = scope.launch {
            val file = File(activity.cacheDir, "keyboard_${System.nanoTime()}.gif")
            var isSaved = false
            try {
                isSaved = withContext(Dispatchers.IO) { save(content.contentUri, file) }
                channel.invokeMethod("received", if (isSaved) file.path else null)
            } finally {
                // Also when cancelled.
                if (!isSaved) file.delete()
                if (needsPermission) content.releasePermission()
            }
        }
        return true
    }

    private fun save(uri: Uri, file: File): Boolean {
        try {
            val input = activity.contentResolver.openInputStream(uri) ?: return false
            return input.use { file.outputStream().use { output -> input.copyTo(output) } } > 0
        } catch (e: Exception) {
            // The provider of the keyboard may throw anything.
            Log.w("KeyboardGifInput", "Couldn't save the GIF", e)
            return false
        }
    }

    /** Invisible, as Flutter draws the field. */
    private inner class GifView(context: Context) : View(context) {
        init {
            isFocusable = true
            isFocusableInTouchMode = true
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }

        override fun onCheckIsTextEditor() = true

        override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection {
            // Keyboards don't offer GIFs if there's no text.
            outAttrs.inputType = InputType.TYPE_CLASS_TEXT
            outAttrs.imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_FULLSCREEN
            EditorInfoCompat.setContentMimeTypes(outAttrs, arrayOf(GIF))
            @Suppress("DEPRECATION")
            return InputConnectionCompat.createWrapper(IgnoreText(this), outAttrs) { content, flags, _ ->
                receive(content, flags)
            }
        }
    }

    private inner class IgnoreText(view: View) : BaseInputConnection(view, false) {
        override fun commitText(text: CharSequence?, newCursorPosition: Int) = true

        override fun setComposingText(text: CharSequence?, newCursorPosition: Int) = true

        override fun deleteSurroundingText(beforeLength: Int, afterLength: Int) = true

        override fun sendKeyEvent(event: KeyEvent?) = true

        override fun performEditorAction(actionCode: Int): Boolean {
            view?.let { inputMethodManager.hideSoftInputFromWindow(it.windowToken, 0) }
            return true
        }
    }
}
