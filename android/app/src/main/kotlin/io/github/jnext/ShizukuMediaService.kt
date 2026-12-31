package io.github.jnext

import android.os.ParcelFileDescriptor
import androidx.annotation.Keep
import java.io.File
import org.json.JSONArray
import org.json.JSONObject

/** Uses the documented Shizuku UserService API, not a shell command interface. */
@Keep
class ShizukuMediaService : IShizukuMediaService.Stub() {
    private lateinit var paths: LocalMediaPaths
    private var storage: String? = null
    private val roots = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
    private var pending: LocalMediaScan? = null
    private val extensions = LocalMediaPaths.MEDIA_EXTENSIONS

    override fun destroy() { kotlin.system.exitProcess(0) }
    @Synchronized override fun initialize(path: String) {
        // Framework storage APIs require app attribution, which a shell UserService does not have.
        require(Regex("/storage/emulated/[0-9]+").matches(path) && File(path).canonicalPath == path)
        require(storage == null || storage == path)
        paths = LocalMediaPaths(path)
        storage = path
    }
    override fun authorizeRoot(path: String): String {
        val root = paths.root(path)
        check(root.listFiles() != null) { "目录不可读" }
        roots.add(root.path)
        return root.path
    }
    @Synchronized override fun forget(root: String) {
        roots.remove(root)
        pending = null
    }
    @Synchronized override fun endScan() { pending = null }
    private fun root(path: String): File {
        check(roots.contains(path)) { "目录未授权" }
        return paths.root(path).also { require(it.path == path) { "目录路径已改变，请重新授权" } }
    }
    override fun folders(path: String, offset: Int): String {
        val parent = paths.browse(path)
        return page(parent, offset, null, LocalMediaScan(parent, parent))
    }
    @Synchronized override fun entries(root: String, relative: String, offset: Int): String {
        val cursor = pending
        pending = null
        val selected = root(root)
        val parent = paths.child(selected, relative)
        val scan = if (offset == 0) LocalMediaScan(selected, parent) else {
            checkNotNull(cursor) { "目录扫描已中断，请重新扫描" }
            cursor.resume(selected, parent, offset)
            cursor
        }
        return page(parent, offset, selected, scan)
    }
    private fun page(parent: File, offset: Int, root: File?, scan: LocalMediaScan): String {
        require(offset in 0..scan.size())
        val values = JSONArray()
        var next = offset
        var length = 0
        while (next < scan.size() && values.length() < 64 && length < 160000) {
            val original = File(parent, scan.name(next++))
            val file = if (root == null) {
                // Browsing must not follow a symlink outside shared storage.
                try { paths.browse(original.path) } catch (_: Exception) { continue }
            } else paths.child(root, original.relativeTo(root).path)
            val directory = file.isDirectory
            if (root == null && !directory) continue
            if (!directory && file.extension.lowercase() !in extensions) continue
            if (!directory && !file.isFile) continue
            val bytes = if (directory) 0L else file.length()
            if (!directory && bytes == 0L) continue
            val item = JSONObject().put("name", original.name).put("directory", directory)
                .put("file", if (root == null) file.path else file.relativeTo(root).path)
                .put("bytes", bytes).put("modified", file.lastModified())
            length += item.toString().length
            values.put(item)
        }
        if (root != null && scan.finishPage(next)) pending = scan
        return JSONObject().put("items", values).put("visited", next - offset)
            .put("snapshot", scan.snapshot())
            .put("next", if (next < scan.size()) next else JSONObject.NULL).toString()
    }
    override fun openVideo(root: String, relative: String): ParcelFileDescriptor {
        val selected = root(root)
        val file = paths.child(selected, relative)
        require(file != selected && file.isFile && file.extension.lowercase() in extensions)
        val descriptor = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        try {
            require(File("/proc/self/fd/${descriptor.fd}").canonicalPath.startsWith(selected.path + File.separator))
            return descriptor
        } catch (e: Exception) { descriptor.close(); throw e }
    }
}
