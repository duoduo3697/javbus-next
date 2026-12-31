package io.github.jnext

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor

/** Read-only, user-selected trees. No broad storage permission or staging copies. */
class LocalMediaDocuments(activity: Activity, private val worker: Executor) {
    private val context = activity.applicationContext
    private var host: Activity? = activity
    private val activity: Activity get() = checkNotNull(host)
    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    fun attach(activity: Activity) { host = activity }
    fun detach(activity: Activity) {
        if (host !== activity) return
        initialBrightness?.let { value -> activity.window.attributes = activity.window.attributes.apply { screenBrightness = value } }
        initialBrightness = null
        host = null
        pending?.second?.error("cancelled", "文件选择已中断", null)
        pending = null
    }
    private val audio = context.getSystemService(android.content.Context.AUDIO_SERVICE) as android.media.AudioManager
    private var initialBrightness: Float? = null
    private var channel: MethodChannel? = null
    private var receiving = false
    private var focusRequest: android.media.AudioFocusRequest? = null
    private val focusListener = android.media.AudioManager.OnAudioFocusChangeListener { change ->
        if (change < 0) channel?.invokeMethod("pausePlayback", null)
    }
    private val noisy = object : android.content.BroadcastReceiver() {
        override fun onReceive(context: android.content.Context?, intent: Intent?) {
            if (intent?.action == android.media.AudioManager.ACTION_AUDIO_BECOMING_NOISY) channel?.invokeMethod("pausePlayback", null)
        }
    }
    fun attach(value: MethodChannel) { channel = value }
    private fun requestFocus(): Boolean {
        if (shizukuPlaybackInvalidated) return false
        if (shizukuFiles.isNotEmpty() && !shizuku.canRead()) {
            interruptShizukuPlayback()
            return false
        }
        if (!receiving) {
            val filter = android.content.IntentFilter(android.media.AudioManager.ACTION_AUDIO_BECOMING_NOISY)
            if (android.os.Build.VERSION.SDK_INT >= 33) context.registerReceiver(noisy, filter, android.content.Context.RECEIVER_NOT_EXPORTED)
            else context.registerReceiver(noisy, filter)
            receiving = true
        }
        val granted = if (android.os.Build.VERSION.SDK_INT >= 26) {
            val request = focusRequest ?: android.media.AudioFocusRequest.Builder(android.media.AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(android.media.AudioAttributes.Builder().setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                    .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MOVIE).build())
                .setOnAudioFocusChangeListener(focusListener).build().also { focusRequest = it }
            audio.requestAudioFocus(request)
        } else {
            @Suppress("DEPRECATION")
            audio.requestAudioFocus(focusListener, android.media.AudioManager.STREAM_MUSIC, android.media.AudioManager.AUDIOFOCUS_GAIN)
        }
        return granted == android.media.AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }
    private fun releaseFocus() {
        if (android.os.Build.VERSION.SDK_INT >= 26) focusRequest?.let { audio.abandonAudioFocusRequest(it) }
        else {
            @Suppress("DEPRECATION")
            audio.abandonAudioFocus(focusListener)
        }
        if (receiving) { context.unregisterReceiver(noisy); receiving = false }
    }
    private var pending: Pair<Int, MethodChannel.Result>? = null
    private val subtitles = java.util.concurrent.ConcurrentHashMap<String, android.os.ParcelFileDescriptor>()
    private val shizukuFiles = java.util.concurrent.ConcurrentHashMap<String, android.os.ParcelFileDescriptor>()
    @Volatile private var shizukuPlaybackInvalidated = false
    private val shizukuClient = lazy {
        ShizukuMediaClient(context) { interruptShizukuPlayback() }
    }
    private val shizuku by shizukuClient
    private fun interruptShizukuPlayback() {
        if (shizukuFiles.isEmpty()) return
        shizukuPlaybackInvalidated = true
        channel?.invokeMethod("pausePlayback", "Shizuku 访问已中断，请恢复服务和授权后重新打开视频")
        shizukuFiles.values.forEach { runCatching { it.close() } }
        shizukuFiles.clear()
    }
    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getSystemVolume", "setSystemVolume" -> {
                try {
                    val stream = android.media.AudioManager.STREAM_MUSIC
                    val maximum = audio.getStreamMaxVolume(stream).coerceAtLeast(1)
                    if (call.method == "setSystemVolume") {
                        val value = (call.arguments as Number).toDouble()
                        require(value.isFinite())
                        val index = kotlin.math.round(value.coerceIn(0.0, 1.0) * maximum).toInt()
                        audio.setStreamVolume(stream, index, 0)
                    }
                    result.success(audio.getStreamVolume(stream).toDouble() / maximum)
                } catch (_: Exception) {
                    result.error("system_volume", "无法调整系统媒体音量，请使用设备音量键", null)
                }
            }
            "shizukuStatus" -> result.success(shizuku.status())
            "requestShizuku" -> shizuku.request(result)
            "openShizuku" -> {
                val intent = activity.packageManager.getLaunchIntentForPackage("moe.shizuku.privileged.api")
                if (intent == null) result.error("shizuku_missing", "请先安装 Shizuku，再返回连接", null)
                else try { activity.startActivity(intent); result.success(null) }
                catch (_: Exception) { result.error("shizuku_missing", "无法打开 Shizuku，请手动启动后重试", null) }
            }
            "getBrightness" -> {
                val current = host?.window?.attributes?.screenBrightness ?: -1f
                if (initialBrightness == null) initialBrightness = current
                val setting = android.provider.Settings.System.getInt(context.contentResolver, android.provider.Settings.System.SCREEN_BRIGHTNESS, 128)
                // Some OEMs use a range above 255; never start the gesture outside 0..1.
                result.success(if (current >= 0) current.toDouble().coerceIn(0.0, 1.0) else if (setting in 0..255) setting / 255.0 else 0.5)
            }
            "setBrightness" -> {
                val window = host?.window
                if (window == null) { result.success(null); return }
                if (initialBrightness == null) initialBrightness = window.attributes.screenBrightness
                val value = (call.arguments as Number).toFloat().coerceIn(0f, 1f)
                window.attributes = window.attributes.apply { screenBrightness = value }
                result.success(null)
            }
            "resetBrightness" -> {
                initialBrightness?.let { value -> host?.window?.let { window -> window.attributes = window.attributes.apply { screenBrightness = value } } }
                initialBrightness = null
                result.success(null)
            }
            "requestPlaybackFocus" -> result.success(requestFocus())
            "releasePlaybackFocus" -> { releaseFocus(); result.success(null) }
            "pickDirectory", "pickSubtitle" -> {
                if (pending != null) { result.error("busy", "文件选择器已打开", null); return }
                val code = if (call.method == "pickDirectory") 8030 else 8031
                val intent = if (code == 8030) Intent(Intent.ACTION_OPEN_DOCUMENT_TREE) else
                    Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        type = "*/*"
                        addCategory(Intent.CATEGORY_OPENABLE)
                    }
                intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                try {
                    pending = code to result
                    activity.startActivityForResult(intent, code)
                } catch (_: Exception) {
                    pending = null
                    result.error("picker_failed", "无法打开文件选择器", null)
                }
            }
            "closeFile" -> {
                (call.arguments as? String)?.let { lease ->
                    runCatching { subtitles.remove(lease)?.close() }
                    runCatching { shizukuFiles.remove(lease)?.close() }
                    if (shizukuFiles.isEmpty()) shizukuPlaybackInvalidated = false
                }
                result.success(null)
            }
            else -> worker.execute {
                try {
                    val value: Any? = when (call.method) {
                        "shizukuFolders" -> {
                            val args = call.arguments as Map<*, *>
                            shizuku.folders(args["path"] as String, (args["offset"] as Number).toInt())
                        }
                        "authorizeShizukuDirectory" -> shizuku.authorize(call.arguments as String)
                        "scanDirectory" -> {
                            val token = call.arguments as String
                            if (token.startsWith(ShizukuMediaClient.PREFIX)) shizuku.scan(token) else scan(tree(token))
                        }
                        "forgetDirectory" -> {
                            val token = call.arguments as String
                            if (token.startsWith(ShizukuMediaClient.PREFIX)) shizuku.forget(token)
                            else context.contentResolver.releasePersistableUriPermission(tree(token), Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            null
                        }
                        "openFile" -> {
                            val args = call.arguments as Map<*, *>
                            if ((args["directory"] as String).startsWith(ShizukuMediaClient.PREFIX)) {
                                val descriptor = shizuku.open(args["directory"] as String, args["file"] as String)
                                val lease = java.util.UUID.randomUUID().toString()
                                shizukuFiles[lease] = descriptor
                                shizukuPlaybackInvalidated = false
                                mapOf("uri" to "fd://${descriptor.fd}", "lease" to lease)
                            } else {
                                val uri = file(args)
                                context.contentResolver.openFileDescriptor(uri, "r")?.use { } ?: error("文件无法读取")
                                shizukuPlaybackInvalidated = false
                                mapOf("uri" to uri.toString(), "lease" to "")
                            }
                        }
                        "imageThumbnail", "imagePreview" -> picture(
                            call.arguments as Map<*, *>, if (call.method == "imageThumbnail") 512 else 2560
                        )
                        "thumbnail" -> {
                            val args = call.arguments as Map<*, *>
                            val descriptor = if ((args["directory"] as String).startsWith(ShizukuMediaClient.PREFIX))
                                shizuku.open(args["directory"] as String, args["file"] as String) else null
                            val retriever = android.media.MediaMetadataRetriever()
                            try {
                                if (descriptor != null) retriever.setDataSource(descriptor.fileDescriptor)
                                else retriever.setDataSource(context, file(args))
                                val bitmap = if (android.os.Build.VERSION.SDK_INT >= 27) {
                                    retriever.getScaledFrameAtTime(-1, android.media.MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 512, 512)
                                } else retriever.getFrameAtTime(-1)
                                bitmap?.let { original ->
                                    val scale = minOf(1.0, 512.0 / maxOf(original.width, original.height))
                                    val preview = if (scale < 1) android.graphics.Bitmap.createScaledBitmap(original,
                                        maxOf(1, (original.width * scale).toInt()), maxOf(1, (original.height * scale).toInt()), true) else original
                                    try {
                                        java.io.ByteArrayOutputStream().use { output ->
                                            preview.compress(android.graphics.Bitmap.CompressFormat.JPEG, 80, output)
                                            output.toByteArray()
                                        }
                                    } finally {
                                        if (preview !== original) preview.recycle()
                                        original.recycle()
                                    }
                                }
                            } finally { try { retriever.release() } finally { descriptor?.close() } }
                        }
                        else -> { main.post { result.notImplemented() }; return@execute }
                    }
                    main.post { result.success(value) }
                } catch (e: Exception) {
                    val enhanced = call.method.contains("Shizuku", ignoreCase = true) || call.arguments.toString().contains(ShizukuMediaClient.PREFIX)
                    val message = if (enhanced) when (e) {
                        is SecurityException -> "目录超出授权范围，请选择具体的共享存储目录"
                        is android.os.RemoteException -> "Shizuku 文件服务已断开，请重试"
                        else -> e.message?.takeIf { it.contains(Regex("[\\u4e00-\\u9fff]")) }
                            ?: "无法读取 Shizuku 目录，请确认服务和授权有效后重试"
                    } else if (e is IncompleteDirectory) "目录尚未完整读取，请稍后重试"
                    else "无法读取目录或文件，请确认文件存在并重新授权"
                    val status = if (enhanced) runCatching { shizuku.status() }.getOrNull() else null
                    val code = when {
                        status?.get("running") == false -> "shizuku_stopped"
                        status?.get("authorized") == false -> "shizuku_denied"
                        e is IncompleteDirectory -> "media_incomplete"
                        e is SecurityException -> "media_permission"
                        e is java.io.FileNotFoundException -> "media_missing"
                        else -> "media_access_failed"
                    }
                    main.post { result.error(code, message, null) }
                }
            }
        }
    }
    private fun tree(value: String): Uri = Uri.parse(value).also {
        require(it.scheme == "content" && DocumentsContract.isTreeUri(it))
    }
    // Open each pass separately: a SAF provider can return a non-seekable pipe.
    private fun picture(args: Map<*, *>, limit: Int): ByteArray {
        val directory = args["directory"] as String
        val path = args["file"] as String
        fun stream(): java.io.InputStream =
            if (directory.startsWith(ShizukuMediaClient.PREFIX))
                android.os.ParcelFileDescriptor.AutoCloseInputStream(shizuku.open(directory, path))
            else context.contentResolver.openInputStream(file(args)) ?: error("图片不可读")
        val options = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        stream().use { android.graphics.BitmapFactory.decodeStream(it, null, options) }
        require(options.outWidth > 0 && options.outHeight > 0)
        val largest = maxOf(options.outWidth, options.outHeight)
        while (largest / options.inSampleSize.coerceAtLeast(1) > limit) {
            options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
        }
        options.inJustDecodeBounds = false
        val bitmap = stream().use { android.graphics.BitmapFactory.decodeStream(it, null, options) }
            ?: error("图片解码失败")
        try {
            val orientation = runCatching {
                stream().use { android.media.ExifInterface(it).getAttributeInt("Orientation", 1) }
            }.getOrDefault(1)
            val matrix = android.graphics.Matrix()
            when (orientation) {
                3, 4 -> matrix.setRotate(180f)
                5, 6 -> matrix.setRotate(90f)
                7, 8 -> matrix.setRotate(270f)
            }
            if (orientation in listOf(2, 4, 5, 7)) matrix.postScale(-1f, 1f)
            val oriented = android.graphics.Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
            try {
                return java.io.ByteArrayOutputStream().use { output ->
                    val format = if (oriented.hasAlpha()) android.graphics.Bitmap.CompressFormat.PNG
                        else android.graphics.Bitmap.CompressFormat.JPEG
                    check(oriented.compress(format, 90, output))
                    output.toByteArray()
                }
            } finally {
                if (oriented !== bitmap) oriented.recycle()
            }
        } finally {
            bitmap.recycle()
        }
    }

    private fun file(args: Map<*, *>): Uri {
        val root = tree(args["directory"] as String)
        val uri = Uri.parse(args["file"] as String)
        require(uri.scheme == "content" && uri.authority == root.authority)
        val document = DocumentsContract.buildDocumentUriUsingTree(root, DocumentsContract.getTreeDocumentId(root))
        require(DocumentsContract.isChildDocument(context.contentResolver, document, uri))
        return uri
    }
    private class IncompleteDirectory : Exception()
    private fun scan(root: Uri): List<Map<String, Any>> {
        val resolver = context.contentResolver
        val files = mutableListOf<Map<String, Any>>()
        val seen = mutableSetOf<String>()
        val queue = java.util.ArrayDeque<Pair<String, String>>()
        queue.add(DocumentsContract.getTreeDocumentId(root) to "")
        var count = 0
        while (!queue.isEmpty()) {
            val (parent, relative) = queue.removeFirst()
            if (!seen.add(parent)) continue
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(root, parent)
            resolver.query(children, arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
                DocumentsContract.Document.COLUMN_SIZE,
                DocumentsContract.Document.COLUMN_LAST_MODIFIED,
            ), null, null, null)?.use { cursor ->
                while (cursor.moveToNext()) {
                    require(++count <= 20000) { "目录过大，请选择更小的目录" }
                    val id = cursor.getString(0)
                    val name = cursor.getString(1) ?: continue
                    val mime = cursor.getString(2)
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        queue.add(id to if (relative.isEmpty()) name else "$relative/$name")
                    } else {
                        val mediaName = LocalMediaPaths.documentName(name, mime) ?: continue
                        files.add(mapOf("file" to DocumentsContract.buildDocumentUriUsingTree(root, id).toString(),
                            "name" to mediaName, "parent" to relative.substringAfterLast('/'),
                            "bytes" to if (cursor.isNull(3)) 0L else cursor.getLong(3),
                            "modified" to if (cursor.isNull(4)) 0L else cursor.getLong(4)))
                    }
                }
                val extras = cursor.extras
                if (extras.getBoolean(DocumentsContract.EXTRA_LOADING) || extras.getString(DocumentsContract.EXTRA_ERROR) != null) {
                    throw IncompleteDirectory()
                }
            } ?: error("目录不可读")
        }
        return files
    }
    fun onResult(code: Int, resultCode: Int, data: Intent?): Boolean {
        if (code != 8030 && code != 8031) return false
        val request = pending ?: return true
        pending = null
        val result = request.second
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) { result.success(null); return true }
        worker.execute {
            try {
                val value = if (code == 8030) {
                    val root = tree(uri.toString())
                    context.contentResolver.takePersistableUriPermission(root, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    val doc = DocumentsContract.buildDocumentUriUsingTree(root, DocumentsContract.getTreeDocumentId(root))
                    val name = context.contentResolver.query(doc, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)
                        ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "影片目录"
                    mapOf("token" to root.toString(), "name" to name)
                } else {
                    val name = context.contentResolver.query(uri, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)
                        ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: ""
                    require(name.substringAfterLast('.', "").lowercase() in setOf("srt", "ass", "ssa", "vtt", "sub"))
                    val descriptor = context.contentResolver.openFileDescriptor(uri, "r") ?: error("字幕无法读取")
                    val lease = java.util.UUID.randomUUID().toString()
                    subtitles[lease] = descriptor
                    mapOf("uri" to "fd://${descriptor.fd}", "lease" to lease)
                }
                main.post { result.success(value) }
            } catch (_: Exception) {
                main.post { result.error("permission_failed", if (code == 8030) "无法保存目录授权，请重新选择" else "无法读取字幕，请选择 SRT、ASS、SSA、VTT 或 SUB 文件", null) }
            }
        }
        return true
    }
    fun dispose() {
        if (shizukuClient.isInitialized()) shizuku.dispose()
        shizukuFiles.values.forEach { runCatching { it.close() } }
        shizukuFiles.clear()
        releaseFocus()
        channel = null
        pending?.second?.error("cancelled", "文件选择已中断", null)
        pending = null
        subtitles.values.forEach { try { it.close() } catch (_: Exception) { } }
        subtitles.clear()
    }
    fun onResume() { if (shizukuClient.isInitialized()) shizuku.checkHealth() }
}
