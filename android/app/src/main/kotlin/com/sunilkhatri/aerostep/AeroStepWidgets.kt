package com.sunilkhatri.aerostep

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetBackgroundIntent
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider
import java.text.NumberFormat
import java.util.Calendar
import java.util.Locale

private fun fmt(n: Int): String = NumberFormat.getIntegerInstance().format(n)

/** Start of the local day that is [plusDays] away, epoch ms. */
private fun midnight(plusDays: Int = 0): Long = Calendar.getInstance().apply {
    set(Calendar.HOUR_OF_DAY, 0)
    set(Calendar.MINUTE, 0)
    set(Calendar.SECOND, 0)
    set(Calendar.MILLISECOND, 0)
    add(Calendar.DAY_OF_YEAR, plusDays)
}.timeInMillis

/** Local date as yyyy-MM-dd, the same key the app writes. */
private fun today(): String {
    val c = Calendar.getInstance()
    return String.format(
        Locale.US, "%04d-%02d-%02d",
        c.get(Calendar.YEAR), c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH),
    )
}

/** What the widgets show. Saved numbers count only for the day they belong to. */
private class WidgetNumbers(private val data: SharedPreferences) {
    private val day = today()
    private val savedToday = data.getString("steps_day", null) == day

    /** The app's own total and the moment it is complete up to. */
    val baseSteps = if (savedToday) data.getInt("steps", 0) else 0
    val baseAt: Long
        get() {
            val at = data.getString("steps_at", null)?.toLongOrNull() ?: 0L
            return if (savedToday && at > 0) maxOf(at, midnight()) else midnight()
        }

    /** Steps walked since [baseAt] while the app was closed. */
    private val extra = if (data.getString("live_key", null) == liveKey()) data.getInt("live_extra", 0) else 0

    val steps = baseSteps + extra
    val goal = data.getInt("goal", 10000).coerceAtLeast(1)
    val percent = (steps.toLong() * 100 / goal).toInt()
    val paused = data.getBoolean("paused", false)
    val km = steps * data.getInt("stride_cm", 72) / 100_000.0
    val kcal = (if (savedToday) data.getInt("kcal", 0) else 0) +
        Math.round(extra * 0.04 * data.getInt("weight_kg", 70) / 70).toInt()
    val waterMl = if (data.getString("water_day", null) == day) data.getInt("hydration_ml", 0) else 0

    fun liveKey() = "$day/$baseAt/$baseSteps"
}

/**
 * Keeps the widgets right while the app is closed: adds the steps Play
 * services recorded since the app last ran, and starts at 0 after midnight.
 */
object WidgetUpdater {
    private const val TICK_MS = 15L * 60 * 1000
    private const val READ_TIMEOUT_MS = 7000L
    private val providers = listOf(AeroStepSmallWidgetProvider::class.java, AeroStepBentoWidgetProvider::class.java)

    private fun ids(context: Context, provider: Class<*>): IntArray =
        AppWidgetManager.getInstance(context).getAppWidgetIds(ComponentName(context, provider))

    fun hasWidgets(context: Context) = providers.any { ids(context, it).isNotEmpty() }

    /** Draws what is known now, then again once the recorded steps are read. */
    fun refresh(context: Context, done: () -> Unit) {
        draw(context)
        val data = HomeWidgetPlugin.getData(context)
        val now = WidgetNumbers(data)
        val from = now.baseAt
        val key = now.liveKey()
        val to = System.currentTimeMillis()
        if (now.paused || !hasWidgets(context)) return done()

        val main = Handler(Looper.getMainLooper())
        var finished = false
        fun finish() {
            if (finished) return
            finished = true
            main.removeCallbacksAndMessages(null)
            done()
        }
        main.postDelayed({ finish() }, READ_TIMEOUT_MS)
        StepRecorder.subscribe(context) { ok ->
            if (!ok) return@subscribe finish()
            StepRecorder.read(context, from, to) { samples ->
                if (samples != null) {
                    data.edit()
                        .putString("live_key", key)
                        .putInt("live_extra", StepRecorder.sum(samples, from, to))
                        .commit()
                    draw(context)
                }
                finish()
            }
        }
    }

