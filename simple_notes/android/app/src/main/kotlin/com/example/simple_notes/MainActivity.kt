package com.example.simple_notes

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.StatFs
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterFragmentActivity() {
    private var openChannel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private val executor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // "Abrir com" (ACTION_VIEW)
        val open = MethodChannel(messenger, "arquivo/open_with")
        open.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialView" -> {
                    val current = intent
                    if (current != null && current.action == Intent.ACTION_VIEW && current.data != null) {
                        val uri = current.data!!
                        val type = current.type
                        current.action = null // consome: não reentrega
                        current.data = null
                        executor.execute {
                            val map = copyOne(uri, type, "open_with")
                            runOnUiThread { result.success(map) }
                        }
                    } else {
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        openChannel = open

        // Receber compartilhamento (ACTION_SEND / SEND_MULTIPLE)
        val share = MethodChannel(messenger, "arquivo/share_in")
        share.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialShare" -> {
                    val current = intent
                    if (current != null && isShare(current)) {
                        val parsed = parseShare(current)
                        current.action = null // consome
                        // Mesmo aviso do app aberto: a pílula nasce com
                        // total e a barra avança arquivo a arquivo
                        // também na abertura a frio (ex.: 116 fotos).
                        shareChannel?.invokeMethod(
                            "onShareStarted",
                            mapOf("total" to parsed.uris.size),
                        )
                        copyShareAsync(
                            parsed,
                            onProgress = { done, total ->
                                shareChannel?.invokeMethod(
                                    "onShareProgress",
                                    mapOf("done" to done, "total" to total),
                                )
                            },
                        ) { map -> result.success(map) }
                    } else {
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        shareChannel = share

        val storage = MethodChannel(messenger, "simple_notes/storage")
        storage.setMethodCallHandler { call, result ->
            if (call.method == "getAvailableBytes") {
                try {
                    val stat = StatFs(applicationContext.filesDir.absolutePath)
                    val available = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.JELLY_BEAN_MR2) {
                        stat.availableBytes
                    } else {
                        @Suppress("DEPRECATION")
                        stat.availableBlocksLong * stat.blockSizeLong
                    }
                    result.success(available)
                } catch (e: Exception) {
                    result.error("storage_error", e.message, null)
                }
            } else {
                result.notImplemented()
            }
        }
    }

    // App já aberto (launchMode singleTask).
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == Intent.ACTION_VIEW && intent.data != null) {
            val ch = openChannel ?: return
            val uri = intent.data!!
            val type = intent.type
            executor.execute {
                val map = copyOne(uri, type, "open_with")
                runOnUiThread { ch.invokeMethod("onView", map) }
            }
        } else if (isShare(intent)) {
            val ch = shareChannel ?: return
            val parsed = parseShare(intent)
            // Aviso de carregamento nasce já na cópia nativa.
            ch.invokeMethod(
                "onShareStarted",
                mapOf("total" to parsed.uris.size),
            )
            copyShareAsync(
                parsed,
                onProgress = { done, total ->
                    ch.invokeMethod(
                        "onShareProgress",
                        mapOf("done" to done, "total" to total),
                    )
                },
            ) { map -> ch.invokeMethod("onShare", map) }
        }
    }

    // ------------------------------------------------------------------
    // Compartilhamento
    // ------------------------------------------------------------------

    private data class ParsedShare(
        val text: String?,
        val uris: List<Uri>,
        val type: String?,
    )

    private fun isShare(i: Intent) =
        i.action == Intent.ACTION_SEND || i.action == Intent.ACTION_SEND_MULTIPLE

    /** Lê extras na thread principal (barato); a cópia vem depois. */
    private fun parseShare(i: Intent): ParsedShare {
        val uris = LinkedHashSet<Uri>()
        if (i.action == Intent.ACTION_SEND) {
            val u: Uri? = if (Build.VERSION.SDK_INT >= 33) {
                i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                i.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
            }
            if (u != null) uris.add(u)
        } else {
            val list: List<Uri>? = if (Build.VERSION.SDK_INT >= 33) {
                i.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                i.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
            }
            if (list != null) uris.addAll(list)
        }
        // Alguns apps só preenchem o clipData.
        i.clipData?.let { cd ->
            for (k in 0 until cd.itemCount) cd.getItemAt(k).uri?.let { uris.add(it) }
        }

        val text = i.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        return ParsedShare(text, uris.toList(), i.type)
    }

    private fun copyShareAsync(
        p: ParsedShare,
        onProgress: ((done: Int, total: Int) -> Unit)? = null,
        onDone: (Map<String, Any?>) -> Unit,
    ) {
        executor.execute {
            val files = ArrayList<Map<String, Any?>>()
            var failed = 0
            var done = 0
            for (u in p.uris) {
                val m = copyOne(u, null, "share_in")
                if (m.containsKey("error")) failed++ else files.add(m)
                done++
                if (onProgress != null) {
                    val d = done
                    runOnUiThread { onProgress(d, p.uris.size) }
                }
            }
            val map = mapOf(
                "text" to p.text,
                "files" to files,
                "failed" to failed,
            )
            runOnUiThread { onDone(map) }
        }
    }

    // ------------------------------------------------------------------
    // Cópia de um URI para cache/<folder>/<uuid>/<nome>
    // ------------------------------------------------------------------

    private fun copyOne(uri: Uri, type: String?, folder: String): Map<String, Any?> {
        var dest: File? = null
        return try {
            val mime = type ?: contentResolver.getType(uri)
            var name = displayName(uri) ?: "arquivo"
            if (!name.contains('.')) {
                val ext = mime?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
                if (ext != null) name = "$name.$ext"
            }
            name = name.replace(Regex("[\\\\/\\u0000-\\u001F]"), "_").take(120)

            // Tamanho declarado (quando o provedor informa): confere
            // espaço antes de copiar vários GB e os bytes no fim.
            val expectedSize = declaredSize(uri)
            if (expectedSize != null && expectedSize > 0) {
                val free = StatFs(cacheDir.absolutePath).availableBytes
                if (free < expectedSize) {
                    throw IllegalStateException(
                        "espaço insuficiente: o arquivo tem " +
                            "${expectedSize / (1024 * 1024)} MB e há " +
                            "${free / (1024 * 1024)} MB livres"
                    )
                }
            }

            val dir = File(cacheDir, "$folder/${UUID.randomUUID()}")
            dir.mkdirs()
            val target = File(dir, name)
            dest = target

            val input = contentResolver.openInputStream(uri)
                ?: throw IllegalStateException("não foi possível ler o arquivo")
            val copied = input.use { i ->
                target.outputStream().use { o -> i.copyTo(o, 256 * 1024) }
            }
            if (expectedSize != null && expectedSize > 0 && copied != expectedSize) {
                throw IllegalStateException(
                    "cópia incompleta: $copied de $expectedSize bytes"
                )
            }

            mapOf("path" to target.absolutePath, "name" to name, "mime" to mime)
        } catch (e: Exception) {
            // Parcial não fica para trás ocupando o cache.
            try {
                dest?.delete()
                dest?.parentFile?.delete()
            } catch (_: Exception) {
            }
            mapOf("error" to (e.message ?: "falha ao copiar"))
        }
    }

    private fun declaredSize(uri: Uri): Long? {
        if (uri.scheme != "content") return null
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)
                ?.use { c ->
                    if (c.moveToFirst()) {
                        val i = c.getColumnIndex(OpenableColumns.SIZE)
                        if (i >= 0 && !c.isNull(i)) c.getLong(i) else null
                    } else {
                        null
                    }
                }
        } catch (_: Exception) {
            null
        }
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