package com.essiarab.enigmals.place

import android.app.ActivityManager
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.PersistableBundle
import android.util.Log
import kotlin.concurrent.thread

/**
 * A wake of the closed app as one short job (docs/design/away-places.md 6): an FCM message leaves about ten seconds, and
 * a fix and a post may take longer. Expedited where Android has it (12 on), so that somebody who asked waits seconds;
 * no foreground service, nothing repeated, nothing left running.
 */
class PlaceWork : JobService() {
    @Volatile
    private var running: Thread? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val why = if (params.extras.getString(WHY) == PlaceWhy.BEAT.wire) PlaceWhy.BEAT else PlaceWhy.ASK
        running = thread(name = "enigmals-place") {
            try {
                val done = EnigmalsPlace.give(applicationContext, why, params.extras.getInt(LATE) == 1)
                Log.i(TAG, "place: $done")
            } catch (e: InterruptedException) {
                Log.i(TAG, "place: stopped by the system")
            } catch (e: Exception) {
                // A key the system took away, a full disk: the next wake, or the next opening, puts it right
                Log.w(TAG, "place: ${e.javaClass.simpleName}")
            }
            jobFinished(params, false)
        }
        return true
    }

    /** The system takes the job back: this wake is over. */
    override fun onStopJob(params: JobParameters): Boolean {
        running?.interrupt()
        return false
    }

    internal companion object {
        private const val TAG = "EnigmaLS"
        private const val WHY = "why"
        private const val LATE = "late"

        fun start(context: Context, id: Int, why: PlaceWhy, late: Boolean) {
            val job = JobInfo.Builder(id, ComponentName(context, PlaceWork::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setExtras(PersistableBundle().apply {
                    putString(WHY, why.wire)
                    putInt(LATE, if (late) 1 else 0)
                })
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) job.setExpedited(true)
            val scheduler = context.getSystemService(JobScheduler::class.java)
            // Its day's share of expedited jobs is used up: a plain one, a little later
            if (scheduler.schedule(job.build()) != JobScheduler.RESULT_SUCCESS && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) scheduler.schedule(job.setExpedited(false).build())
        }

        /** The app is on the screen: its page is connected, and answers by itself. */
        fun onScreen(): Boolean = ActivityManager.RunningAppProcessInfo().let {
            ActivityManager.getMyMemoryState(it)
            it.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
        }
    }
}