    private fun draw(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        val n = WidgetNumbers(HomeWidgetPlugin.getData(context))
        ids(context, AeroStepSmallWidgetProvider::class.java).takeIf { it.isNotEmpty() }
            ?.let { manager.updateAppWidget(it, small(context, n)) }
        ids(context, AeroStepBentoWidgetProvider::class.java).takeIf { it.isNotEmpty() }
            ?.let { manager.updateAppWidget(it, bento(context, n)) }
    }

    private fun small(context: Context, n: WidgetNumbers) =
        RemoteViews(context.packageName, R.layout.aerostep_small_widget).apply {
            setTextViewText(R.id.widget_title, if (n.paused) "PAUSED" else "TODAY")
            setTextViewText(R.id.widget_steps, fmt(n.steps))
            setTextViewText(R.id.widget_goal, "/ ${fmt(n.goal)} steps")
            setProgressBar(R.id.widget_progress, 100, n.percent.coerceIn(0, 100), false)
            setTextViewText(R.id.widget_percent, "${n.percent.coerceIn(0, 999)}%")
            setOnClickPendingIntent(R.id.widget_root, HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java))
        }

    private fun bento(context: Context, n: WidgetNumbers) =
        RemoteViews(context.packageName, R.layout.aerostep_bento_widget).apply {
            setTextViewText(R.id.widget_title, if (n.paused) "PAUSED" else "TODAY")
            setTextViewText(R.id.widget_steps, fmt(n.steps))
            setTextViewText(R.id.widget_goal, "/ ${fmt(n.goal)}")
            setProgressBar(R.id.widget_progress, 100, n.percent.coerceIn(0, 100), false)
            setTextViewText(R.id.widget_kcal, "${fmt(n.kcal)} kcal")
            setTextViewText(R.id.widget_distance, String.format(Locale.US, "%.1f km", n.km))
            setTextViewText(R.id.widget_water, String.format(Locale.US, "%.2f / 2.5 L", n.waterMl / 1000.0))
            setOnClickPendingIntent(R.id.widget_root, HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java))
            setOnClickPendingIntent(
                R.id.widget_water_button,
                HomeWidgetBackgroundIntent.getBroadcast(context, Uri.parse("aerostep://water?ml=250")),
            )
        }

    private fun tickIntent(context: Context, action: String) = PendingIntent.getBroadcast(
        context, 0,
        Intent(context, WidgetTickReceiver::class.java).setAction(action),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    /**
     * Neither alarm wakes the phone: a tick that falls due while it sleeps is
     * delivered when it next wakes, which is when someone can see the widget.
     */
    fun schedule(context: Context) {
        val am = context.getSystemService(AlarmManager::class.java) ?: return
        val tick = tickIntent(context, WidgetTickReceiver.TICK)
        val newDay = tickIntent(context, WidgetTickReceiver.NEW_DAY)
        if (!hasWidgets(context)) {
            am.cancel(tick)
            am.cancel(newDay)
            return
        }
        am.setInexactRepeating(AlarmManager.ELAPSED_REALTIME, SystemClock.elapsedRealtime() + TICK_MS, TICK_MS, tick)
        am.setWindow(AlarmManager.RTC, midnight(1) + 1000, 60_000, newDay)
    }
}

/** The 15-minute and midnight widget updates. */
class WidgetTickReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext
        if (intent.action == NEW_DAY) WidgetUpdater.schedule(app)
        val pending = goAsync()
        WidgetUpdater.refresh(app) { pending.finish() }
    }

    companion object {
        const val TICK = "com.sunilkhatri.aerostep.WIDGET_TICK"
        const val NEW_DAY = "com.sunilkhatri.aerostep.WIDGET_NEW_DAY"
    }
}

/** Shared by both sizes: every system update re-reads the steps. */
abstract class AeroStepWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val app = context.applicationContext
        WidgetUpdater.schedule(app)
        val pending = goAsync()
        WidgetUpdater.refresh(app) { pending?.finish() }
    }

    override fun onDisabled(context: Context) {
        super.onDisabled(context)
        WidgetUpdater.schedule(context.applicationContext)
    }
}

/** 2x2 Sunset Tangerine steps widget. */
class AeroStepSmallWidgetProvider : AeroStepWidgetProvider()

/** 4x2 interactive Bento widget with a +250 ml water tap. */
class AeroStepBentoWidgetProvider : AeroStepWidgetProvider()
