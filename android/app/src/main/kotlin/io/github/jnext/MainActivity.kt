package io.github.jnext

import android.Manifest
import android.app.UiModeManager
import android.content.ContentValues
import android.content.ComponentName
import android.content.res.Configuration
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Bundle
import android.graphics.RectF
import android.graphics.Rect
import android.view.ViewGroup
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import java.security.MessageDigest
import android.media.ExifInterface
import android.graphics.Matrix
import java.io.ByteArrayInputStream
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.ByteArrayOutputStream
import android.util.Base64

private fun validDownloadLink(link: String, magnetOnly: Boolean): Boolean {
    if (link.any { it.isWhitespace() || it.code < 32 || it.code == 127 }) return false
    return try {
        val uri = Uri.parse(link)
        if (link.startsWith("magnet:?", ignoreCase = true)) {
            // Opaque magnet URIs need a separate query parser.
            uri.authority == null && uri.path.isNullOrEmpty() && uri.fragment == null &&
                Uri.parse("https://magnet.invalid/?" + link.substringAfter('?')).getQueryParameters("xt").any {
                    Regex("urn:(btih:([a-f0-9]{40}|[a-z2-7]{32})|btmh:1220[a-f0-9]{64})", RegexOption.IGNORE_CASE).matches(it)
                }
        } else if (magnetOnly) false
        else if (link.startsWith("ed2k://", ignoreCase = true)) {
            Regex("ed2k://\\|file\\|[^|?#]+\\|[0-9]+\\|[a-f0-9]{32}\\|(?:h=[a-z2-7]{32}\\|)?/(?:\\|sources,[^|?#]+\\|/)?", RegexOption.IGNORE_CASE).matches(link)
        } else if (link.length <= 65536 && Regex("thunder://[a-z0-9+/_=-]+", RegexOption.IGNORE_CASE).matches(link)) {
            val bytes = Base64.decode(link.substringAfter("://").replace('-', '+').replace('_', '/'), Base64.DEFAULT)
            val decoded = Charsets.UTF_8.newDecoder().onMalformedInput(java.nio.charset.CodingErrorAction.REPORT)
                .decode(java.nio.ByteBuffer.wrap(bytes)).toString()
            if (!decoded.startsWith("AA") || !decoded.endsWith("ZZ")) false
            else {
                val target = decoded.substring(2, decoded.length - 2)
                val inner = Uri.parse(target)
                !target.any { it.isWhitespace() || it.code < 32 || it.code == 127 } &&
                    inner.scheme?.lowercase() in listOf("http", "https", "ftp") && !inner.host.isNullOrEmpty() && inner.fragment == null
            }
        } else false
    } catch (_: Exception) { false }
}

