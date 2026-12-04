package io.github.jnext

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executor

/** ZIP input/output is limited to explicit SAF selections and our private staging root. */
class ZipDocuments(private val activity: Activity, private val writer: Executor) {
    private val root by lazy {
        File(activity.cacheDir, "jnext-temp/zip").apply {
            mkdirs()
            listFiles()?.forEach { it.deleteRecursively() }
        }.canonicalFile
    }
    private var pending: Pair<Int, MethodChannel.Result>? = null

    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "zipDirectory" -> result.success(root.absolutePath)
            "pickZip", "pickZipFolder" -> {
                if (pending != null) {
                    result.error("busy", "Another file selection is open", null)
                    return true
                }
                val code = if (call.method == "pickZip") 8010 else 8011
                val intent = if (code == 8010) Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    type = "*/*"
                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/zip", "application/x-zip-compressed", "application/octet-stream"))
                    addCategory(Intent.CATEGORY_OPENABLE)
                } else Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                try {
                    pending = code to result
                    activity.startActivityForResult(intent, code)
                } catch (_: Exception) {
                    pending = null
                    result.error("picker_failed", "Cannot open file selection", null)
                }
            }
            "exportZip" -> {
                val args = call.arguments as? Map<*, *>
                writer.execute {
                    var created: Uri? = null
                    try {
                        val source = File(args?.get("path") as? String ?: "").canonicalFile
                        require(source.parentFile == root && source.name.startsWith("output-") && source.isDirectory)
                        val files = source.walkTopDown().drop(1).toList()
                        require(files.size <= 4096)
                        var total = 0L
                        files.forEach {
                            require(it.canonicalPath == it.absolutePath && (it.isFile || it.isDirectory))
                            if (it.isFile) total += it.length()
                        }
                        require(total <= 64L * 1024 * 1024)
                        val tree = Uri.parse(args?.get("folder") as? String ?: "")
                        require(tree.scheme == "content" && DocumentsContract.isTreeUri(tree))
                        val parent = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
                        val requested = (args?.get("name") as? String ?: "解压文件").removeSuffix(".zip")
                            .replace(Regex("[\\\\/:\\p{Cntrl}]"), "_").take(80).ifBlank { "解压文件" }
                        val name = availableName(tree, parent, requested)
                        val base = DocumentsContract.createDocument(activity.contentResolver, parent,
                            DocumentsContract.Document.MIME_TYPE_DIR, name) ?: error("Cannot create output folder")
                        created = base
                        val dirs = mutableMapOf("" to base)
                        fun directory(relative: String): Uri {
                            dirs[relative]?.let { return it }
                            val owner = directory(relative.substringBeforeLast('/', ""))
                            val uri = DocumentsContract.createDocument(activity.contentResolver, owner,
                                DocumentsContract.Document.MIME_TYPE_DIR, relative.substringAfterLast('/'))
                                ?: error("Cannot create directory")
                            dirs[relative] = uri
                            return uri
                        }
                        for (file in files) {
                            val relative = file.relativeTo(source).invariantSeparatorsPath
                            if (file.isDirectory) { directory(relative); continue }
                            val owner = directory(relative.substringBeforeLast('/', ""))
                            val uri = DocumentsContract.createDocument(activity.contentResolver, owner,
                                "application/octet-stream", file.name) ?: error("Cannot create file")
                            activity.contentResolver.openOutputStream(uri, "w")?.use { output ->
                                file.inputStream().use { input -> input.copyTo(output, 32768) }
                            } ?: error("Cannot write file")
                        }
                        activity.runOnUiThread { result.success(name) }
                    } catch (_: Exception) {
                        val cleaned = try {
                            created?.let { DocumentsContract.deleteDocument(activity.contentResolver, it) } ?: true
                        } catch (_: Exception) { false }
                        activity.runOnUiThread {
                            result.error(if (cleaned) "export_failed" else "export_partial",
                                if (cleaned) "Cannot export files" else "Some files remain in the selected folder", null)
                        }
                    }
                }
            }
            else -> return false
        }
        return true
    }

    private fun availableName(tree: Uri, parent: Uri, base: String): String {
        val names = mutableSetOf<String>()
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getDocumentId(parent))
        activity.contentResolver.query(children, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)
            ?.use { cursor -> while (cursor.moveToNext()) names.add(cursor.getString(0)) }
            ?: error("Cannot inspect destination")
        if (base !in names) return base
        for (i in 2..10000) if ("$base ($i)" !in names) return "$base ($i)"
        error("Too many names")
    }

    fun onResult(code: Int, resultCode: Int, data: Intent?): Boolean {
        if (code != 8010 && code != 8011) return false
        val request = pending ?: return true
        if (request.first != code) return true
        pending = null
        val result = request.second
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) { result.success(null); return true }
        if (code == 8011) { result.success(uri.toString()); return true }
        writer.execute {
            var file: File? = null
            try {
                val name = activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "archive.zip"
                require(name.lowercase().endsWith(".zip"))
                val target = File.createTempFile("input-", ".zip", root)
                file = target
                var total = 0
                activity.contentResolver.openInputStream(uri)?.use { input ->
                    target.outputStream().use { output ->
                        val buffer = ByteArray(32768)
                        while (true) {
                            val n = input.read(buffer)
                            if (n < 0) break
                            total += n
                            require(total <= 32 * 1024 * 1024)
                            output.write(buffer, 0, n)
                        }
                    }
                } ?: error("Cannot open ZIP")
                require(total > 0)
                val path = target.absolutePath
                activity.runOnUiThread { result.success(mapOf("path" to path, "name" to name)) }
            } catch (_: Exception) {
                file?.delete()
                activity.runOnUiThread { result.error("zip_read_failed", "Cannot read ZIP or file exceeds 32 MB", null) }
            }
        }
        return true
    }
}
