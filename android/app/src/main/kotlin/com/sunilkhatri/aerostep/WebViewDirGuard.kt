package com.sunilkhatri.aerostep

import android.content.Context
import android.os.Build
import android.util.Log
import android.webkit.WebView
import java.io.File
import java.io.RandomAccessFile

/**
 * Opening the app right after an update can overlap with the old process,
 * which needs a few seconds to end and still holds the WebView data folder.
 * WebView (used by the ads) then crashes the app. If the folder is taken,
 * this run uses a second one instead.
 */
object WebViewDirGuard {
    private var prepared = false

    /**
     * Once per process and before the first WebView: closing the lock file
     * later would release WebView's own lock on it.
     */
    fun prepare(context: Context) {
        if (prepared || Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return
        prepared = true
        try {
            val lock = File(context.getDir("webview", Context.MODE_PRIVATE), "webview_data.lock")
            if (!lock.exists()) return
            val free = RandomAccessFile(lock, "rw").use { file ->
                val held = file.channel.tryLock()
                held?.release()
                held != null
            }
            if (!free) {
                Log.w("WebViewDirGuard", "data folder in use by the previous process")
                WebView.setDataDirectorySuffix("second")
            }
        } catch (e: Exception) {
            Log.w("WebViewDirGuard", "${e.message}")
        }
    }
}
