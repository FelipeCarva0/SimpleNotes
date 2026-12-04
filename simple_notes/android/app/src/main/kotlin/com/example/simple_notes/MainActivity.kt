package com.example.simple_notes

import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "arquivo/open_with"
    private var channel: MethodChannel? = null
    private val executor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialView" -> {
                    val current = intent
                    if (current != null && current.action == Intent.ACTION_VIEW && current.data != null) {
                        val uri = current.data!!
                        val type = current.type
                        // Consome o intent: não reentrega se a activity for recriada.
                        current.action = null
                        current.data = null
                        copyAsync(uri, type) { map -> result.success(map) }
                    } else {
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        channel = ch
    }

    // App já aberto: chega um novo ACTION_VIEW (launchMode singleTask).
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val uri = intent.data
        if (intent.action == Intent.ACTION_VIEW && uri != null) {
            val ch = channel ?: return
            copyAsync(uri, intent.type) { map -> ch.invokeMethod("onView", map) }
        }
    }

    private fun copyAsync(uri: Uri, type: String?, onDone: (Map<String, Any?>) -> Unit) {
        executor.execute {
            val map: Map<String, Any?> = try {
                copyToCache(uri, type)
            } catch (e: Exception) {
                mapOf("error" to (e.message ?: "falha ao copiar"))
            }
            runOnUiThread { onDone(map) }
        }
    }

    private fun copyToCache(uri: Uri, type: String?): Map<String, Any?> {
        val mime = type ?: contentResolver.getType(uri)
        var name = displayName(uri) ?: "arquivo"
        if (!name.contains('.')) {
            val ext = mime?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
            if (ext != null) name = "$name.$ext"
        }
        name = name.replace(Regex("[\\\\/\\u0000-\\u001F]"), "_").take(120)

        val dir = File(cacheDir, "open_with/${UUID.randomUUID()}")
        dir.mkdirs()
        val dest = File(dir, name)

        val input = contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("não foi possível ler o arquivo")
        input.use { i -> dest.outputStream().use { o -> i.copyTo(o) } }

        return mapOf("path" to dest.absolutePath, "name" to name, "mime" to mime)
    }

    private fun displayName(uri: Uri): String? {
        if (uri.scheme == "content") {
            try {
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { c ->
                        if (c.moveToFirst()) {
                            val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                            if (i >= 0) return c.getString(i)
                        }
                    }
            } catch (_: Exception) {
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }
}