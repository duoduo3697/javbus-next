package io.github.jnext

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.PersistableBundle
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** System-scheduled, bounded execution; expiry cancels rather than publishing
 * a partial archive. No polling, network requests, or stored login is needed. */
class BackupJobService : JobService() {
    companion object {
        fun schedule(context: Context, plans: List<*>) {
            require(plans.size <= 20)
            val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler
            val component = ComponentName(context, BackupJobService::class.java)
            val wanted = mutableSetOf<Int>()
            for (raw in plans) {
                val p = raw as Map<*, *>; val name = p["id"] as String
                val id = 100000 + (name.hashCode() and 0x3fffffff)
                require(wanted.add(id))
                val extras = PersistableBundle().apply { putString("plan", name) }
                val job = JobInfo.Builder(id, component)
                    .setExtras(extras)
                    .setMinimumLatency(((p["at"] as Number).toLong() - System.currentTimeMillis()).coerceAtLeast(1000L))
                    .setRequiresCharging(p["charging"] == true)
                    .setPersisted(true)
                    .setBackoffCriteria(30 * 60 * 1000L, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
                    .build()
                check(scheduler.schedule(job) == JobScheduler.RESULT_SUCCESS)
            }
            scheduler.allPendingJobs.filter { it.service == component && it.id !in wanted }.forEach { scheduler.cancel(it.id) }
        }
    }
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var documents: BackupDocuments? = null
    private var params: JobParameters? = null
    private var schedules: List<*>? = null
    private var stopped = false
    private var generation = 0
    private val main = Handler(Looper.getMainLooper())
    override fun onStartJob(value: JobParameters): Boolean {
        if (engine != null) { main.post { jobFinished(value, true) }; return true }
        stopped = false
        generation++
        params = value
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(this); loader.ensureInitializationComplete(this, null)
            val flutter = FlutterEngine(this)
            engine = flutter
            val io = BackupDocuments(this, Executors.newSingleThreadExecutor())
            documents = io
            val bridge = MethodChannel(flutter.dartExecutor.binaryMessenger, "io.github.jnext/backup")
            channel = bridge
            bridge.setMethodCallHandler { call, result ->
                when (call.method) {
                    "backgroundRequest" -> result.success(value.extras.getString("plan"))
                    "backgroundComplete" -> {
                        result.success(null)
                        main.post { finish(false) }
                    }
                    "schedule" -> { if (!stopped) schedules = (call.arguments as Map<*, *>)["plans"] as List<*>; result.success(null) }
                    else -> io.handle(call, result)
                }
            }
            flutter.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "package:jnext/features/backup/backup_background.dart", "backupBackgroundMain"))
            return true
        } catch (_: Exception) { finish(true); return false }
    }
    private fun finish(retry: Boolean) {
        val p = params; params = null
        documents?.dispose(); documents = null
        channel?.setMethodCallHandler(null); channel = null
        engine?.destroy(); engine = null
        if (p != null) jobFinished(p, retry)
        schedules?.let { runCatching { schedule(this, it) } }; schedules = null
    }
    override fun onStopJob(value: JobParameters): Boolean {
        if (params?.jobId != value.jobId) return true
        stopped = true
        schedules = null
        params = null
        val stoppedGeneration = generation
        getSharedPreferences("jnext-backup-documents", 0).edit()
            .putString("interruptedPlan", value.extras.getString("plan"))
            .putLong("interruptedAt", System.currentTimeMillis()).commit()
        channel?.invokeMethod("cancelBackup", null)
        main.postDelayed({ if (stopped && generation == stoppedGeneration && engine != null) finish(false) }, 5000)
        return true
    }
    override fun onDestroy() { finish(false); super.onDestroy() }
}