class MainActivity : AudioServiceActivity() {
    companion object {
        private var sharedLocalMedia: LocalMediaDocuments? = null
        private var sharedBackupDocuments: BackupDocuments? = null
        private var mediaEngine: FlutterEngine? = null
        private var launchReadyEngine: FlutterEngine? = null
    }
    private val writer by lazy { Executors.newSingleThreadExecutor() }
    private val zipDocuments by lazy { ZipDocuments(this, writer) }
    private val backupDocuments by lazy {
        (sharedBackupDocuments ?: BackupDocuments(applicationContext, Executors.newSingleThreadExecutor(), this).also { sharedBackupDocuments = it }).also { it.attach(this) }
    }
    private val localMedia by lazy {
        (sharedLocalMedia ?: LocalMediaDocuments(this, writer).also { sharedLocalMedia = it }).also { it.attach(this) }
    }
    private var actionsChannel: MethodChannel? = null
    private var pendingSave: Pair<ByteArray, MethodChannel.Result>? = null
    private var pendingPicker: MethodChannel.Result? = null
    private var activityVisible = false
    private var launchTransition: LaunchTransitionView? = null
    private var launchContentReady = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (launchContentReady) {
            if (Build.VERSION.SDK_INT >= 31) splashScreen.setOnExitAnimationListener { it.remove() }
            return
        }
        if (Build.VERSION.SDK_INT >= 31) {
            splashScreen.setOnExitAnimationListener { screen ->
                if (!activityVisible) {
                    screen.remove()
                    return@setOnExitAnimationListener
                }
                val icon = screen.iconView
                val root = window.decorView as ViewGroup
                val bounds = Rect()
                val origin = IntArray(2)
                root.getLocationOnScreen(origin)
                val frame = if (icon != null && icon.getGlobalVisibleRect(bounds))
                    RectF((bounds.left - origin[0]).toFloat(), (bounds.top - origin[1]).toFloat(),
                        (bounds.right - origin[0]).toFloat(), (bounds.bottom - origin[1]).toFloat()) else null
                val transition = LaunchTransitionView(this, frame, root.width, root.height)
                launchTransition = transition
                root.addView(transition, ViewGroup.LayoutParams(-1, -1))
                screen.remove()
                playLaunchTransition(transition)
            }
        } else {
            val transition = LaunchTransitionView(this)
            launchTransition = transition
            (window.decorView as ViewGroup).addView(transition, ViewGroup.LayoutParams(-1, -1))
        }
    }

    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()
        if (Build.VERSION.SDK_INT < 31) {
            launchTransition?.let { transition ->
                playLaunchTransition(transition)
            }
        }
    }

    private fun playLaunchTransition(transition: LaunchTransitionView) {
        transition.start {
            launchTransition = null
            (transition.parent as? ViewGroup)?.removeView(transition)
        }
        if (launchContentReady) transition.contentReady()
    }

    override fun onStart() {
        super.onStart()
        activityVisible = true
        localMedia.onResume()
    }

    override fun onStop() {
        finishLaunchTransition()
        super.onStop()
        activityVisible = false
        syncLauncherIcon()
    }

    override fun onPause() {
        finishLaunchTransition()
        super.onPause()
    }

    override fun onDestroy() {
        localMedia.detach(this)
        backupDocuments.detach(this)
        actionsChannel?.setMethodCallHandler(null)
        finishLaunchTransition()
        super.onDestroy()
    }

    private fun finishLaunchTransition() {
        val transition = launchTransition ?: return
        launchTransition = null
        transition.finish()
        (transition.parent as? ViewGroup)?.removeView(transition)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (!activityVisible) syncLauncherIcon()
    }

    private fun syncLauncherIcon() {
        val theme = getSharedPreferences("appearance", MODE_PRIVATE).getString("theme", "system")
        val dark = when (theme) {
            "dark" -> true
            "light" -> false
            else -> when (getSystemService(UiModeManager::class.java).nightMode) {
                UiModeManager.MODE_NIGHT_YES -> true
                UiModeManager.MODE_NIGHT_NO -> false
                else -> resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
            }
        }
        val lightEntry = ComponentName(this, "$packageName.LauncherLight")
        val darkEntry = ComponentName(this, "$packageName.LauncherDark")
        try {
            val lightState = packageManager.getComponentEnabledSetting(lightEntry)
            val darkState = packageManager.getComponentEnabledSetting(darkEntry)
            val lightEnabled = lightState == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT ||
                lightState == PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            val darkEnabled = darkState == PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            if (lightEnabled == !dark && darkEnabled == dark) return
            val enable = if (dark) darkEntry else lightEntry
            val disable = if (dark) lightEntry else darkEntry
            if (Build.VERSION.SDK_INT >= 33) {
                packageManager.setComponentEnabledSettings(listOf(
                    PackageManager.ComponentEnabledSetting(enable, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP),
                    PackageManager.ComponentEnabledSetting(disable, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP),
                ))
            } else {
                // Keep a launchable entry throughout the older platform's two-step update.
                packageManager.setComponentEnabledSetting(enable, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
                packageManager.setComponentEnabledSetting(disable, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
            }
        } catch (error: Exception) {
            android.util.Log.w("JNext", "Cannot synchronize launcher icon", error)
        }
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        launchContentReady = launchReadyEngine === engine
        if (mediaEngine !== engine) {
            mediaEngine = engine
            engine.addEngineLifecycleListener(object : FlutterEngine.EngineLifecycleListener {
                override fun onPreEngineRestart() { launchReadyEngine = null }
                override fun onEngineWillDestroy() {
                    sharedLocalMedia?.dispose()
                    sharedLocalMedia = null
                    sharedBackupDocuments?.dispose()
                    sharedBackupDocuments = null
                    mediaEngine = null
                    launchReadyEngine = null
                }
            })
        }
        val mediaChannel = MethodChannel(engine.dartExecutor.binaryMessenger, "io.github.jnext/local-media")
        MethodChannel(engine.dartExecutor.binaryMessenger, "io.github.jnext/backup")
            .setMethodCallHandler { call, result -> backupDocuments.handle(call, result) }
        val documents = localMedia
        documents.attach(mediaChannel)
        mediaChannel.setMethodCallHandler { call, result -> documents.handle(call, result) }
        val actionChannel = MethodChannel(engine.dartExecutor.binaryMessenger, "io.github.jnext/actions")
        actionsChannel = actionChannel
        actionChannel.setMethodCallHandler { call, result ->
                if (zipDocuments.handle(call, result)) return@setMethodCallHandler
                when (call.method) {
                    "launchReady" -> {
                        launchReadyEngine = engine
                        launchContentReady = true
                        launchTransition?.contentReady()
                        result.success(null)
                    }
                    "syncTheme" -> {
                        val mode = when (call.arguments) {
                            "light" -> UiModeManager.MODE_NIGHT_NO
                            "dark" -> UiModeManager.MODE_NIGHT_YES
                            "system" -> UiModeManager.MODE_NIGHT_AUTO
                            else -> null
                        }
                        if (mode == null) {
                            result.error("invalid_theme", "Invalid theme mode", null)
                        } else try {
                            getSharedPreferences("appearance", MODE_PRIVATE).edit()
                                .putString("theme", call.arguments as String).apply()
                            if (Build.VERSION.SDK_INT >= 31) {
                                // AUTO clears the app override; the system then supplies night mode.
                                getSystemService(UiModeManager::class.java).setApplicationNightMode(mode)
                            }
                            result.success(null)
                        } catch (_: Exception) {
                            result.error("theme_failed", "Cannot synchronize launch theme", null)
                        }
                    }
                    "imageDirectory" -> result.success(File(filesDir, "saved-images").apply { mkdirs() }.absolutePath)
                    "cacheDirectory" -> result.success(File(cacheDir, "jnext-content").apply { mkdirs() }.absolutePath)
                    "updateDirectory" -> result.success(File(cacheDir, "jnext-updates").apply { mkdirs() }.absolutePath)
                    "verifyApk" -> {
                        val args = call.arguments as? Map<*, *>
                        writer.execute {
                            try {
                                val file = updateFile(args?.get("path") as? String ?: "")
                                val expected = args?.get("sha256") as? String
                                if (!expected.isNullOrEmpty()) {
                                    require(Regex("[a-fA-F0-9]{64}").matches(expected))
                                    val digest = MessageDigest.getInstance("SHA-256")
                                    file.inputStream().use { input -> val buffer = ByteArray(65536); while(true) { val n=input.read(buffer); if(n<0) break; digest.update(buffer,0,n) } }
                                    require(digest.digest().joinToString("") { "%02x".format(it) }.equals(expected, true))
                                }
                                validateApk(file, args?.get("requireNewer") != false)
                                runOnUiThread { result.success(null) }
                            } catch (_: Exception) { runOnUiThread { result.error("invalid_apk", "APK verification failed", null) } }
                        }
                    }
                    "installApk" -> {
                        try {
                            val file=updateFile(call.arguments as? String ?: "")
                            validateApk(file, true)
                            if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                                startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                                result.success(false)
                            } else {
                                val uri=FileProvider.getUriForFile(this, "$packageName.updates", file)
                                startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri,"application/vnd.android.package-archive").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                                result.success(true)
                            }
                        } catch (_: Exception) { result.error("install_failed", "Cannot open APK installer", null) }
                    }
                    "pickImage" -> {
                        if (pendingPicker != null) result.error("busy", "Image selection is already open", null)
                        else try {
                            pendingPicker = result
                            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                type = "image/*"
                                addCategory(Intent.CATEGORY_OPENABLE)
                            }, 8002)
                        } catch (_: Exception) { pendingPicker = null; result.error("picker_failed", "Cannot open image selection", null) }
                    }
                    "avatarVariants" -> {
                        val bytes = call.arguments as? ByteArray
                        if (bytes == null || bytes.isEmpty() || bytes.size > 16 * 1024 * 1024) result.error("invalid_image", "Invalid image", null)
                        else writer.execute {
                            try {
                                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                                var sample = 1
                                while (bounds.outWidth / sample > 2048 || bounds.outHeight / sample > 2048) sample *= 2
                                var bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample }) ?: error("Invalid image")
                                val orientation = try { ExifInterface(ByteArrayInputStream(bytes)).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL) } catch (_: Exception) { ExifInterface.ORIENTATION_NORMAL }
                                val matrix=Matrix()
                                when(orientation) {
                                    ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f,1f)
                                    ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
                                    ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.setScale(1f,-1f)
                                    ExifInterface.ORIENTATION_TRANSPOSE -> {matrix.setRotate(90f);matrix.postScale(-1f,1f)}
                                    ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
                                    ExifInterface.ORIENTATION_TRANSVERSE -> {matrix.setRotate(270f);matrix.postScale(-1f,1f)}
                                    ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(270f)
                                }
                                if(!matrix.isIdentity) { val rotated=Bitmap.createBitmap(bitmap,0,0,bitmap.width,bitmap.height,matrix,true);if(rotated !== bitmap)bitmap.recycle();bitmap=rotated }
                                val side = minOf(bitmap.width, bitmap.height)
                                val crop = Bitmap.createBitmap(bitmap, (bitmap.width-side)/2, (bitmap.height-side)/2, side, side)
                                val converted = listOf(200, 120, 48).mapIndexed { index, size ->
                                    val scaled = Bitmap.createScaledBitmap(crop, size, size, true)
                                    val stream = ByteArrayOutputStream()
                                    scaled.compress(Bitmap.CompressFormat.JPEG, 90, stream)
                                    if (scaled !== crop) scaled.recycle()
                                    "avatar${index+1}" to stream.toByteArray()
                                }.toMap()
                                if (crop !== bitmap) crop.recycle()
                                bitmap.recycle()
                                runOnUiThread { result.success(converted) }
                            } catch (_: Exception) { runOnUiThread { result.error("invalid_image", "Cannot prepare image", null) } }
                        }
                    }
                    "systemInfo" -> {
                        @Suppress("DEPRECATION")
                        val info = packageManager.getPackageInfo(packageName, 0)
                        @Suppress("DEPRECATION")
                        val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
                        result.success(mapOf("version" to "${info.versionName}+$code", "system" to "Android ${Build.VERSION.RELEASE} / API ${Build.VERSION.SDK_INT}", "device" to "${Build.MANUFACTURER} ${Build.MODEL}"))
                    }
                    "cacheBytes", "clearCache" -> {
                        // Only these owned, regenerable caches may be removed. Never touch files/databases.
                        val clear = call.method == "clearCache"
                        writer.execute {
                            try {
                                val folders = listOf(File(cacheDir, "jnext-images"), File(cacheDir, "jnext-temp"), File(cacheDir, "jnext-updates"))
                                val bytes = folders.sumOf { folder -> if(folder.exists()) folder.walkTopDown().filter { it.isFile }.sumOf { it.length() } else 0L }
                                if(clear) folders.forEach { if(it.exists() && !it.deleteRecursively()) error("Cache removal incomplete") }
                                runOnUiThread { if(clear) result.success(null) else result.success(bytes) }
                            } catch (_: Exception) { runOnUiThread { result.error("cache_failed", "Cannot manage cache", null) } }
                        }
                    }
                    "openExternal" -> {
                        val uri = Uri.parse(call.arguments as? String ?: "")
                        if (uri.scheme !in listOf("https", "http") || uri.host.isNullOrEmpty()) {
                            result.error("invalid_url", "Invalid web URL", null)
                        } else try {
                            startActivity(Intent(Intent.ACTION_VIEW, uri))
                            result.success(null)
                        } catch (_: Exception) {
                            result.error("no_browser", "Cannot open system browser", null)
                        }
                    }
                    "openMagnet", "openDownloadLink" -> {
                        val link = call.arguments as? String ?: ""
                        val uri = Uri.parse(link).normalizeScheme()
                        val valid = validDownloadLink(link, call.method == "openMagnet")
                        if (!valid) {
                            result.error(if (call.method == "openMagnet") "invalid_magnet" else "invalid_link", "Invalid download link", null)
                        } else try {
                            val intent = Intent(Intent.ACTION_VIEW, uri)
                            @Suppress("DEPRECATION")
                            val handlers = packageManager.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
                            if (handlers.isEmpty()) {
                                result.error("no_handler", "No application can open download links", null)
                            } else {
                                startActivity(Intent.createChooser(intent, "选择下载工具或其他应用"))
                                // Presenting a chooser does not mean a download started. Cancellation is silent.
                                result.success(null)
                            }
                        } catch (_: ActivityNotFoundException) {
                            result.error("no_handler", "No application can open download links", null)
                        } catch (_: Exception) {
                            result.error("launch_failed", "Could not open application chooser", null)
                        }
                    }
                    "saveImage" -> {
                        val bytes = call.arguments as? ByteArray
                        if (bytes == null || bytes.isEmpty() || bytes.size > 16 * 1024 * 1024) {
                            result.error("invalid_image", "Invalid image", null)
                        } else if (pendingSave != null) {
                            result.error("busy", "Another permission request is pending", null)
                        } else if (Build.VERSION.SDK_INT <= 28 &&
                            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
                            pendingSave = bytes to result
                            requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), 8001)
                        } else save(bytes, result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun updateFile(path: String): File {
        val root=File(cacheDir,"jnext-updates").canonicalFile
        val file=File(path).canonicalFile
        require(file.parentFile == root && file.isFile && file.length() > 0 && file.length() <= 512L*1024*1024)
        return file
    }
    @Suppress("DEPRECATION")
    private fun validateApk(file: File, requireNewer: Boolean) {
        val candidate=packageManager.getPackageArchiveInfo(file.absolutePath,PackageManager.GET_SIGNATURES) ?: error("Invalid APK")
        val installed=packageManager.getPackageInfo(packageName,PackageManager.GET_SIGNATURES)
        require(candidate.packageName == packageName)
        val signatures=candidate.signatures ?: error("Unsigned APK")
        val current=installed.signatures ?: error("Missing installed signature")
        require(signatures.isNotEmpty() && signatures.toSet() == current.toSet())
        val code=if(Build.VERSION.SDK_INT>=28) candidate.longVersionCode else candidate.versionCode.toLong()
        val own=if(Build.VERSION.SDK_INT>=28) installed.longVersionCode else installed.versionCode.toLong()
        require(!requireNewer || code > own)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (localMedia.onResult(requestCode, resultCode, data)) return
        if (zipDocuments.onResult(requestCode, resultCode, data)) return
        if (backupDocuments.onResult(requestCode, resultCode, data)) return
        if (requestCode != 8002) return
        val result = pendingPicker ?: return
        pendingPicker = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) { result.success(null); return }
        writer.execute {
            try {
                val mime = contentResolver.getType(uri) ?: ""
                if (!mime.startsWith("image/")) error("Invalid image")
                val bytes = contentResolver.openInputStream(uri)?.use { stream ->
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(32 * 1024)
                    var read = stream.read(buffer)
                    while (read >= 0) {
                        output.write(buffer, 0, read)
                        if (output.size() > 16 * 1024 * 1024) error("Image too large")
                        read = stream.read(buffer)
                    }
                    output.toByteArray()
                } ?: error("Cannot read image")
                runOnUiThread { result.success(bytes) }
            } catch (_: Exception) { runOnUiThread { result.error("image_failed", "Cannot read image or image exceeds 16 MB", null) } }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != 8001) return
        val request = pendingSave ?: return
        pendingSave = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) save(request.first, request.second)
        else request.second.error("permission_denied", "Photo saving permission denied", null)
    }

    private fun save(bytes: ByteArray, result: MethodChannel.Result) {
        writer.execute {
            var inserted: Uri? = null
            try {
                val format = when {
                    bytes.size >= 8 && bytes.take(8).map { it.toInt() and 255 } == listOf(137,80,78,71,13,10,26,10) -> "png" to "image/png"
                    bytes.size >= 3 && bytes.take(3).map { it.toInt() and 255 } == listOf(255,216,255) -> "jpg" to "image/jpeg"
                    bytes.size >= 6 && String(bytes,0,6,Charsets.US_ASCII) in listOf("GIF87a","GIF89a") -> "gif" to "image/gif"
                    bytes.size >= 12 && String(bytes,0,4,Charsets.US_ASCII) == "RIFF" && String(bytes,8,4,Charsets.US_ASCII) == "WEBP" -> "webp" to "image/webp"
                    bytes.size >= 2 && bytes[0] == 66.toByte() && bytes[1] == 77.toByte() -> "bmp" to "image/bmp"
                    else -> error("Unsupported image format")
                }
                val name = "JNext-${System.currentTimeMillis()}.${format.first}"
                if (Build.VERSION.SDK_INT >= 29) {
                    val values = ContentValues().apply {
                        put(MediaStore.Images.Media.DISPLAY_NAME, name)
                        put(MediaStore.Images.Media.MIME_TYPE, format.second)
                        put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/JNext")
                        put(MediaStore.Images.Media.IS_PENDING, 1)
                    }
                    val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                        ?: error("Cannot create image")
                    inserted = uri
                    val stream = contentResolver.openOutputStream(uri) ?: error("Cannot write image")
                    stream.use { it.write(bytes) }
                    contentResolver.update(uri, ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }, null, null)
                } else {
                    @Suppress("DEPRECATION")
                    val folder = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "JNext")
                    if (!folder.exists() && !folder.mkdirs()) error("Cannot create directory")
                    val file = File(folder, name)
                    try { file.writeBytes(bytes) } catch (error: Exception) { file.delete(); throw error }
                    MediaScannerConnection.scanFile(this, arrayOf(file.absolutePath), arrayOf(format.second), null)
                }
                runOnUiThread { result.success(null) }
            } catch (_: Exception) {
                inserted?.let { contentResolver.delete(it, null, null) }
                runOnUiThread { result.error("save_failed", "Image could not be saved", null) }
            }
        }
    }
}
