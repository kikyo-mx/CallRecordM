package dev.kikyo.callclean

import android.app.job.JobParameters
import android.app.job.JobService
import android.os.Handler
import android.os.Looper

class CleanupJob : JobService() {
    @Volatile private var running: JobParameters? = null

    override fun onStartJob(params: JobParameters): Boolean {
        running = params
        val revision = Tasks.revision.get()
        Tasks.queue.execute {
            val library = Library(applicationContext)
            runCatching {
                if (revision == Tasks.revision.get()) {
                    library.scheduleTomorrow(params.jobId)
                    library.clean(null) { running !== params || revision != Tasks.revision.get() }
                }
            }.onFailure {
                if (revision == Tasks.revision.get()) runCatching { library.setEnabled(false) }
            }
            Handler(Looper.getMainLooper()).post {
                if (running === params) {
                    running = null
                    jobFinished(params, false)
                }
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        if (running === params) running = null
        return false
    }
}

class ClockReceiver : android.content.BroadcastReceiver() {
    override fun onReceive(context: android.content.Context, intent: android.content.Intent) {
        val result = goAsync()
        val finished = java.util.concurrent.atomic.AtomicBoolean()
        val finish = Runnable { if (finished.compareAndSet(false, true)) result.finish() }
        Handler(Looper.getMainLooper()).postDelayed(finish, 9000)
        Tasks.queue.execute {
            try {
                runCatching { Library(context.applicationContext).resetClock() }
            } finally {
                finish.run()
            }
        }
    }
}
