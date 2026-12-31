package io.github.jnext

import android.content.Context
import android.content.ComponentName
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.Environment
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.ParcelFileDescriptor
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import rikka.shizuku.Shizuku

/** Owns client permission, selected roots and the lifetime of a non-daemon UserService. */
class ShizukuMediaClient(private val context: Context, private val serviceTag: String = "local-media", private val interrupted: () -> Unit) {
    companion object { const val PREFIX = "shizuku:" }
    private val main = Handler(Looper.getMainLooper())
    private val prefs = context.getSharedPreferences("local-media-shizuku", 0)
    private val args = Shizuku.UserServiceArgs(ComponentName(context, ShizukuMediaService::class.java))
        .daemon(false).processNameSuffix(if (serviceTag == "local-media") "local_media" else "backup_media").tag(serviceTag).version(3)
    @Volatile private var remote: IShizukuMediaService? = null
    @Volatile private var initializedBinder: IBinder? = null
    @Volatile private var ready: CountDownLatch? = null
    @Volatile private var disposed = false
    private var bound = false
    private var pending: MethodChannel.Result? = null
    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            if (disposed) { runCatching { Shizuku.unbindUserService(args, this, true) }; return }
            remote = IShizukuMediaService.Stub.asInterface(binder)
            ready?.countDown()
        }
        override fun onServiceDisconnected(name: ComponentName) { disconnect() }
    }
    private val permission = Shizuku.OnRequestPermissionResultListener { code, granted ->
        if (code == 8032) {
            val result = pending
            pending = null
            if (granted == PackageManager.PERMISSION_GRANTED) result?.success(null)
            else result?.error("shizuku_denied", "未获得 Shizuku 授权，请在 Shizuku 中允许 JNext 后重试", null)
        }
    }
    private val died = Shizuku.OnBinderDeadListener { disconnect() }
    init {
        Shizuku.addRequestPermissionResultListener(permission)
        Shizuku.addBinderDeadListener(died)
    }
    private fun disconnect() {
        remote = null
        initializedBinder = null
        ready?.countDown()
        main.post {
            pending?.error("shizuku_stopped", "Shizuku 服务已停止，请启动后重试", null)
            pending = null
            if (!disposed) interrupted()
        }
    }
    fun status(): Map<String, Any> {
        val running = Shizuku.pingBinder()
        val authorized = running && runCatching { Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED }.getOrDefault(false)
        return mapOf("running" to running, "authorized" to authorized,
            "storage" to Environment.getExternalStorageDirectory().canonicalPath)
    }
    fun request(result: MethodChannel.Result) {
        if (!Shizuku.pingBinder()) { result.error("shizuku_stopped", "请先安装并启动 Shizuku，再返回重试", null); return }
        if (Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) { result.success(null); return }
        if (pending != null) { result.error("busy", "正在等待 Shizuku 授权", null); return }
        pending = result
        try { Shizuku.requestPermission(8032) }
        catch (_: Exception) { pending = null; result.error("shizuku_denied", "无法申请 Shizuku 授权，请打开 Shizuku 检查", null) }
    }
    private fun checkPermission() {
        check(!disposed && Shizuku.pingBinder()) { "Shizuku 服务已停止，请启动后重试" }
        check(Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) { "Shizuku 授权已撤回，请重新授权" }
    }
    @Synchronized private fun service(): IShizukuMediaService {
        checkPermission()
        var value = remote?.takeIf { it.asBinder().isBinderAlive }
        if (value == null) {
            val latch = CountDownLatch(1)
            ready = latch
            main.post {
                if (disposed) latch.countDown()
                else try { Shizuku.bindUserService(args, connection); bound = true }
                catch (_: Exception) { latch.countDown() }
            }
            val connected = latch.await(15, TimeUnit.SECONDS)
            ready = null
            check(connected) { "Shizuku 连接超时，请重试" }
            checkPermission()
            value = remote ?: error("无法连接 Shizuku 文件服务，请重试")
        }
        val api = value
        if (initializedBinder != api.asBinder()) {
            api.initialize(Environment.getExternalStorageDirectory().canonicalPath)
            for (path in prefs.getStringSet("roots", emptySet()).orEmpty()) {
                runCatching { api.authorizeRoot(path) }
            }
            initializedBinder = api.asBinder()
        }
        return api
    }
    fun folders(path: String, offset: Int): String = service().folders(path, offset)
    fun authorize(path: String): Map<String, String> {
        val canonical = service().authorizeRoot(path)
        val previous = prefs.getStringSet("roots", emptySet()).orEmpty()
        val roots = previous.toMutableSet().apply { add(canonical) }
        if (!prefs.edit().putStringSet("roots", roots).commit()) {
            if (canonical !in previous) remote?.forget(canonical)
            error("目录授权未保存，请检查存储空间后重试")
        }
        return mapOf("token" to PREFIX + canonical, "name" to File(canonical).name)
    }
    private fun root(token: String): String {
        require(token.startsWith(PREFIX))
        val root = token.removePrefix(PREFIX)
        check(prefs.getStringSet("roots", emptySet()).orEmpty().contains(root)) { "目录未授权，请重新添加 Shizuku 目录" }
        return root
    }
    fun scan(token: String): List<Map<String, Any>> {
        val root = root(token)
        val api = service()
        try {
            return scan(root, api)
        } catch (error: Exception) {
            // The client can stop mid-directory, e.g. at the aggregate entry limit.
            runCatching { api.endScan() }
            throw error
        }
    }
    private fun scan(root: String, api: IShizukuMediaService): List<Map<String, Any>> {
        val files = mutableListOf<Map<String, Any>>()
        val found = mutableSetOf<String>()
        val queue = java.util.ArrayDeque<String>().apply { add("") }
        val seen = mutableSetOf<String>()
        var count = 0
        while (!queue.isEmpty()) {
            checkPermission()
            val parent = queue.removeFirst()
            if (!seen.add(parent)) continue
            var offset = 0
            var snapshot: String? = null
            do {
                if (offset > 0) checkPermission()
                val page = JSONObject(api.entries(root, parent, offset))
                val current = page.getString("snapshot")
                check(snapshot == null || snapshot == current) { "扫描期间目录发生变化，请重新扫描" }
                snapshot = current
                count += page.getInt("visited")
                require(count <= 20000) { "目录过大，请选择更小的目录" }
                val items = page.getJSONArray("items")
                for (index in 0 until items.length()) {
                    val item = items.getJSONObject(index)
                    if (item.getBoolean("directory")) queue.add(item.getString("file"))
                    else if (found.add(item.getString("file"))) files.add(mapOf("file" to item.getString("file"), "name" to item.getString("name"),
                        "parent" to parent.substringAfterLast('/'), "bytes" to item.getLong("bytes"), "modified" to item.getLong("modified")))
                }
                val next = if (page.isNull("next")) null else page.getInt("next")
                require(next == null || next > offset)
                offset = next ?: -1
            } while (offset >= 0)
        }
        checkPermission()
        return files
    }
    fun open(token: String, relative: String): ParcelFileDescriptor = service().openVideo(root(token), relative)
    fun forget(token: String) {
        val path = token.removePrefix(PREFIX)
        val roots = prefs.getStringSet("roots", emptySet()).orEmpty().toMutableSet().apply { remove(path) }
        check(prefs.edit().putStringSet("roots", roots).commit()) { "目录授权未移除，请重试" }
        runCatching { remote?.forget(path) }
    }
    fun checkHealth() {
        if (remote != null && !canRead()) disconnect()
    }
    fun canRead(): Boolean = !disposed && Shizuku.pingBinder() &&
        runCatching { Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED }.getOrDefault(false)
    fun dispose() {
        disposed = true
        pending?.error("cancelled", "Shizuku 授权已中断", null)
        pending = null
        Shizuku.removeRequestPermissionResultListener(permission)
        Shizuku.removeBinderDeadListener(died)
        if (bound) runCatching { Shizuku.unbindUserService(args, connection, true) }
        remote = null
        initializedBinder = null
        ready?.countDown()
    }
}
