package com.example.simple_notes

import android.Manifest
import android.app.AlarmManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.net.Uri
import android.os.Build
import android.os.Process
import android.os.StatFs
import android.os.storage.StorageManager
import android.app.Activity
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.ThreadFactory
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterFragmentActivity() {
    private var openChannel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private var videoTrimChannel: MethodChannel? = null
    private var saveChannel: MethodChannel? = null
    private var pendingSavePick: MethodChannel.Result? = null
    private var pendingOpenPick: MethodChannel.Result? = null
    // Documentos escolhidos para restaurar, abertos por descritor:
    // o Dart lê o ZIP em fluxo pelo /proc/self/fd/<fd> (seek no
    // arquivo original), sem copiar o ZIP inteiro para o cache do
    // aplicativo — era essa cópia do file_picker que batia na cota
    // com ENOSPC ao escolher um backup gigante.
    private val pickedDocuments =
        ConcurrentHashMap<String, android.os.ParcelFileDescriptor>()
    private val saveWriteCancelled = AtomicBoolean(false)

    // Escrita direta do backup no documento escolhido (SAF),
    // quando o ZIP temporário bate no limite de espaço/cota do
    // aplicativo: fluxo aberto entre openDirect e
    // closeDirect/abortDirect, blocos gravados em sequência no
    // saveExecutor (thread única = ordem garantida).
    private var directOutput: java.io.OutputStream? = null
    private var directUri: Uri? = null
    private var directBytes = 0L

    // Pedido de permissão de runtime aguardando o diálogo do
    // sistema: respondido em onRequestPermissionsResult com o mapa
    // de estados já atualizado.
    private var pendingPermissionResult: MethodChannel.Result? = null

    // Seletor de destino do backup (SAF) pela Activity Result API:
    // startActivityForResult/onActivityResult são depreciados no
    // ComponentActivity e geravam warning no build. Registro como
    // inicializador de propriedade = antes de STARTED, como a API
    // exige. O comportamento é o mesmo do fluxo antigo.
    private val savePickLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { result ->
        val pending = pendingSavePick ?: return@registerForActivityResult
        pendingSavePick = null
        val data = result.data
        val uri = if (result.resultCode == Activity.RESULT_OK) {
            data?.data
        } else {
            null
        }
        if (uri == null) {
            // Cancelou o seletor: nada foi gerado ainda.
            pending.success(null)
            return@registerForActivityResult
        }
        // Permissão persistente quando o provedor oferece: a
        // gravação acontece depois de gerar o ZIP, que pode demorar.
        try {
            val flags = (data?.flags ?: 0) and
                (Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            if (flags != 0) {
                contentResolver.takePersistableUriPermission(uri, flags)
            }
        } catch (_: Exception) {
            // Sem permissão persistente a concessão da sessão basta.
        }
        pending.success(uri.toString())
    }

    // Seletor de ZIP para restaurar (SAF, ACTION_OPEN_DOCUMENT):
    // devolve nome, tamanho e o caminho do descritor aberto; o
    // descritor fica aberto até closePickedZip.
    private val openPickLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { result ->
        val pending = pendingOpenPick ?: return@registerForActivityResult
        pendingOpenPick = null
        val data = result.data
        val uri = if (result.resultCode == Activity.RESULT_OK) {
            data?.data
        } else {
            null
        }
        if (uri == null) {
            pending.success(null)
            return@registerForActivityResult
        }
        saveExecutor.execute {
            try {
                var name: String? = null
                var size = -1L
                contentResolver.query(
                    uri,
                    arrayOf(
                        OpenableColumns.DISPLAY_NAME,
                        OpenableColumns.SIZE,
                    ),
                    null,
                    null,
                    null,
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val nameIndex = cursor.getColumnIndex(
                            OpenableColumns.DISPLAY_NAME,
                        )
                        if (nameIndex >= 0 && !cursor.isNull(nameIndex)) {
                            name = cursor.getString(nameIndex)
                        }
                        val sizeIndex = cursor.getColumnIndex(
                            OpenableColumns.SIZE,
                        )
                        if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) {
                            size = cursor.getLong(sizeIndex)
                        }
                    }
                }
                val descriptor = contentResolver
                    .openFileDescriptor(uri, "r")
                    ?: throw IOException("documento não aceita leitura")
                val token = UUID.randomUUID().toString()
                pickedDocuments[token] = descriptor
                val fd = descriptor.fd
                runOnUiThread {
                    pending.success(
                        mapOf(
                            "token" to token,
                            "uri" to uri.toString(),
                            "name" to (name ?: "backup.zip"),
                            "size" to size,
                            "fdPath" to "/proc/self/fd/$fd",
                        ),
                    )
                }
            } catch (e: Exception) {
                runOnUiThread {
                    pending.error(
                        if (isSpaceError(e)) "no_space" else "io",
                        e.message ?: "falha ao abrir o documento",
                        null,
                    )
                }
            }
        }
    }

    // Pedido de alocação ao Android antes da escrita direta (e da
    // nova tentativa do temporário ao compartilhar): a cota por
    // aplicativo também morde a escrita via SAF no volume
    // interno, então gravar sem pedir morria com ENOSPC mesmo com
    // dezenas de GB livres no aparelho. Quando o alocável não
    // basta, a tela do sistema de liberar espaço
    // (ACTION_MANAGE_STORAGE) é aberta uma vez e o valor é relido
    // ao voltar — concedido ou recusado, sem loop.
    private var pendingAllocationResult: MethodChannel.Result? = null
    private var pendingAllocationBytes = 0L
    private val manageStorageLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) {
        val pending = pendingAllocationResult
            ?: return@registerForActivityResult
        pendingAllocationResult = null
        val bytes = pendingAllocationBytes
        storageExecutor.execute {
            val (granted, allocatable) = allocationState(bytes)
            runOnUiThread {
                pending.success(
                    mapOf(
                        "granted" to granted,
                        "allocatableBytes" to allocatable,
                    ),
                )
            }
        }
    }

    // Gravação do backup no destino escolhido (SAF) em executor
    // próprio de prioridade BACKGROUND, pelo mesmo motivo da cópia
    // de compartilhamento: streaming de vários GB sem saturar a
    // interface nem gerar aviso de "não está respondendo".
    private val saveExecutor = backgroundExecutor("backup-save")
    // Cópia de compartilhamento/"Abrir com" em thread de prioridade
    // BACKGROUND: copiar 2 GB na prioridade normal satura CPU e flash
    // competindo com a thread principal e a de renderização; no
    // aparelho do Felipe isso virava avisos repetidos de "aplicação
    // não está respondendo" (input dispatch timeout) mesmo com o app
    // usável entre um aviso e outro. Em background o Android coloca a
    // thread no grupo de menor prioridade de CPU/IO e a interface
    // continua respondendo ao toque durante a cópia inteira.
    // Serial de propósito: duas cópias gigantes em paralelo só
    // saturariam o armazenamento ainda mais.
    private val executor = backgroundExecutor("share-copy")

    // Recorte de vídeo roda em executor próprio: um recorte longo não
    // pode travar a cópia de compartilhamento recebido (e vice-versa).
    private val trimExecutor = backgroundExecutor("video-trim")

    // StatFs fora da thread principal e fora da fila da cópia: com o
    // armazenamento saturado pela cópia de vários GB, até a consulta
    // de espaço livre pode demorar — na main thread isso conta para
    // ANR; na fila da cópia, travaria atrás dos 2 GB.
    private val storageExecutor = backgroundExecutor("storage")
    private val trimJobs = ConcurrentHashMap<Int, AtomicBoolean>()

    private fun backgroundExecutor(name: String): ExecutorService =
        Executors.newSingleThreadExecutor(ThreadFactory { runnable ->
            Thread({
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                runnable.run()
            }, name)
        })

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
                        openChannel?.invokeMethod("onViewStarted", null)
                        executor.execute {
                            val map = copyOne(uri, type, "open_with") { done, total ->
                                runOnUiThread {
                                    openChannel?.invokeMethod(
                                        "onViewProgress",
                                        mapOf(
                                            "bytesDone" to done,
                                            "bytesTotal" to total,
                                        ),
                                    )
                                }
                            }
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
                            onBytes = { done, total ->
                                shareChannel?.invokeMethod(
                                    "onShareBytes",
                                    mapOf(
                                        "bytesDone" to done,
                                        "bytesTotal" to total,
                                    ),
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
                storageExecutor.execute {
                    try {
                        val stat = StatFs(applicationContext.filesDir.absolutePath)
                        val available = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.JELLY_BEAN_MR2) {
                            stat.availableBytes
                        } else {
                            @Suppress("DEPRECATION")
                            stat.availableBlocksLong * stat.blockSizeLong
                        }
                        runOnUiThread { result.success(available) }
                    } catch (e: Exception) {
                        runOnUiThread {
                            result.error("storage_error", e.message, null)
                        }
                    }
                }
            } else {
                result.notImplemented()
            }
        }

        // Recorte de vídeo (início/fim) sem re-encodar.
        val trim = MethodChannel(messenger, "simple_notes/video_trim")
        trim.setMethodCallHandler { call, result ->
            when (call.method) {
                "probe" -> {
                    val input = call.argument<String>("input")
                    val startMs = (call.argument<Number>("startMs"))?.toLong()
                    val endMs = (call.argument<Number>("endMs"))?.toLong()
                    if (input == null || startMs == null || endMs == null ||
                        endMs <= startMs
                    ) {
                        result.error("invalid", "trecho inválido", null)
                    } else {
                        trimExecutor.execute {
                            try {
                                val actualStartUs = probeActualStartUs(
                                    File(input),
                                    startMs * 1000,
                                )
                                runOnUiThread {
                                    result.success(
                                        mapOf(
                                            "actualStartMs" to
                                                actualStartUs / 1000,
                                            "expectedDurationMs" to
                                                (endMs * 1000 -
                                                    actualStartUs) / 1000,
                                        )
                                    )
                                }
                            } catch (e: TrimException) {
                                runOnUiThread {
                                    result.error(e.code, e.message, null)
                                }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error(
                                        "io",
                                        e.message ?: "falha na sondagem",
                                        null,
                                    )
                                }
                            }
                        }
                    }
                }
                "trim" -> {
                    val jobId = (call.argument<Number>("jobId"))?.toInt()
                    val input = call.argument<String>("input")
                    val output = call.argument<String>("output")
                    val startMs = (call.argument<Number>("startMs"))?.toLong()
                    val endMs = (call.argument<Number>("endMs"))?.toLong()
                    if (jobId == null || input == null || output == null ||
                        startMs == null || endMs == null || endMs <= startMs
                    ) {
                        result.error("invalid", "trecho inválido", null)
                    } else {
                        val cancelled = AtomicBoolean(false)
                        trimJobs[jobId] = cancelled
                        trimExecutor.execute {
                            try {
                                val trimmed = trimVideo(
                                    input = File(input),
                                    output = File(output),
                                    startMs = startMs,
                                    endMs = endMs,
                                    cancelled = cancelled,
                                    onProgress = { progress ->
                                        runOnUiThread {
                                            videoTrimChannel?.invokeMethod(
                                                "onProgress",
                                                mapOf(
                                                    "jobId" to jobId,
                                                    "progress" to progress,
                                                ),
                                            )
                                        }
                                    },
                                )
                                runOnUiThread {
                                    result.success(
                                        mapOf(
                                            "actualStartMs" to
                                                trimmed.first,
                                            "expectedDurationMs" to
                                                trimmed.second,
                                        )
                                    )
                                }
                            } catch (e: TrimException) {
                                runOnUiThread {
                                    result.error(e.code, e.message, null)
                                }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error(
                                        "io",
                                        e.message ?: "falha no recorte",
                                        null,
                                    )
                                }
                            } finally {
                                trimJobs.remove(jobId)
                            }
                        }
                    }
                }
                "cancel" -> {
                    val jobId = (call.argument<Number>("jobId"))?.toInt()
                    if (jobId != null) trimJobs[jobId]?.set(true)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        videoTrimChannel = trim

        // Salvar backup no dispositivo: seletor padrão do Android
        // (ACTION_CREATE_DOCUMENT, pasta + nome) e gravação em
        // streaming do ZIP temporário para o Uri escolhido. O
        // saveFile do file_picker exigiria os bytes em memória.
        val save = MethodChannel(messenger, "simple_notes/save_document")
        save.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestAllocation" -> {
                    val bytes = call.argument<Number>("bytes")?.toLong()
                        ?: 0L
                    val uriText = call.argument<String>("uri")
                    requestAllocation(bytes, uriText, result)
                }
                "pick" -> {
                    if (pendingSavePick != null) {
                        result.error("busy", "seletor já aberto", null)
                    } else {
                        pendingSavePick = result
                        val intent = Intent(
                            Intent.ACTION_CREATE_DOCUMENT
                        ).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = call.argument<String>("mimeType")
                                ?: "application/zip"
                            putExtra(
                                Intent.EXTRA_TITLE,
                                call.argument<String>("fileName")
                                    ?: "nota.zip",
                            )
                        }
                        try {
                            savePickLauncher.launch(intent)
                        } catch (e: Exception) {
                            pendingSavePick = null
                            result.error(
                                "no_picker",
                                e.message ?: "sem gerenciador de arquivos",
                                null,
                            )
                        }
                    }
                }
                "write" -> {
                    val path = call.argument<String>("path")
                    val uriText = call.argument<String>("uri")
                    if (path == null || uriText == null) {
                        result.error("invalid", "destino inválido", null)
                    } else {
                        saveWriteCancelled.set(false)
                        saveExecutor.execute {
                            try {
                                writeToDocument(
                                    File(path),
                                    Uri.parse(uriText),
                                ) { done, total ->
                                    runOnUiThread {
                                        saveChannel?.invokeMethod(
                                            "onWriteProgress",
                                            mapOf(
                                                "bytesDone" to done,
                                                "bytesTotal" to total,
                                            ),
                                        )
                                    }
                                }
                                runOnUiThread { result.success(null) }
                            } catch (e: SaveCancelledException) {
                                runOnUiThread {
                                    result.error(
                                        "cancelled",
                                        "gravação cancelada",
                                        null,
                                    )
                                }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    if (isSpaceError(e)) {
                                        result.error(
                                            "no_space",
                                            "sem espaço no destino",
                                            null,
                                        )
                                    } else {
                                        result.error(
                                            "io",
                                            e.message
                                                ?: "falha ao salvar o backup",
                                            null,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
                "openDirect" -> {
                    val uriText = call.argument<String>("uri")
                    if (uriText == null) {
                        result.error("invalid", "destino inválido", null)
                    } else if (directOutput != null) {
                        result.error(
                            "busy",
                            "escrita direta já aberta",
                            null,
                        )
                    } else {
                        saveWriteCancelled.set(false)
                        saveExecutor.execute {
                            try {
                                val uri = Uri.parse(uriText)
                                val output = contentResolver
                                    .openOutputStream(uri, "wt")
                                    ?: throw IOException(
                                        "destino não aceita gravação"
                                    )
                                directOutput = output
                                directUri = uri
                                directBytes = 0L
                                runOnUiThread { result.success(null) }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    if (isSpaceError(e)) {
                                        result.error(
                                            "no_space",
                                            "sem espaço no destino",
                                            null,
                                        )
                                    } else {
                                        result.error(
                                            "io",
                                            e.message
                                                ?: "falha ao abrir o destino",
                                            null,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
                "writeChunk" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null) {
                        result.error("invalid", "bloco inválido", null)
                    } else {
                        saveExecutor.execute {
                            try {
                                if (saveWriteCancelled.get()) {
                                    throw SaveCancelledException()
                                }
                                val output = directOutput
                                    ?: throw IOException(
                                        "destino direto não aberto"
                                    )
                                output.write(bytes)
                                directBytes += bytes.size
                                runOnUiThread { result.success(null) }
                            } catch (e: SaveCancelledException) {
                                runOnUiThread {
                                    result.error(
                                        "cancelled",
                                        "gravação cancelada",
                                        null,
                                    )
                                }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    if (isSpaceError(e)) {
                                        result.error(
                                            "no_space",
                                            "sem espaço no destino",
                                            null,
                                        )
                                    } else {
                                        result.error(
                                            "io",
                                            e.message
                                                ?: "falha ao gravar no destino",
                                            null,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
                "closeDirect" -> {
                    saveExecutor.execute {
                        val output = directOutput
                        val uri = directUri
                        directOutput = null
                        directUri = null
                        try {
                            if (output == null) {
                                throw IOException(
                                    "destino direto não aberto"
                                )
                            }
                            output.flush()
                            output.close()
                            runOnUiThread { result.success(null) }
                        } catch (e: Exception) {
                            // Fechamento falhou (destino cheio,
                            // provedor recusou): parcial apagado,
                            // nada de ZIP truncado fingindo backup.
                            try {
                                output?.close()
                            } catch (_: Exception) {
                            }
                            if (uri != null) {
                                try {
                                    DocumentsContract.deleteDocument(
                                        contentResolver,
                                        uri,
                                    )
                                } catch (_: Exception) {
                                    // Provedor pode recusar apagar.
                                }
                            }
                            runOnUiThread {
                                if (isSpaceError(e)) {
                                    result.error(
                                        "no_space",
                                        "sem espaço no destino",
                                        null,
                                    )
                                } else {
                                    result.error(
                                        "io",
                                        e.message
                                            ?: "falha ao finalizar o backup",
                                        null,
                                    )
                                }
                            }
                        }
                    }
                }
                "abortDirect" -> {
                    saveExecutor.execute {
                        val output = directOutput
                        val uri = directUri
                        directOutput = null
                        directUri = null
                        try {
                            output?.close()
                        } catch (_: Exception) {
                        }
                        if (uri != null) {
                            try {
                                DocumentsContract.deleteDocument(
                                    contentResolver,
                                    uri,
                                )
                            } catch (_: Exception) {
                                // Best-effort: provedor pode recusar.
                            }
                        }
                        runOnUiThread { result.success(null) }
                    }
                }
                "cancelWrite" -> {
                    saveWriteCancelled.set(true)
                    result.success(null)
                }
                "deleteIfEmpty" -> {
                    // O seletor cria o documento vazio na escolha;
                    // se a geração falhar antes da gravação, esse
                    // arquivo vazio não pode ficar no destino
                    // fingindo backup. Só apaga se estiver vazio:
                    // arquivo preexistente escolhido para
                    // sobrescrever fica intacto.
                    val uriText = call.argument<String>("uri")
                    if (uriText == null) {
                        result.success(null)
                    } else {
                        saveExecutor.execute {
                            try {
                                deleteDocumentIfEmpty(Uri.parse(uriText))
                            } catch (_: Exception) {
                                // Best-effort: o erro original vale.
                            }
                            runOnUiThread { result.success(null) }
                        }
                    }
                }
                "pickZip" -> {
                    if (pendingOpenPick != null) {
                        result.error("busy", "seletor já aberto", null)
                    } else {
                        pendingOpenPick = result
                        val intent = Intent(
                            Intent.ACTION_OPEN_DOCUMENT,
                        ).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "application/zip"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf(
                                    "application/zip",
                                    "application/x-zip-compressed",
                                    "application/octet-stream",
                                ),
                            )
                        }
                        try {
                            openPickLauncher.launch(intent)
                        } catch (e: Exception) {
                            pendingOpenPick = null
                            result.error(
                                "no_picker",
                                e.message
                                    ?: "sem gerenciador de arquivos",
                                null,
                            )
                        }
                    }
                }
                "closePickedZip" -> {
                    val token = call.argument<String>("token")
                    val descriptor = token?.let {
                        pickedDocuments.remove(it)
                    }
                    try {
                        descriptor?.close()
                    } catch (_: Exception) {
                    }
                    result.success(null)
                }
                "copyPickedZip" -> {
                    // Reserva quando ler pelo descritor não funciona
                    // no aparelho: cópia em fluxo, com progresso,
                    // para o caminho que o Dart escolheu depois do
                    // preflight de espaço — nunca a cópia opaca do
                    // file_picker para o cache.
                    val token = call.argument<String>("token")
                    val path = call.argument<String>("path")
                    val descriptor = token?.let { pickedDocuments[it] }
                    if (descriptor == null || path == null) {
                        result.error(
                            "invalid",
                            "documento escolhido não está aberto",
                            null,
                        )
                    } else {
                        saveExecutor.execute {
                            val target = File(path)
                            try {
                                val input = java.io.FileInputStream(
                                    descriptor.fileDescriptor,
                                )
                                // Volta ao início: o descritor pode
                                // ter sido lido na tentativa direta.
                                try {
                                    input.channel.position(0)
                                } catch (_: Exception) {
                                }
                                val total = try {
                                    target.parentFile?.mkdirs()
                                    descriptor.statSize
                                } catch (_: Exception) {
                                    -1L
                                }
                                var done = 0L
                                input.use { stream ->
                                    target.outputStream().use { output ->
                                        val buffer = ByteArray(256 * 1024)
                                        while (true) {
                                            val read = stream.read(buffer)
                                            if (read < 0) break
                                            output.write(buffer, 0, read)
                                            done += read
                                            val doneNow = done
                                            runOnUiThread {
                                                saveChannel?.invokeMethod(
                                                    "onCopyProgress",
                                                    mapOf(
                                                        "bytesDone" to doneNow,
                                                        "bytesTotal" to total,
                                                    ),
                                                )
                                            }
                                        }
                                    }
                                }
                                runOnUiThread { result.success(done) }
                            } catch (e: Exception) {
                                try {
                                    target.delete()
                                } catch (_: Exception) {
                                }
                                runOnUiThread {
                                    result.error(
                                        if (isSpaceError(e)) {
                                            "no_space"
                                        } else {
                                            "io"
                                        },
                                        e.message
                                            ?: "falha ao copiar o ZIP",
                                        null,
                                    )
                                }
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        saveChannel = save

        // Gerenciar permissões (Configurações): estado de todas as
        // permissões declaradas no AndroidManifest, pedido pelo
        // diálogo do sistema e abertura das configurações do
        // sistema. Sem dependência nova. Contrato completo em
        // permissions_service.dart.
        val permissions = MethodChannel(messenger, "simple_notes/permissions")
        permissions.setMethodCallHandler { call, result ->
            when (call.method) {
                // Só lê: abrir a tela não pede permissão nenhuma.
                "status" -> result.success(permissionsStatus())
                "request" -> {
                    val permission =
                        runtimePermissionFor(call.argument<String>("key"))
                    // Normal, especial, que não se aplica neste
                    // aparelho ou já ativa: nada a pedir, devolve o
                    // estado atual.
                    if (permission == null ||
                        ContextCompat.checkSelfPermission(
                            this,
                            permission,
                        ) == PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(permissionsStatus())
                    } else if (pendingPermissionResult != null) {
                        result.error(
                            "busy",
                            "pedido de permissão já aberto",
                            null,
                        )
                    } else {
                        pendingPermissionResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(permission),
                            PERMISSIONS_REQUEST_CODE,
                        )
                    }
                }
                "openAppSettings" -> result.success(openAppSettings())
                "openExactAlarmSettings" ->
                    result.success(openExactAlarmSettings())
                else -> result.notImplemented()
            }
        }
    }

    // ------------------------------------------------------------------
    // Permissões (canal simple_notes/permissions)
    //
    // Estados textuais devolvidos ao Dart, por chave:
    // "granted" (ativa), "denied" (negada) e "notApplicable" (não se
    // aplica neste aparelho). Só entram as permissões declaradas no
    // AndroidManifest — nada inventado:
    // - camera/microphone: runtime (CAMERA/RECORD_AUDIO);
    // - notifications: runtime só da API 33; abaixo, ativa (não
    //   existia a permissão);
    // - exactAlarm: especial da API 31 (canScheduleExactAlarms);
    //   abaixo, ativa;
    // - storage: runtime só até a API 32 (maxSdkVersion do
    //   manifesto); acima, notApplicable;
    // - boot/vibrate: normais, concedidas na instalação
    //   (checkSelfPermission confirma);
    // - biometric: normal da API 28; abaixo, notApplicable (a
    //   permissão nem existia e o check devolveria "negada").
    // ------------------------------------------------------------------

    @Suppress("DEPRECATION") // READ_EXTERNAL_STORAGE (até a API 32)
    private fun permissionsStatus(): Map<String, String> {
        fun runtime(permission: String): String =
            if (ContextCompat.checkSelfPermission(this, permission) ==
                PackageManager.PERMISSION_GRANTED
            ) {
                "granted"
            } else {
                "denied"
            }

        val notifications = if (Build.VERSION.SDK_INT >= 33) {
            runtime(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            "granted"
        }
        val exactAlarm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val alarmManager =
                getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            if (alarmManager?.canScheduleExactAlarms() == true) {
                "granted"
            } else {
                "denied"
            }
        } else {
            "granted"
        }
        val storage = if (Build.VERSION.SDK_INT <= 32) {
            runtime(Manifest.permission.READ_EXTERNAL_STORAGE)
        } else {
            "notApplicable"
        }
        val biometric = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            runtime(Manifest.permission.USE_BIOMETRIC)
        } else {
            "notApplicable"
        }
        return mapOf(
            "camera" to runtime(Manifest.permission.CAMERA),
            "microphone" to runtime(Manifest.permission.RECORD_AUDIO),
            "notifications" to notifications,
            "exactAlarm" to exactAlarm,
            "biometric" to biometric,
            "storage" to storage,
            "boot" to runtime(Manifest.permission.RECEIVE_BOOT_COMPLETED),
            "vibrate" to runtime(Manifest.permission.VIBRATE),
        )
    }

    /// Permissão de runtime pedível pela chave, ou null quando não
    /// há diálogo para ela neste aparelho (normal, especial ou não
    /// aplicável).
    @Suppress("DEPRECATION") // READ_EXTERNAL_STORAGE (até a API 32)
    private fun runtimePermissionFor(key: String?): String? = when (key) {
        "camera" -> Manifest.permission.CAMERA
        "microphone" -> Manifest.permission.RECORD_AUDIO
        "notifications" -> if (Build.VERSION.SDK_INT >= 33) {
            Manifest.permission.POST_NOTIFICATIONS
        } else {
            null
        }
        "storage" -> if (Build.VERSION.SDK_INT <= 32) {
            Manifest.permission.READ_EXTERNAL_STORAGE
        } else {
            null
        }
        else -> null
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray,
    ) {
        // Super primeiro: plugins que também pedem permissão
        // (câmera, gravador, notificações) continuam recebendo o
        // resultado deles.
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != PERMISSIONS_REQUEST_CODE) return
        val pending = pendingPermissionResult ?: return
        pendingPermissionResult = null
        pending.success(permissionsStatus())
    }

    /// Página da aplicação nas configurações do sistema: é lá que
    /// se desativa uma permissão ativa (o Android não deixa a
    /// aplicação revogar a própria permissão).
    private fun openAppSettings(): Boolean = try {
        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
            .apply {
                data = Uri.fromParts("package", packageName, null)
            }
        startActivity(intent)
        true
    } catch (_: Exception) {
        false
    }

    /// Tela do sistema dos alarmes exatos (API 31+), onde a
    /// permissão especial liga e desliga; sem ela, cai para a
    /// página da aplicação.
    private fun openExactAlarmSettings(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                val intent = Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM)
                    .apply {
                        data = Uri.fromParts("package", packageName, null)
                    }
                startActivity(intent)
                return true
            } catch (_: Exception) {
                // Sem a tela própria neste aparelho: página geral.
            }
        }
        return openAppSettings()
    }

    private class SaveCancelledException : Exception()

    /// Verdadeiro quando o erro de escrita é falta de espaço/cota
    /// no destino: o canal devolve o código nomeado `no_space` e
    /// o Dart monta o aviso com tamanhos — o "write failed:
    /// ENOSPC" cru do sistema nunca chega ao usuário.
    private fun isSpaceError(e: Throwable): Boolean {
        var current: Throwable? = e
        while (current != null) {
            val text = (current.message ?: "").lowercase()
            if (text.contains("enospc") ||
                text.contains("no space left") ||
                text.contains("write failed")
            ) {
                return true
            }
            current = current.cause
        }
        return false
    }

    /// Estado da alocação para [bytes] no volume interno:
    /// (concedido, alocável). Lê `getAllocatableBytes` do volume
    /// do armazenamento do app e, cabendo, chama `allocateBytes`
    /// (o sistema pode apagar cache de outros aplicativos para
    /// abrir o espaço). API 26+; abaixo disso, ou com qualquer
    /// falha da consulta, devolve concedido sem número e a
    /// escrita tenta como antes. [bytes] zero = só consultar
    /// quanto o sistema libera (plano do backup em partes), sem
    /// alocar nem abrir tela.
    private fun allocationState(bytes: Long): Pair<Boolean, Long> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return Pair(true, -1L)
        }
        return try {
            val manager = getSystemService(StorageManager::class.java)
                ?: return Pair(true, -1L)
            val uuid = manager.getUuidForPath(filesDir)
            val allocatable = manager.getAllocatableBytes(uuid)
            if (bytes <= 0L) {
                Pair(true, allocatable)
            } else if (allocatable >= bytes) {
                try {
                    manager.allocateBytes(uuid, bytes)
                } catch (_: Exception) {
                    // Alocável bastava mas alocar falhou: a escrita
                    // tenta mesmo assim; ENOSPC vira aviso nomeado.
                }
                Pair(true, allocatable)
            } else {
                Pair(false, allocatable)
            }
        } catch (_: Exception) {
            Pair(true, -1L)
        }
    }

    /// Pedido de alocação vindo do Dart, uma vez por tentativa:
    /// destino em outro volume (cartão SD) não passa pela cota
    /// interna e volta concedido; cabendo no alocável, aloca e
    /// concede; não cabendo, abre uma vez a tela do sistema de
    /// liberar espaço e responde com o valor relido ao voltar.
    private fun requestAllocation(
        bytes: Long,
        uriText: String?,
        result: MethodChannel.Result,
    ) {
        if (uriText != null && isOtherVolumeDocument(uriText)) {
            result.success(
                mapOf("granted" to true, "allocatableBytes" to -1L),
            )
            return
        }
        if (pendingAllocationResult != null) {
            result.error("busy", "pedido de alocação já aberto", null)
            return
        }
        storageExecutor.execute {
            val (granted, allocatable) = allocationState(bytes)
            if (granted || bytes <= 0L ||
                Build.VERSION.SDK_INT < Build.VERSION_CODES.O
            ) {
                runOnUiThread {
                    result.success(
                        mapOf(
                            "granted" to granted,
                            "allocatableBytes" to allocatable,
                        ),
                    )
                }
                return@execute
            }
            runOnUiThread {
                try {
                    val manager =
                        getSystemService(StorageManager::class.java)
                    val intent = Intent(
                        StorageManager.ACTION_MANAGE_STORAGE,
                    ).apply {
                        if (manager != null) {
                            putExtra(
                                StorageManager.EXTRA_UUID,
                                manager.getUuidForPath(filesDir),
                            )
                        }
                        putExtra(
                            StorageManager.EXTRA_REQUESTED_BYTES,
                            bytes,
                        )
                    }
                    pendingAllocationResult = result
                    pendingAllocationBytes = bytes
                    manageStorageLauncher.launch(intent)
                } catch (_: Exception) {
                    // Sem a tela do sistema neste aparelho: recusado
                    // com o número, o Dart avisa e oferece partes.
                    pendingAllocationResult = null
                    result.success(
                        mapOf(
                            "granted" to false,
                            "allocatableBytes" to allocatable,
                        ),
                    )
                }
            }
        }
    }

    /// Documento SAF em outro volume (cartão SD): autoridade do
    /// armazenamento externo com volume diferente de `primary`.
    /// A cota interna do aplicativo não se aplica a ele.
    private fun isOtherVolumeDocument(uriText: String): Boolean {
        return try {
            val uri = Uri.parse(uriText)
            if (uri.authority !=
                "com.android.externalstorage.documents"
            ) {
                return false
            }
            val documentId = DocumentsContract.getDocumentId(uri)
            val volume = documentId.substringBefore(':')
            volume.isNotEmpty() && volume != "primary"
        } catch (_: Exception) {
            false
        }
    }

    /// Copia [source] para o documento [uri] em streaming, com
    /// progresso por bytes. Erro ou cancelamento apaga o documento
    /// parcial no destino (best-effort): nada de ZIP truncado
    /// fingindo backup válido.
    private fun writeToDocument(
        source: File,
        uri: Uri,
        onProgress: (Long, Long) -> Unit,
    ) {
        val total = source.length()
        var done = 0L
        var lastReportedPercent = -1L
        try {
            val output = contentResolver.openOutputStream(uri, "wt")
                ?: throw IOException("destino não aceita gravação")
            output.use { out ->
                source.inputStream().use { input ->
                    val buffer = ByteArray(256 * 1024)
                    while (true) {
                        if (saveWriteCancelled.get()) {
                            throw SaveCancelledException()
                        }
                        val read = input.read(buffer)
                        if (read < 0) break
                        out.write(buffer, 0, read)
                        done += read
                        // Progresso por percentual (no máximo ~100
                        // avisos): a cada 4 MB, um backup de 2 GB
                        // postava 512 rebuilds na thread principal.
                        val percent =
                            if (total == 0L) 100L else done * 100 / total
                        if (percent != lastReportedPercent ||
                            done == total
                        ) {
                            lastReportedPercent = percent
                            onProgress(done, total)
                        }
                    }
                    out.flush()
                }
            }
            if (done != total) {
                throw IOException(
                    "gravação incompleta: $done de $total bytes"
                )
            }
            onProgress(total, total)
        } catch (e: Exception) {
            try {
                DocumentsContract.deleteDocument(contentResolver, uri)
            } catch (_: Exception) {
                // Provedor pode recusar apagar; o erro original vale.
            }
            throw e
        }
    }

    private fun deleteDocumentIfEmpty(uri: Uri) {
        var size: Long? = null
        contentResolver.query(
            uri,
            arrayOf(OpenableColumns.SIZE),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (index >= 0 && !cursor.isNull(index)) {
                    size = cursor.getLong(index)
                }
            }
        }
        if (size == 0L) {
            DocumentsContract.deleteDocument(contentResolver, uri)
        }
    }

    private companion object {
        // Varredura depois do fim do trecho, para amostras em ordem
        // de decodificação (B-frames) com PTS dentro do trecho não
        // serem cortadas pela primeira amostra além do fim.
        // Espelha trimReorderMargin em media_edit_logic.dart.
        const val TRIM_REORDER_MARGIN_US = 2_000_000L

        // Pedido de permissão da tela "Gerenciar permissões".
        const val PERMISSIONS_REQUEST_CODE = 7311
    }

    // App já aberto (launchMode singleTask).
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == Intent.ACTION_VIEW && intent.data != null) {
            val ch = openChannel ?: return
            val uri = intent.data!!
            val type = intent.type
            ch.invokeMethod("onViewStarted", null)
            executor.execute {
                val map = copyOne(uri, type, "open_with") { done, total ->
                    runOnUiThread {
                        ch.invokeMethod(
                            "onViewProgress",
                            mapOf("bytesDone" to done, "bytesTotal" to total),
                        )
                    }
                }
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
                onBytes = { done, total ->
                    ch.invokeMethod(
                        "onShareBytes",
                        mapOf("bytesDone" to done, "bytesTotal" to total),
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
        onBytes: ((done: Long, total: Long) -> Unit)? = null,
        onDone: (Map<String, Any?>) -> Unit,
    ) {
        executor.execute {
            // Tamanhos declarados de todos os arquivos (nesta thread,
            // nunca na principal): com todos conhecidos, o progresso é
            // por bytes acumulados — um arquivo único de 2 GB avança a
            // barra em vez de ficar num spinner sem sinal por minutos.
            // Sem algum tamanho, vale o progresso por arquivo.
            val sizes = p.uris.map { declaredSize(it) }
            val totalBytes = if (sizes.all { it != null && it > 0 }) {
                sizes.sumOf { it!! }
            } else {
                null
            }
            var completedBytes = 0L
            var lastBytesEventMs = 0L
            val files = ArrayList<Map<String, Any?>>()
            var failed = 0
            var done = 0
            for ((index, u) in p.uris.withIndex()) {
                val base = completedBytes
                val m = copyOne(u, null, "share_in", sizes[index]) { copied, _ ->
                    // Throttle: no máximo um evento a cada 250 ms para a
                    // thread principal/Dart — progresso não pode virar
                    // enxurrada de rebuilds durante a cópia.
                    if (onBytes != null && totalBytes != null) {
                        val now = System.currentTimeMillis()
                        if (now - lastBytesEventMs >= 250) {
                            lastBytesEventMs = now
                            val cumulative = base + copied
                            runOnUiThread { onBytes(cumulative, totalBytes) }
                        }
                    }
                }
                completedBytes += sizes[index] ?: 0L
                if (onBytes != null && totalBytes != null) {
                    val cumulative = completedBytes
                    runOnUiThread { onBytes(cumulative, totalBytes) }
                }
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

    private fun copyOne(
        uri: Uri,
        type: String?,
        folder: String,
        knownSize: Long? = null,
        onBytes: ((copied: Long, total: Long?) -> Unit)? = null,
    ): Map<String, Any?> {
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
            val expectedSize = knownSize ?: declaredSize(uri)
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
            // Loop manual (em vez de copyTo) para reportar bytes
            // copiados; buffer de 256 KB, sem fsync: a integridade é
            // conferida pelo tamanho final abaixo e o parcial é
            // apagado em qualquer falha.
            var copied = 0L
            var lastBytesEventMs = 0L
            input.use { i ->
                target.outputStream().use { o ->
                    val buffer = ByteArray(256 * 1024)
                    while (true) {
                        val read = i.read(buffer)
                        if (read < 0) break
                        if (read == 0) continue
                        o.write(buffer, 0, read)
                        copied += read
                        if (onBytes != null) {
                            val now = System.currentTimeMillis()
                            if (now - lastBytesEventMs >= 250) {
                                lastBytesEventMs = now
                                onBytes(copied, expectedSize)
                            }
                        }
                    }
                }
            }
            onBytes?.invoke(copied, expectedSize)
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

    // ------------------------------------------------------------------
    // Recorte de vídeo: MediaExtractor + MediaMuxer, sem re-encodar.
    // As amostras (vídeo + áudio) são copiadas como estão para um MP4
    // novo; por isso o corte começa no quadro-chave anterior ao
    // início pedido (SEEK_TO_PREVIOUS_SYNC) e codecs/contêineres que
    // o MediaMuxer não aceita falham como "unsupported", sem tocar no
    // arquivo original (quem chama só substitui depois do sucesso).
    // ------------------------------------------------------------------

    private class TrimException(val code: String, message: String) :
        Exception(message)

    /**
     * Início efetivo do recorte em µs: PTS do quadro-chave anterior
     * (ou igual) a [startUs], sondado só na faixa de vídeo. Sem faixa
     * de vídeo (só áudio), o início pedido já é exato. Se não há
     * quadro-chave antes (início antes do primeiro), vale o próximo.
     * É o mesmo cálculo do recorte, para a tela mostrar a duração
     * que o arquivo salvo terá.
     */
    private fun probeActualStartUs(input: File, startUs: Long): Long {
        if (!input.exists()) {
            throw TrimException("io", "arquivo de origem não existe")
        }
        val extractor = MediaExtractor()
        try {
            try {
                extractor.setDataSource(input.absolutePath)
            } catch (e: IOException) {
                throw TrimException("unsupported", "formato não reconhecido")
            } catch (e: IllegalArgumentException) {
                throw TrimException("unsupported", "formato não reconhecido")
            }
            var videoTrack = -1
            for (i in 0 until extractor.trackCount) {
                val mime = extractor.getTrackFormat(i)
                    .getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/")) {
                    videoTrack = i
                    break
                }
            }
            if (videoTrack < 0) return startUs
            extractor.selectTrack(videoTrack)
            extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            var sampleTime = extractor.sampleTime
            val isSync = extractor.sampleFlags and
                MediaExtractor.SAMPLE_FLAG_SYNC != 0
            if (sampleTime < 0 || !isSync) {
                // Nenhum quadro-chave antes do início pedido: o corte
                // só pode começar no próximo.
                extractor.seekTo(startUs, MediaExtractor.SEEK_TO_NEXT_SYNC)
                sampleTime = extractor.sampleTime
            }
            return if (sampleTime >= 0) sampleTime else startUs
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Recorta [input] para [output] entre [startMs] e [endMs].
     * Devolve (início real em ms, duração esperada em ms): o início
     * real é o quadro-chave anterior ao pedido e a duração é
     * `fim - início real` — o tempo que a tela mostra e o arquivo
     * salvo tem. [onProgress] recebe 0..1 conforme as amostras copiam.
     *
     * Correções em relação à cópia ingênua de amostras:
     * - todas as faixas rebaseiam pelo início real (vídeo começa em
     *   ~0, áudio junto, offset relativo preservado). Antes, o offset
     *   era a primeira amostra que o extractor entregava e o áudio
     *   começava atrasado pelo trecho até o início pedido — a
     *   travadinha no início da reprodução;
     * - amostras antes do início real são descartadas (áudio anterior
     *   ao quadro-chave e B-frames apresentados antes dele, cujas
     *   referências ficaram fora), nunca grampeadas em PTS 0;
     * - o fim é por faixa (descarta PTS >= fim e segue varrendo):
     *   amostras em ordem de decodificação têm PTS fora de ordem, e
     *   parar na primeira além do fim cortava o rabo das outras
     *   faixas. A varredura só para [TRIM_REORDER_MARGIN_US] depois
     *   do fim;
     * - a duração gravada no formato de cada faixa é a do trecho,
     *   não a do vídeo inteiro copiada do formato de origem.
     */
    private fun trimVideo(
        input: File,
        output: File,
        startMs: Long,
        endMs: Long,
        cancelled: AtomicBoolean,
        onProgress: (Double) -> Unit,
    ): Pair<Long, Long> {
        if (!input.exists()) {
            throw TrimException("io", "arquivo de origem não existe")
        }
        val startUs = startMs * 1000
        val endUs = endMs * 1000
        val actualStartUs = probeActualStartUs(input, startUs)
        val expectedDurationUs = endUs - actualStartUs
        if (expectedDurationUs <= 0) {
            throw TrimException("invalid", "trecho inválido")
        }

        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        var muxerStarted = false
        try {
            try {
                extractor.setDataSource(input.absolutePath)
            } catch (e: IOException) {
                throw TrimException("unsupported", "formato não reconhecido")
            } catch (e: IllegalArgumentException) {
                throw TrimException("unsupported", "formato não reconhecido")
            }

            // Faixas de vídeo e áudio; legenda/metadados ficam de fora
            // (o MediaMuxer não os copia).
            val trackMap = HashMap<Int, Int>() // extractor -> muxer
            val videoTracks = HashSet<Int>()
            var maxInputSize = 1024 * 1024
            var rotation = 0
            output.parentFile?.mkdirs()
            if (output.exists()) output.delete()
            val newMuxer = try {
                MediaMuxer(
                    output.absolutePath,
                    MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4,
                )
            } catch (e: IOException) {
                throw TrimException("io", e.message ?: "não foi possível criar a saída")
            }
            muxer = newMuxer

            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (!mime.startsWith("video/") && !mime.startsWith("audio/")) {
                    continue
                }
                extractor.selectTrack(i)
                // Duração do trecho, não a do vídeo inteiro: copiar o
                // KEY_DURATION de origem fazia players lerem a duração
                // antiga do arquivo recortado.
                format.setLong(MediaFormat.KEY_DURATION, expectedDurationUs)
                val muxerIndex = try {
                    newMuxer.addTrack(format)
                } catch (e: IllegalArgumentException) {
                    throw TrimException(
                        "unsupported",
                        "codec sem suporte para recorte: $mime",
                    )
                } catch (e: IllegalStateException) {
                    throw TrimException(
                        "unsupported",
                        "codec sem suporte para recorte: $mime",
                    )
                }
                trackMap[i] = muxerIndex
                if (mime.startsWith("video/")) {
                    if (videoTracks.isEmpty()) {
                        rotation = rotationOf(input, format)
                    }
                    videoTracks.add(i)
                }
                if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                    val size = format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
                    if (size > maxInputSize) maxInputSize = size
                }
            }
            if (trackMap.isEmpty()) {
                throw TrimException("unsupported", "nenhuma faixa de vídeo/áudio")
            }
            if (rotation != 0) {
                try {
                    newMuxer.setOrientationHint(rotation)
                } catch (_: IllegalArgumentException) {
                    // Rotação fora de 0/90/180/270: segue sem a dica.
                }
            }

            // Posiciona no início real (quadro-chave). O áudio é
            // posicionado junto e as amostras anteriores a ele são
            // descartadas no laço, então as duas faixas começam em ~0.
            extractor.seekTo(
                actualStartUs,
                MediaExtractor.SEEK_TO_PREVIOUS_SYNC,
            )

            newMuxer.start()
            muxerStarted = true

            var buffer = ByteBuffer.allocate(maxInputSize)
            val info = MediaCodec.BufferInfo()
            var written = 0
            var videoStarted = videoTracks.isEmpty()
            var lastPercent = -1
            while (true) {
                if (cancelled.get()) {
                    throw TrimException("cancelled", "recorte cancelado")
                }
                val trackIndex = extractor.sampleTrackIndex
                if (trackIndex < 0) break
                val sampleTimeUs = extractor.sampleTime
                if (sampleTimeUs < 0) break
                // Fim da varredura: bem depois do fim do trecho,
                // nenhuma amostra seguinte (mesmo fora de ordem)
                // volta para dentro dele.
                if (sampleTimeUs >= endUs + TRIM_REORDER_MARGIN_US) break

                val muxerIndex = trackMap[trackIndex]
                val inRange = sampleTimeUs >= actualStartUs &&
                    sampleTimeUs < endUs
                if (muxerIndex != null && inRange) {
                    val isVideo = trackIndex in videoTracks
                    val isSync = extractor.sampleFlags and
                        MediaExtractor.SAMPLE_FLAG_SYNC != 0
                    // Vídeo só entra a partir de um quadro-chave:
                    // amostras anteriores a ele referenciam quadros
                    // que ficaram fora do recorte.
                    if (!isVideo || videoStarted || isSync) {
                        if (isVideo) videoStarted = true
                        val sampleSize = extractor.sampleSize
                        if (sampleSize > Int.MAX_VALUE) {
                            throw TrimException(
                                "unsupported",
                                "amostra grande demais para recortar",
                            )
                        }
                        if (sampleSize > buffer.capacity()) {
                            buffer = ByteBuffer.allocate(sampleSize.toInt())
                        }
                        buffer.clear()
                        val size = extractor.readSampleData(buffer, 0)
                        if (size < 0) break
                        if (size == 0) {
                            if (!extractor.advance()) break
                            continue
                        }
                        buffer.position(0)
                        buffer.limit(size)
                        info.offset = 0
                        info.size = size
                        // Rebase comum às faixas: vídeo em ~0 e o
                        // offset relativo áudio×vídeo preservado.
                        info.presentationTimeUs =
                            sampleTimeUs - actualStartUs
                        info.flags = extractor.sampleFlags and
                            MediaExtractor.SAMPLE_FLAG_SYNC
                        try {
                            newMuxer.writeSampleData(muxerIndex, buffer, info)
                        } catch (e: IllegalArgumentException) {
                            // Ex.: amostra que o muxer recusa.
                            throw TrimException(
                                "unsupported",
                                "este vídeo não pode ser recortado sem re-encodar",
                            )
                        }
                        written++
                    }
                }
                val progress = ((sampleTimeUs - actualStartUs).toDouble() /
                    expectedDurationUs).coerceIn(0.0, 1.0)
                val percent = (progress * 100).toInt()
                if (percent != lastPercent) {
                    lastPercent = percent
                    onProgress(progress)
                }
                if (!extractor.advance()) break
            }
            if (written == 0 || !videoStarted) {
                throw TrimException("invalid", "nenhuma amostra no trecho")
            }
            // Fecha o arquivo aqui: se stop() falhar, é erro do
            // recorte (parcial apagado), não sucesso com arquivo
            // truncado.
            try {
                newMuxer.stop()
                muxerStarted = false
            } catch (e: IllegalStateException) {
                throw TrimException("io", "não foi possível fechar o vídeo recortado")
            }
            onProgress(1.0)
            return Pair(actualStartUs / 1000, expectedDurationUs / 1000)
        } catch (e: Exception) {
            // Parcial não fica para trás; o original nunca é tocado.
            try {
                output.delete()
            } catch (_: Exception) {
            }
            throw e
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
            }
            val m = muxer
            if (m != null) {
                try {
                    if (muxerStarted) m.stop()
                } catch (_: Exception) {
                    // stop() falha se nenhuma amostra válida entrou;
                    // o erro real já foi lançado acima.
                }
                try {
                    m.release()
                } catch (_: Exception) {
                }
            }
        }
    }

    /** Rotação do vídeo (dica para o muxer): formato da faixa, com
     *  o metadado do arquivo como reserva. */
    private fun rotationOf(input: File, videoFormat: MediaFormat): Int {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
                videoFormat.containsKey(MediaFormat.KEY_ROTATION)
            ) {
                return videoFormat.getInteger(MediaFormat.KEY_ROTATION)
            }
        } catch (_: Exception) {
        }
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(input.absolutePath)
            retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION,
            )?.toIntOrNull() ?: 0
        } catch (_: Exception) {
            0
        } finally {
            // release() só existe da API 29 em diante.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                try {
                    retriever.release()
                } catch (_: Exception) {
                }
            }
        }
    }

}