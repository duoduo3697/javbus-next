package io.github.jnext

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.channels.FileChannel
import java.nio.channels.FileLock
import java.io.RandomAccessFile
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executor
import org.json.JSONObject

/** The backup exchange is separate from ZIP activation and its 32 MB limit.
 * Only explicit persisted SAF grants, registered output documents, and our own
 * staging root are writable. Original media is opened read-only. */
class BackupDocuments(private val context: Context, private val worker: Executor, private var host: Activity? = null) {
    private val main = Handler(Looper.getMainLooper())
    private val resolver = context.contentResolver
    private val prefs = context.getSharedPreferences("jnext-backup-documents", 0)
    private val root by lazy { File(context.filesDir, "backup-work").apply { mkdirs() }.canonicalFile }
    private val sources = java.util.concurrent.ConcurrentHashMap<String, File>()
    private val shizukuClient = lazy { ShizukuMediaClient(context, "backup-media") {} }
    private val shizuku by shizukuClient
    private var pendingCancel: File? = null
    private var pending: Pair<Int, MethodChannel.Result>? = null
    private var held: Triple<String, FileChannel, FileLock>? = null
    fun attach(activity: Activity) { host = activity }
    fun detach(activity: Activity) { if (host === activity) { host = null; pending?.second?.error("cancelled", "文件选择已中断", null); pending = null } }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "pickFolder" || call.method == "pickBackup") {
            if (host == null) { result.error("foreground_required", "请打开 JNext 选择文件", null); return }
            if (pending != null) { result.error("busy", "文件选择器已打开", null); return }
            val code = if (call.method == "pickFolder") 8050 else 8051
            val intent = if (code == 8050) Intent(Intent.ACTION_OPEN_DOCUMENT_TREE) else Intent(Intent.ACTION_OPEN_DOCUMENT).apply { type = "*/*"; addCategory(Intent.CATEGORY_OPENABLE) }
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
            try { pendingCancel = (call.arguments as? Map<*, *>)?.get("cancel")?.let { File(it as String) }; pending = code to result; host!!.startActivityForResult(intent, code) }
            catch (_: Exception) { pending = null; result.error("picker_failed", "无法打开系统文件选择器", null) }
            return
        }
        if (call.method == "shareBackup") {
            try {
                val a = call.arguments as Map<*, *>
                val uri = owned(a["plan"] as String, a["file"] as String)
                val share = Intent(Intent.ACTION_SEND).apply {
                    type = "application/octet-stream"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                checkNotNull(host).startActivity(Intent.createChooser(share, "分享备份"))
                result.success(emptyMap<String, Any>())
            } catch (_: Exception) { result.error("share","无法分享备份文件",null) }
            return
        }
        if (call.method == "schedule") {
            try { BackupJobService.schedule(context, (call.arguments as Map<*, *>)["plans"] as List<*>); result.success(null) }
            catch (_: Exception) { result.error("schedule_failed", "自动备份安排未保存，请重试", null) }
            return
        }
        worker.execute {
            try {
                val a = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                val value: Any? = when (call.method) {
                    "workspace" -> mapOf("path" to root.path, "imagesPath" to File(context.filesDir, "saved-images").apply { mkdirs() }.path, "freeBytes" to root.usableSpace, "automatic" to true, "background" to (host == null), "appVersion" to context.packageManager.getPackageInfo(context.packageName, 0).let { "${it.versionName}+${if (android.os.Build.VERSION.SDK_INT >= 28) it.longVersionCode else @Suppress("DEPRECATION") it.versionCode.toLong()}" }, "interruptedPlan" to (prefs.getString("interruptedPlan", null) ?: ""), "interruptedAt" to prefs.getLong("interruptedAt", 0))
                    "acquire" -> {
                        val file = RandomAccessFile(File(root, "task.lock"), "rw").channel
                        val lock = runCatching { file.tryLock() }.getOrNull()
                        if (lock == null) { file.close(); null } else { val id = UUID.randomUUID().toString(); held = Triple(id, file, lock); id }
                    }
                    "release" -> { if (held?.first == call.arguments) { held?.third?.release(); held?.second?.close(); held = null }; null }
                    "openMedia", "probeMedia" -> {
                        val fd = openSource(a["directory"] as String, a["file"] as String)
                        if (call.method == "probeMedia") {
                            ParcelFileDescriptor.AutoCloseInputStream(fd).use { it.read() }
                            mapOf("available" to true)
                        } else {
                            // SAF descriptors may refer to a FUSE inode that Dart cannot reopen
                            // through /proc/self/fd. Stage via the granted descriptor, streaming.
                            val source = File(root, "source-${UUID.randomUUID()}")
                            val cancel = (a["cancel"] as? String)?.let { File(it) }
                            try {
                                require(fd.statSize < 0 || root.usableSpace > fd.statSize + 64L * 1024 * 1024)
                                ParcelFileDescriptor.AutoCloseInputStream(fd).use { input -> source.outputStream().use { hash(input, it, cancel) } }
                                val lease = UUID.randomUUID().toString(); sources[lease] = source
                                mapOf("path" to source.path, "lease" to lease, "bytes" to source.length())
                            } catch (e: Exception) { runCatching { fd.close() }; source.delete(); throw e }
                        }
                    }
                    "closeMedia" -> { sources.remove(call.arguments as String)?.delete(); null }
                    "readExisting" -> {
                        val uri = owned(a["plan"] as String, a["file"] as String)
                        copyInput(uri, (a["cancel"] as? String)?.let { File(it) })
                    }
                    "fileStatus" -> {
                        val uri = owned(a["plan"] as String,a["file"] as String)
                        try {
                            resolver.query(uri,arrayOf(OpenableColumns.SIZE,OpenableColumns.DISPLAY_NAME),null,null,null)?.use { cursor ->
                                if (!cursor.moveToFirst()) mapOf("state" to "missing")
                                else if (cursor.getString(1) != a["name"] || (!cursor.isNull(0) && cursor.getLong(0) != (a["bytes"] as Number).toLong())) mapOf("state" to "changed")
                                else mapOf("state" to "ready","folder" to folderName(uri))
                            } ?: mapOf("state" to "unknown")
                        } catch (_: SecurityException) { mapOf("state" to "denied") }
                    }
                    "relocate", "deleteVerified" -> {
                        val token = a["file"] as String
                        val original = owned(a["plan"] as String,token)
                        val uri = if (call.method=="relocate") checkNotNull(child(authorizedTree(a["folder"] as String),a["name"] as String)) else original
                        resolver.query(uri,arrayOf(OpenableColumns.SIZE,OpenableColumns.DISPLAY_NAME),null,null,null)?.use {
                            check(it.moveToFirst() && it.getString(1)==a["name"] && it.getLong(0)==(a["bytes"] as Number).toLong())
                        } ?: error("文件不可读")
                        if(a["digest"]!=null) check(resolver.openInputStream(uri)?.use { hash(it) } == a["digest"])
                        if(call.method=="relocate") check(prefs.edit().putString("recovered/$token",uri.toString()).commit())
                        else {
                            check(DocumentsContract.deleteDocument(resolver,uri))
                            check(prefs.edit().remove("output/$token").remove("uri/$token").remove("recovered/$token").commit())
                        }
                        emptyMap<String,Any>()
                    }
                    "publish" -> publish(a)
                    "commitPublication" -> { finishPublication(a["plan"] as String, a["file"] as String); null }
                    "recoverPublications" -> {
                        for (key in prefs.all.keys.filter { it.startsWith("publication/") }) {
                            val plan = key.removePrefix("publication/")
                            finishPublication(plan, a[plan] as? String)
                        }; null
                    }
                    "removeOwned" -> {
                        val uri = owned(a["plan"] as String, a["file"] as String)
                        check(DocumentsContract.deleteDocument(resolver, uri))
                        check(prefs.edit().remove("output/${a["file"]}").remove("uri/${a["file"]}").remove("recovered/${a["file"]}").commit()); null
                    }
                    "beginRestore" -> {
                        val parent = authorizedTree(a["folder"] as String)
                        val name = "JNext-restored-${UUID.randomUUID()}"
                        val uri = DocumentsContract.createDocument(resolver, document(parent), DocumentsContract.Document.MIME_TYPE_DIR, name) ?: error("无法创建恢复目录")
                        check(prefs.edit().putString("restore/$uri", parent.toString()).putString("restore-task/$uri", a["name"] as String).commit())
                        try {
                            val marker = DocumentsContract.createDocument(resolver, uri, "application/octet-stream", ".nomedia") ?: error("无法建立媒体隔离标记")
                            resolver.openOutputStream(marker, "w")?.use { it.flush() } ?: error("无法保存媒体隔离标记")
                        } catch (e: Exception) {
                            runCatching { DocumentsContract.deleteDocument(resolver, uri) }
                            prefs.edit().remove("restore/$uri").remove("restore-task/$uri").commit(); throw e
                        }
                        mapOf("token" to parent.toString(), "directory" to uri.toString(), "name" to name)
                    }
                    "restoreVideo" -> restoreVideo(a)
                    "rollbackRestore" -> {
                        val uri = Uri.parse(a["directory"] as String)
                        val registered = prefs.getString("restore/$uri", null)
                        if (registered != null) { require(registered == a["token"]); if (documentExists(uri)) check(DocumentsContract.deleteDocument(resolver, uri)) }; check(prefs.edit().remove("restore/$uri").remove("restore-task/$uri").commit()); null
                    }
                    "finishRestore" -> { val uri = a["directory"] as String; check(prefs.edit().remove("restore/$uri").remove("restore-task/$uri").commit()); null }
                    "recoverRestores" -> {
                        val committed = (call.arguments as List<*>).filterIsInstance<String>().toSet()
                        for (key in prefs.all.keys.filter { it.startsWith("restore/") }) {
                            val uri = key.removePrefix("restore/")
                            if (prefs.getString("restore-task/$uri", null) !in committed && documentExists(Uri.parse(uri))) check(DocumentsContract.deleteDocument(resolver, Uri.parse(uri)))
                            check(prefs.edit().remove(key).remove("restore-task/$uri").commit())
                        }; null
                    }
                    else -> { main.post { result.notImplemented() }; return@execute }
                }
                main.post { result.success(value) }
            } catch (_: Exception) { main.post { result.error("backup_io", "备份文件操作未完成，请检查空间、目录授权或 Shizuku；原文件保留", null) } }
        }
    }

    private fun openSource(token: String, file: String): ParcelFileDescriptor {
        if (token.startsWith(ShizukuMediaClient.PREFIX)) return shizuku.open(token, file)
        val tree = authorizedTree(token, writable = false)
        val uri = Uri.parse(file)
        require(uri.scheme == "content" && uri.authority == tree.authority && DocumentsContract.isChildDocument(resolver, document(tree), uri))
        return resolver.openFileDescriptor(uri, "r") ?: error("文件不可读")
    }
    private fun folderName(tree: Uri): String = DocumentsContract.getTreeDocumentId(tree).replace("primary:", "内部存储 / ").replace("/", " / ").trim()
    private fun documentExists(uri: Uri): Boolean = resolver.query(uri, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID), null, null, null)?.use { it.moveToFirst() } == true
    private fun document(tree: Uri): Uri = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
    private fun authorizedTree(value: String, writable: Boolean = true): Uri {
        val tree = Uri.parse(value)
        require(tree.scheme == "content" && DocumentsContract.isTreeUri(tree))
        check(resolver.persistedUriPermissions.any { it.uri == tree && it.isReadPermission && (!writable || it.isWritePermission) })
        return tree
    }
    private fun owned(plan: String, value: String): Uri {
        require(prefs.getString("output/$value", null) == plan)
        return Uri.parse(prefs.getString("recovered/$value", null) ?: prefs.getString("uri/$value", null) ?: value)
    }
    private fun staged(path: String): File = File(path).canonicalFile.also { require(it.path.startsWith(root.path + File.separator) && it.isFile) }
    private fun safeName(value: String): String = value.replace(Regex("[\\\\/:\\p{Cntrl}]"), "_").take(100).ifBlank { "JNext-backup" }
    private fun mediaName(value: String): String {
        val extension = value.substringAfterLast('.', "").lowercase()
        require(extension.matches(Regex("[a-z0-9]{1,5}")))
        val clean = value.substringBeforeLast('.').replace(Regex("[\\\\/:\\p{Cntrl}]"), "_")
        val stem = StringBuilder(); var bytes = 0
        for (point in clean.codePoints().toArray()) {
            val next = String(Character.toChars(point)); val length = next.toByteArray(Charsets.UTF_8).size
            if (bytes + length > 200) break
            stem.append(next); bytes += length
        }
        return "${stem.toString().ifBlank { "video" }}.$extension"
    }
    private fun hash(input: java.io.InputStream, output: java.io.OutputStream? = null, cancel: File? = null): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(1024 * 1024)
        while (true) {
            check(cancel?.exists() != true) { "已取消" }
            val n = input.read(buffer); if (n < 0) break
            if (output != null) { require(root.usableSpace > n + 32L * 1024 * 1024); output.write(buffer, 0, n) }; digest.update(buffer, 0, n)
        }
        output?.flush()
        return digest.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
    }
    private fun copyInput(uri: Uri, cancel: File? = null): Map<String, Any> {
        val info = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use {
            check(it.moveToFirst()); (it.getString(0) ?: "backup.jnext") to if (it.isNull(1)) -1L else it.getLong(1)
        } ?: error("文件不可读")
        require(info.first.lowercase().endsWith(".jnext"))
        if (info.second >= 0) require(root.usableSpace > info.second + 64L * 1024 * 1024)
        val target = File.createTempFile("input-", ".jnext", root)
        try {
            resolver.openInputStream(uri)?.use { input -> target.outputStream().use { output ->
                val buffer = ByteArray(1024 * 1024)
                while (true) { check(cancel?.exists() != true) { "已取消" }; val n = input.read(buffer); if (n < 0) break; require(root.usableSpace > n + 32L * 1024 * 1024); output.write(buffer, 0, n) }
                output.flush()
            } } ?: error("无法读取备份")
            require(info.second < 0 || target.length() == info.second)
            return mapOf("path" to target.path, "name" to info.first, "bytes" to target.length())
        } catch (e: Exception) { target.delete(); throw e }
    }
    private fun publish(a: Map<*, *>): Map<String, Any> {
        val folder = authorizedTree(a["folder"] as String); val plan = a["plan"] as String
        val source = staged(a["path"] as String); val cancel = File(a["cancel"] as String)
        val expected = a["sha256"] as String
        val updating = a["previous"] as? String
        val previous = updating?.let { owned(plan, it) }
        val name = if (previous != null) resolver.query(previous, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null } ?: error("旧备份不可读") else safeName(a["name"] as String) + "-${UUID.randomUUID().toString().take(8)}.jnext"
        val token = "jnext-output:${UUID.randomUUID()}"
        val j = JSONObject().put("folder", folder.toString()).put("name", name).put("token", token)
            .put("previous", previous?.toString() ?: "").put("previousToken", updating ?: "")
            .put("pendingName", ".jnext-pending-${UUID.randomUUID()}")
            .put("rollbackName", ".jnext-previous-${UUID.randomUUID()}")
            .put("phase", "creating")
        fun log() { check(prefs.edit().putString("publication/$plan", j.toString()).commit()) }
        log()
        try {
            val temp = DocumentsContract.createDocument(resolver, document(folder), "application/octet-stream", j.getString("pendingName")) ?: error("无法写入目标目录")
            j.put("pending", temp.toString()); log()
            resolver.openOutputStream(temp, "w")?.use { output -> source.inputStream().use { check(hash(it, output, cancel) == expected) } } ?: error("无法写入文件")
            resolver.openInputStream(temp)?.use { check(hash(it, cancel = cancel) == expected) } ?: error("无法核对输出文件")
            if (previous != null) {
                j.put("phase", "movingPrevious"); log()
                val rollback = DocumentsContract.renameDocument(resolver, previous, j.getString("rollbackName")) ?: error("提供器不支持安全替换")
                j.put("rollback", rollback.toString()); log()
            }
            j.put("phase", "completing"); log()
            val completed = DocumentsContract.renameDocument(resolver, temp, name) ?: error("提供器不支持安全完成")
            j.put("completed", completed.toString()).put("phase", "completed"); log()
            check(resolver.openInputStream(completed)?.use { hash(it,cancel=cancel) } == expected)
            check(prefs.edit().putString("output/$token", plan).putString("uri/$token", completed.toString()).commit())
            // Previous remains recoverable until Dart commits the new pointer
            // in SQLite. Recovery uses that pointer after a crash.
            return mapOf("file" to token, "name" to name, "bytes" to source.length(), "warning" to "")
        } catch (e: Exception) {
            runCatching { finishPublication(plan, null) }
            throw e
        }
    }
    private fun child(tree: Uri, name: String): Uri? {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        return resolver.query(children, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            while (cursor.moveToNext()) if (cursor.getString(1) == name) return@use DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(0))
            null
        }
    }
    private fun exists(uri: Uri): Boolean = runCatching { resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { it.moveToFirst() } == true }.getOrDefault(false)
    private fun finishPublication(plan: String, committed: String?) {
        val raw = prefs.getString("publication/$plan", null) ?: return
        val j = JSONObject(raw); val tree = authorizedTree(j.getString("folder"))
        val rollback = child(tree, j.getString("rollbackName"))
        val pending = child(tree, j.getString("pendingName"))
        val completing = j.getString("phase") in setOf("completing", "completed")
        val completed = if (completing) child(tree, j.getString("name")) else null
        val token = j.optString("token", j.optString("completed"))
        if (committed != null && token == committed) {
            checkNotNull(completed) { "未找到已保存的文件，保留上一份备份" }
            rollback?.let { check(DocumentsContract.deleteDocument(resolver, it)) }
            val previous = j.optString("previousToken")
            if (previous.isNotEmpty() && previous != token) check(prefs.edit().remove("output/$previous").remove("uri/$previous").remove("recovered/$previous").commit())
            check(prefs.edit().putString("output/$token", plan).putString("uri/$token", completed.toString()).commit())
        } else {
            if (completed != null && (rollback != null || j.getString("previous").isEmpty())) {
                check(DocumentsContract.deleteDocument(resolver, completed))
                prefs.edit().remove("output/$token").remove("uri/$token").commit()
            }
            if (rollback != null) {
                val restored = DocumentsContract.renameDocument(resolver, rollback, j.getString("name")) ?: error("上一份备份仍在目标目录，请恢复访问后重试")
                check(prefs.edit().putString("recovered/${j.getString("previousToken")}", restored.toString()).putString("output/${j.getString("previousToken")}", plan).commit())
            } else if (j.getString("previous").isNotEmpty()) check(exists(Uri.parse(j.getString("previous"))))
        }
        pending?.let { check(DocumentsContract.deleteDocument(resolver, it)) }
        check(prefs.edit().remove("publication/$plan").commit())
    }
    private fun restoreVideo(a: Map<*, *>): Map<String, Any> {
        val group = a["group"] as Map<*, *>; val parent = Uri.parse(group["directory"] as String)
        require(prefs.getString("restore/$parent", null) == group["token"])
        val source = staged(a["path"] as String); val cancel = File(a["cancel"] as String)
        val uri = DocumentsContract.createDocument(resolver, parent, "application/octet-stream", mediaName(a["name"] as String)) ?: error("无法写入影片")
        try {
            resolver.openOutputStream(uri, "w")?.use { output -> source.inputStream().use { check(hash(it, output, cancel) == a["sha256"]) } } ?: error("影片写入失败")
            resolver.openInputStream(uri)?.use { check(hash(it, cancel = cancel) == a["sha256"]) } ?: error("影片核对失败")
            return mapOf("file" to uri.toString(), "directory" to group["token"]!!, "name" to (a["name"] as String), "bytes" to source.length())
        } catch (e: Exception) { runCatching { DocumentsContract.deleteDocument(resolver, uri) }; throw e }
    }
    fun onResult(code: Int, resultCode: Int, data: Intent?): Boolean {
        if (code != 8050 && code != 8051) return false
        val request = pending ?: return true; pending = null
        val cancel = pendingCancel; pendingCancel = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) { request.second.success(null); return true }
        worker.execute {
            try {
                val value = if (code == 8050) {
                    resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    val tree = authorizedTree(uri.toString())
                    val name = resolver.query(document(tree), arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "备份目录"
                    mapOf("token" to tree.toString(), "name" to if(tree.authority=="com.android.externalstorage.documents") folderName(tree) else name)
                } else copyInput(uri, cancel)
                main.post { request.second.success(value) }
            } catch (_: Exception) { main.post { request.second.error("backup_selection", "无法读取文件或保存目录授权，请检查本机空间后重试", null) } }
        }
        return true
    }
    fun dispose() {
        sources.values.forEach { runCatching { it.delete() } }; sources.clear()
        held?.let { runCatching { it.third.release() }; runCatching { it.second.close() } }; held = null
        if (shizukuClient.isInitialized()) shizuku.dispose()
        (worker as? java.util.concurrent.ExecutorService)?.shutdown()
    }
}
