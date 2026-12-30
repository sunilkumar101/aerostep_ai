package com.sunilkhatri.aerostep

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.common.api.AvailabilityException
import com.google.android.gms.fitness.FitnessLocal
import com.google.android.gms.fitness.LocalRecordingClient
import com.google.android.gms.fitness.data.LocalDataType
import com.google.android.gms.fitness.data.LocalField
import com.google.android.gms.fitness.request.LocalDataReadRequest
import java.util.concurrent.TimeUnit

/**
 * Steps with their real times, kept on the phone by Google Play services for
 * up to 10 days, also while the app is closed and across restarts (Recording
 * API on mobile: no account, no upload). The app and the widgets use it to put
 * steps on the day they were walked.
 */
object StepRecorder {
    private const val TAG = "StepRecorder"
    private const val PREFS = "step_recorder"
    private const val SINCE = "since_ms"
    private const val KEEP_MS = 10L * 24 * 60 * 60 * 1000

    /** [start], [end] in epoch ms. */
    class Sample(val start: Long, val end: Long, val steps: Int)

    fun hasPermission(context: Context) = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q ||
        context.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) == PackageManager.PERMISSION_GRANTED

    fun bootCount(context: Context): Int = try {
        Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT)
    } catch (_: Exception) {
        -1
    }

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun usable(context: Context): Boolean {
        if (!hasPermission(context)) {
            // Play services drops the subscription together with the permission.
            prefs(context).edit().remove(SINCE).apply()
            return false
        }
        return try {
            GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(
                context,
                LocalRecordingClient.LOCAL_RECORDING_CLIENT_MIN_VERSION_CODE,
            ) == ConnectionResult.SUCCESS
        } catch (e: Exception) {
            false
        }
    }

    /**
     * Asks Play services quietly whether recording works. Without this check a
     * failed call makes Play services post its own error notification, for
     * example when the user took a permission away from Play services.
     */
    private fun check(context: Context, done: (Boolean) -> Unit) {
        if (!usable(context)) return done(false)
        if (checked) return done(true)
        try {
            val client = FitnessLocal.getLocalRecordingClient(context)
            GoogleApiAvailability.getInstance().checkApiAvailability(client)
                .addOnSuccessListener {
                    checked = true
                    problem = null
                    done(true)
                }
                .addOnFailureListener {
                    problem = (it as? AvailabilityException)?.getConnectionResult(client)
                    Log.w(TAG, "not available: ${problem ?: it.message}")
                    // Recorded steps are out of reach, so do not rely on them.
                    prefs(context).edit().remove(SINCE).apply()
                    done(false)
                }
        } catch (e: Exception) {
            Log.w(TAG, "check: ${e.message}")
            done(false)
        }
    }

    @Volatile private var checked = false

    @Volatile private var problem: ConnectionResult? = null

    /**
     * True when the user can repair recording with one Play services screen.
     * Play services keeps answering "missing permission" until this process
     * restarts, so look at the permission itself: once it is on there is
     * nothing left to fix and recording begins with the next start.
     */
    fun canFix(context: Context): Boolean {
        val p = problem ?: return false
        if (!p.hasResolution()) return false
        return p.errorCode != ConnectionResult.SERVICE_MISSING_PERMISSION ||
            context.packageManager.checkPermission(
                Manifest.permission.BODY_SENSORS,
                GoogleApiAvailability.GOOGLE_PLAY_SERVICES_PACKAGE,
            ) != PackageManager.PERMISSION_GRANTED
    }

    fun fix(activity: Activity): Boolean = try {
        val p = problem
        if (p?.hasResolution() == true) {
            p.startResolutionForResult(activity, 4105)
            true
        } else {
            false
        }
    } catch (_: Exception) {
        false
    }

    /** Safe to call often: an existing subscription is left as it is. */
    fun subscribe(context: Context, done: (Boolean) -> Unit = {}) = check(context) { ok ->
        if (ok) subscribeChecked(context, done) else done(false)
    }

    private fun subscribeChecked(context: Context, done: (Boolean) -> Unit) {
        try {
            FitnessLocal.getLocalRecordingClient(context)
                .subscribe(LocalDataType.TYPE_STEP_COUNT_DELTA)
                .addOnSuccessListener {
                    val p = prefs(context)
                    if (!p.contains(SINCE)) p.edit().putLong(SINCE, System.currentTimeMillis()).apply()
                    done(true)
                }
                .addOnFailureListener {
                    Log.w(TAG, "subscribe: ${it.message}")
                    done(false)
                }
        } catch (e: Exception) {
            Log.w(TAG, "subscribe: ${e.message}")
            done(false)
        }
    }

    /** When recording began, limited to what is still kept. Null if it is off. */
    fun recordedSince(context: Context): Long? {
        val since = prefs(context).getLong(SINCE, 0L)
        return if (since == 0L) null else maxOf(since, System.currentTimeMillis() - KEEP_MS)
    }

    /** Recorded steps overlapping [from]..[to], or null when unavailable. */
    fun read(context: Context, from: Long, to: Long, done: (List<Sample>?) -> Unit) = check(context) { ok ->
        if (ok && recordedSince(context) != null) readChecked(context, from, to, done) else done(null)
    }

    private fun readChecked(context: Context, from: Long, to: Long, done: (List<Sample>?) -> Unit) {
        val start = maxOf(from, System.currentTimeMillis() - KEEP_MS)
        if (to <= start) return done(emptyList())
        try {
            val request = LocalDataReadRequest.Builder()
                .read(LocalDataType.TYPE_STEP_COUNT_DELTA)
                .setTimeRange(start, to, TimeUnit.MILLISECONDS)
                .build()
            FitnessLocal.getLocalRecordingClient(context).readData(request)
                .addOnSuccessListener { response ->
                    // An exception in this callback would end the app.
                    val samples = try {
                        val sets = response.dataSets + response.buckets.flatMap { it.dataSets }
                        sets.flatMap { it.dataPoints }.map {
                            Sample(
                                it.getStartTime(TimeUnit.MILLISECONDS),
                                it.getEndTime(TimeUnit.MILLISECONDS),
                                it.getValue(LocalField.FIELD_STEPS).asInt(),
                            )
                        }.filter { it.steps > 0 }
                    } catch (e: Exception) {
                        Log.w(TAG, "read: ${e.message}")
                        null
                    }
                    done(samples)
                }
                .addOnFailureListener {
                    Log.w(TAG, "read: ${it.message}")
                    done(null)
                }
        } catch (e: Exception) {
            Log.w(TAG, "read: ${e.message}")
            done(null)
        }
    }

    /** Steps inside [from]..[to]; a sample across an edge counts in part. */
    fun sum(samples: List<Sample>, from: Long, to: Long): Int {
        var total = 0.0
        for (s in samples) {
            val length = s.end - s.start
            if (length <= 0) {
                if (s.start in from until to) total += s.steps
                continue
            }
            val overlap = minOf(s.end, to) - maxOf(s.start, from)
            if (overlap > 0) total += s.steps.toDouble() * overlap / length
        }
        return Math.round(total).toInt()
    }
}
