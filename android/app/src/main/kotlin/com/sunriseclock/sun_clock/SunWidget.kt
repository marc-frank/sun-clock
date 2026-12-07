package com.sunriseclock.sun_clock

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.os.SystemClock
import android.text.format.DateFormat
import android.util.SizeF
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor

/**
 * Home-screen widget: the sun time and/or the local time, with a line of
 * information (day or night, the next sunrise or sunset, the length of a
 * day or night hour, how far sun time is ahead of local time, the place) and a bar
 * for the day or night. Each widget has its own choice of these and of
 * colours ([WidgetConfig], edited in the app). It uses the position the app
 * stores in [SunClockStore], so it works without the status-bar clock.
 *
 * Size: the launcher tells the widget its size, and parts that don't fit
 * are left out in a fixed order (see [fit]), so the clock always keeps room.
 *
 * Updates: while the status-bar service runs, it pushes every sun-minute
 * (see [SunClockService.update]); the widget then only keeps a late alarm
 * in case the service dies without onDestroy. Otherwise the widget sets a non-wakeup
 * alarm for the next sun-minute, so it costs nothing while the phone sleeps
 * and catches up as soon as it wakes. Without SCHEDULE_EXACT_ALARM the alarm
 * is inexact: Android may deliver it up to 3/4 of its lead time late, except
 * for alarms less than 10 s ahead, which it delivers on time. So the widget
 * hops: an alarm that lands at least 6 s before the sun-minute changes, then
 * one at the change itself. With the screen on that keeps the minute right to
 * about a second for 2–4 alarms per sun-minute; with the screen off it sets a
 * single alarm, which may show the old minute briefly after the screen
 * comes back on.
 */
class SunWidget : AppWidgetProvider() {

    companion object {
        private const val ACTION_TICK = "com.sunriseclock.sun_clock.WIDGET_TICK"
        /**
         * Automatic clock colours, and darker ones for light backgrounds
         * (see [autoTimeColor]). Same as lib/clock_view.dart and
         * ios/SunClockWidget/WidgetViews.swift.
         */
        private const val DAY_COLOR = 0xFFFFB300.toInt()
        private const val NIGHT_COLOR = 0xFF9FA8DA.toInt()
        private const val DAY_COLOR_ON_LIGHT = 0xFF8A5100.toInt()
        private const val NIGHT_COLOR_ON_LIGHT = 0xFF283593.toInt()
        /** Below this lead time Android delivers inexact alarms on time. */
        private const val UNFUZZED_MS = 9_500L
        /** Hops land at least this long before the next sun-minute. */
        private const val LAND_BEFORE_MS = 6_000L

        /**
         * Sun data older or newer than this (the clock was set back) is
         * rebuilt. It covers a day back and two weeks ahead, so this keeps
         * well inside it. Also used by [SunClockService].
         */
        internal const val DATA_MAX_AGE_MS = 6 * 3_600_000L

        // The layout's sizes in dp (sun_widget.xml, widget_styles.xml).
        private const val PAD_DP = 8f
        /** Between side-by-side clocks (widget_gap), as in the preview. */
        private const val GAP_DP = 8f
        /** The bar and its top margin. */
        private const val BAR_DP = 8f
        /** A text line is about 1.33 times its size (with font padding). */
        private const val LINE = 1.33f
        /** Below this a column can't show "14:27" legibly side by side. */
        private const val MIN_COLUMN_DP = 48f
        /** Height the large clock keeps before other parts give way. */
        private const val MIN_CLOCK_DP = 24f

        /** The most lines the information line takes. */
        private const val MAX_LINES = 3

        /** The information line's text size, and where room is short. */
        private const val DETAIL_SP = 12f
        private const val DETAIL_SMALL_SP = 10f
        /** Same cap as autoSizeMaxTextSize in widget_styles.xml. */
        private const val MAX_CLOCK_DP = 128f

        private var cache: SunData? = null
        private var cacheKey: ClockParams? = null

        private fun ids(c: Context): IntArray =
            AppWidgetManager.getInstance(c)
                .getAppWidgetIds(ComponentName(c, SunWidget::class.java))

        /**
         * Redraws all widgets. [schedule] sets the next alarm; the running
         * status-bar service passes false because it ticks anyway (then
         * only a late safety alarm is kept, see [scheduleFallback]).
         */
        fun updateAll(c: Context, schedule: Boolean = !SunClockService.running) {
            val ids = ids(c)
            if (ids.isEmpty()) {
                cancel(c)
                return
            }
            val now = System.currentTimeMillis()
            val reading = data(c, now)?.let { SunTime.read(now, it) }
            val place = SunClockStore.load(c)?.label ?: ""
            val lc = SunClockStore.localized(c)
            val manager = AppWidgetManager.getInstance(c)
            var everyMinute = false
            for (id in ids) {
                val cfg = WidgetStore.load(c, id)
                // A countdown and the offset step with the local clock, not the sun's.
                everyMinute = everyMinute || cfg.switchTime || cfg.offset
                val sizes = sizes(c, manager.getAppWidgetOptions(id))
                val views = if (Build.VERSION.SDK_INT >= 31 && sizes.size > 1) {
                    // One per size (e.g. portrait and landscape); the
                    // launcher shows the one for the size it draws.
                    RemoteViews(sizes.associateWith { render(c, lc, cfg, now, reading, place, it) })
                } else {
                    render(c, lc, cfg, now, reading, place, sizes.firstOrNull())
                }
                manager.updateAppWidget(id, views)
            }
            when {
                reading == null -> cancel(c)
                schedule -> scheduleNext(c, now, reading, everyMinute)
                else -> scheduleFallback(c, reading)
            }
        }

        /** Sun events for the stored position, rebuilt every few hours. */
        private fun data(c: Context, now: Long): SunData? {
            val p = SunClockStore.load(c) ?: return null
            val d = cache
            if (d != null && cacheKey == p && abs(now - d.computedAt) < DATA_MAX_AGE_MS) return d
            return SolarCalc.build(p.lat, p.lon, now, p.label).also {
                cache = it
                cacheKey = p
            }
        }

        /**
         * The sizes in dp the launcher shows the widget at: on Android 12+
         * usually one for portrait and one for landscape; before that the
         * one for the current orientation. Empty when the launcher doesn't
         * say, and then nothing is left out.
         */
        private fun sizes(c: Context, o: Bundle): List<SizeF> {
            if (Build.VERSION.SDK_INT >= 31) {
                @Suppress("DEPRECATION")
                val list = o.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
                    ?.filter { it.width > 0f && it.height > 0f }?.distinct()
                // RemoteViews takes at most 16 sizes.
                if (!list.isNullOrEmpty()) return list.take(16)
            }
            // Portrait is the narrow width and the tall height, landscape
            // the other way round.
            val landscape =
                c.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
            val w = o.getInt(
                if (landscape) AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH
                else AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH,
            )
            val h = o.getInt(
                if (landscape) AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT
                else AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT,
            )
            return if (w > 0 && h > 0) listOf(SizeF(w.toFloat(), h.toFloat())) else emptyList()
        }

        /**
         * Which parts fit a widget [wDp] x [hDp] dp in size (0 when unknown:
         * then all that is asked for). The large clock keeps at least
         * [MIN_CLOCK_DP]; until it has that, parts give way in this order:
         * the information's text size (12 to 10sp), its lines after the first, the clock names, the small
         * second clock (side by side instead when there is room), the
         * information line, and last the bar. Side-by-side clocks too narrow
         * for "14:27" become one large and one small.
         * [detailLength] is the information line's length in characters.
         */
        internal fun fit(
            cfg: WidgetConfig, detailLength: Int, bar: Boolean,
            wDp: Float, hDp: Float, fontScale: Float,
        ): WidgetFit {
            val unknown = wDp <= 0f || hDp <= 0f
            // About half the text size in dp per character (6 dp at 12sp):
            // as many lines as that takes, up to three (a narrow widget with
            // several items needs them).
            fun wantLines(sp: Float) = when {
                detailLength == 0 -> 0
                unknown -> 2
                else -> ceil(detailLength * sp / 2 * fontScale / (wDp - 2 * PAD_DP))
                    .toInt().coerceIn(1, MAX_LINES)
            }
            if (unknown) {
                return WidgetFit(cfg.side, cfg.both && !cfg.side, cfg.labels, wantLines(DETAIL_SP), bar, null)
            }
            val sideFits = (wDp - 2 * PAD_DP - GAP_DP) / 2 >= MIN_COLUMN_DP
            var side = cfg.side && sideFits
            var small = cfg.both && !side
            var labels = cfg.labels
            var sp = DETAIL_SP
            var lines = wantLines(sp)
            var showBar = bar
            fun line(sp: Float) = sp * fontScale * LINE
            fun clock() = hDp - 2 * PAD_DP -
                (if (labels) line(10f) else 0f) -
                (if (small) line(14f) else 0f) -
                lines * line(sp) -
                (if (showBar) BAR_DP else 0f)
            // Smaller text first: all of the information, just smaller.
            if (clock() < MIN_CLOCK_DP && lines > 0) {
                sp = DETAIL_SMALL_SP
                lines = wantLines(sp)
            }
            while (clock() < MIN_CLOCK_DP && lines > 1) lines--
            if (clock() < MIN_CLOCK_DP) labels = false
            if (clock() < MIN_CLOCK_DP && small) {
                small = false
                side = sideFits // keep both clocks if they fit side by side
            }
            if (clock() < MIN_CLOCK_DP) lines = 0
            if (clock() < MIN_CLOCK_DP) showBar = false
            // The length is only an estimate: a line thought to fit may still
            // wrap, so let it take one more line wherever there is room for
            // one, rather than cut it off with "…".
            val maxLines =
                if (lines in 1 until MAX_LINES && clock() - line(sp) >= MIN_CLOCK_DP) lines + 1
                else lines
            return WidgetFit(side, small, labels, lines, showBar, clock(), maxLines, sp)
        }

        /**
         * Text size in dp for the large clocks where Android can't auto-size
         * them (before 8.0): as large as the clock's height and its column's
         * width allow ("14:27" is about 2.6 times as wide as its size).
         */
        internal fun clockTextDp(f: WidgetFit, wDp: Float): Float? {
            val h = f.clockDp ?: return null
            val column = if (f.side) (wDp - 2 * PAD_DP - GAP_DP) / 2 else wDp - 2 * PAD_DP
            return minOf(h * 0.7f, column / 3f).coerceIn(12f, MAX_CLOCK_DP)
        }

        private val CORNERS = mapOf(
            0 to R.drawable.widget_bg_0,
            8 to R.drawable.widget_bg_8,
            16 to R.drawable.widget_bg_16,
            28 to R.drawable.widget_bg_28,
        )

        private fun shown(on: Boolean) = if (on) View.VISIBLE else View.GONE

        /**
         * One widget at [size] (dp, null when unknown). [lc] is the context
         * in the app's language (for the texts), [c] the plain one (for the
         * package, the launch intent and the phone's 12/24-hour setting).
         */
        private fun render(
            c: Context, lc: Context, cfg: WidgetConfig, now: Long, r: SunReading?, place: String,
            size: SizeF?,
        ): RemoteViews {
            val v = RemoteViews(c.packageName, R.layout.sun_widget)
            val launch = c.packageManager.getLaunchIntentForPackage(c.packageName)
            if (launch != null) {
                v.setOnClickPendingIntent(
                    R.id.widget_root,
                    PendingIntent.getActivity(
                        c, 0, launch,
                        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                    ),
                )
            }

            // A white rounded shape, tinted to the colour and faded to its alpha.
            v.setImageViewResource(R.id.widget_bg, CORNERS[cfg.corners] ?: R.drawable.widget_bg_16)
            v.setInt(R.id.widget_bg, "setColorFilter", cfg.background or 0xFF000000.toInt())
            v.setInt(R.id.widget_bg, "setImageAlpha", cfg.background ushr 24)

            val timeColor = when {
                !cfg.autoColors -> cfg.timeColor
                else -> autoTimeColor(cfg.background, r?.isDay == true)
            }
            val sunText = r?.let { hhmm(it.sunMinutes) } ?: "--:--"
            val sunName = lc.getString(R.string.widget_name_sun)
            val localName = lc.getString(R.string.widget_name_local)

            val detail = detail(c, lc, cfg, now, r, place)
            // Only between a sunrise and a sunset: in polar day or night
            // there is nothing to measure (as for the countdown and percentages).
            val bar = cfg.progress && r != null && r.next != null && r.prev != null
            val wDp = size?.width ?: 0f
            val f = fit(
                cfg, detail.length, bar, wDp, size?.height ?: 0f,
                c.resources.configuration.fontScale,
            )

            // TalkBack: "Sun time 14:27", so it can't be taken for the local
            // time. With the name shown it is read out anyway; without a
            // position the information line says so ("--:--" isn't worth
            // reading). The TextClocks get none: it would not follow the time.
            val sunSpoken = when {
                r == null -> sunName
                f.labels -> sunText
                else -> lc.getString(R.string.widget_sun_spoken, sunText)
            }

            fun clock(sunId: Int, localId: Int, labelId: Int, isSun: Boolean) {
                v.setViewVisibility(sunId, shown(isSun))
                v.setViewVisibility(localId, shown(!isSun))
                // Large clocks leave out AM/PM: auto-size does not shrink a
                // TextClock's text, so "8:05 PM" would be cut off.
                v.setCharSequence(localId, "setFormat12Hour", "h:mm")
                v.setCharSequence(localId, "setFormat24Hour", "HH:mm")
                v.setTextViewText(sunId, sunText)
                v.setContentDescription(sunId, sunSpoken)
                v.setTextColor(sunId, timeColor)
                v.setTextColor(localId, timeColor)
                v.setViewVisibility(labelId, shown(f.labels))
                v.setTextViewText(labelId, if (isSun) sunName else localName)
                v.setTextColor(labelId, cfg.textColor)
            }
            clock(R.id.widget_sun_1, R.id.widget_local_1, R.id.widget_label_1, cfg.primaryIsSun)
            v.setViewVisibility(R.id.widget_gap, shown(f.side))
            v.setViewVisibility(R.id.widget_col_2, shown(f.side))
            if (f.side) {
                clock(R.id.widget_sun_2, R.id.widget_local_2, R.id.widget_label_2, !cfg.primaryIsSun)
            }
            // Android 7 can't auto-size: size the clocks to the widget here.
            if (Build.VERSION.SDK_INT < 26) {
                clockTextDp(f, wDp)?.let { s ->
                    for (id in intArrayOf(
                        R.id.widget_sun_1, R.id.widget_local_1, R.id.widget_sun_2, R.id.widget_local_2,
                    )) {
                        v.setTextViewTextSize(id, TypedValue.COMPLEX_UNIT_DIP, s)
                    }
                }
            }

            v.setViewVisibility(R.id.widget_small_row, shown(f.small))
            if (f.small) {
                val sun = !cfg.primaryIsSun
                v.setViewVisibility(R.id.widget_small_sun, shown(sun))
                v.setViewVisibility(R.id.widget_small_local, shown(!sun))
                v.setTextViewText(R.id.widget_small_sun, sunText)
                v.setContentDescription(R.id.widget_small_sun, sunSpoken)
                v.setViewVisibility(R.id.widget_small_label, shown(f.labels))
                v.setTextViewText(R.id.widget_small_label, if (sun) sunName else localName)
                for (id in intArrayOf(
                    R.id.widget_small_label, R.id.widget_small_sun, R.id.widget_small_local,
                )) {
                    v.setTextColor(id, cfg.textColor)
                }
            }

            v.setTextViewText(R.id.widget_detail, detail)
            v.setViewVisibility(R.id.widget_detail, shown(f.detailLines > 0))
            if (f.detailLines > 0) {
                v.setInt(R.id.widget_detail, "setMaxLines", f.detailMaxLines)
                v.setTextViewTextSize(R.id.widget_detail, TypedValue.COMPLEX_UNIT_SP, f.detailSp)
            }
            v.setTextColor(R.id.widget_detail, cfg.textColor)

            v.setViewVisibility(R.id.widget_progress, shown(f.bar))
            if (f.bar && r != null) {
                // Two white shapes tinted with calls that work on every
                // Android version (a ProgressBar can only be tinted from 12
                // on). The fill is a scale drawable: its level is its width.
                val level = (counted(cfg, r.sunMinutes) * 10_000).toInt().coerceIn(0, 10_000)
                v.setInt(R.id.widget_progress_fill, "setImageLevel", level)
                v.setInt(R.id.widget_progress_fill, "setColorFilter", timeColor or 0xFF000000.toInt())
                v.setInt(R.id.widget_progress_fill, "setImageAlpha", timeColor ushr 24)
                val track = barTrack(cfg.textColor)
                v.setInt(R.id.widget_progress_track, "setColorFilter", track or 0xFF000000.toInt())
                v.setInt(R.id.widget_progress_track, "setImageAlpha", track ushr 24)
                // Keep the bar's ends clear of rounded corners.
                val inset = Math.round(barInset(cfg.corners) * c.resources.displayMetrics.density)
                v.setViewPadding(R.id.widget_progress, inset, 0, inset, 0)
                // TalkBack reads what the bar shows, unless the line above
                // says it (and the line isn't left out for lack of room).
                val said = cfg.percent && f.detailLines > 0
                v.setContentDescription(
                    R.id.widget_progress, if (said) null else percentText(lc, cfg, r),
                )
            }
            return v
        }

        /**
         * The automatic clock colour: amber by day, blue by night, darker on
         * a light background so it stays readable there. Light means mostly
         * opaque and bright (perceived brightness above 0.6). Same rule as
         * lib/clock_view.dart and ios/SunClockWidget/WidgetViews.swift.
         */
        internal fun autoTimeColor(background: Int, isDay: Boolean): Int {
            val r = (background shr 16) and 0xFF
            val g = (background shr 8) and 0xFF
            val b = background and 0xFF
            val light = (background ushr 24) >= 0x80 &&
                (299 * r + 587 * g + 114 * b) / 255_000.0 > 0.6
            return if (isDay) {
                if (light) DAY_COLOR_ON_LIGHT else DAY_COLOR
            } else {
                if (light) NIGHT_COLOR_ON_LIGHT else NIGHT_COLOR
            }
        }

        /** "75 % of day left" and the like, for the line and the bar. */
        private fun percentText(lc: Context, cfg: WidgetConfig, r: SunReading): String =
            lc.getString(
                when {
                    cfg.countsDown && r.isDay -> R.string.widget_day_left
                    cfg.countsDown -> R.string.widget_night_left
                    r.isDay -> R.string.widget_day_passed
                    else -> R.string.widget_night_passed
                },
                percent(cfg.countsDown, r.sunMinutes),
            )

        /**
         * Extra dp on both sides of the bar: with rounded corners its ends
         * must sit at least the corner radius from the sides to keep the
         * 8 dp margin from the curve. Same as lib/widget_editor.dart.
         */
        internal fun barInset(corners: Int): Int = if (corners > 8) corners - 8 else 0

        /** The bar's track: the text colour at a quarter opacity. */
        internal fun barTrack(textColor: Int): Int = (textColor and 0xFFFFFF) or 0x40000000

        /** The part of the day or night left (counting down) or passed (up). */
        internal fun counted(cfg: WidgetConfig, sunMinutes: Double): Double =
            progress(sunMinutes).let { if (cfg.countsDown) 1 - it else it }

        /**
         * Whole percent of the day or night passed (rounded down) or left
         * (100 minus that), so the two always add up to 100.
         */
        internal fun percent(countsDown: Boolean, sunMinutes: Double): Int {
            val passed = floor(progress(sunMinutes) * 100).toInt().coerceIn(0, 100)
            return if (countsDown) 100 - passed else passed
        }

        /**
         * Minutes from [a] to [b] as clocks show them (the difference of
         * their whole minutes), so a countdown steps together with the local
         * clock and agrees with the sunrise or sunset time shown beside it.
         */
        internal fun clockMinutesBetween(a: Long, b: Long): Long =
            Math.floorDiv(b, 60_000L) - Math.floorDiv(a, 60_000L)

        /** "45 min" or "2 h 5 min". */
        internal fun duration(lc: Context, minutes: Long): String {
            val a = abs(minutes)
            return if (a < 60) {
                lc.getString(R.string.duration_min, a.toInt())
            } else {
                lc.getString(R.string.duration_h_min, (a / 60).toInt(), (a % 60).toInt())
            }
        }

        private fun hhmm(sunMinutes: Double): String {
            val total = floor(sunMinutes).toInt()
            return (total / 60).toString().padStart(2, '0') + ":" +
                (total % 60).toString().padStart(2, '0')
        }

        /** How much of the current day (06:00–18:00 sun time) or night has passed. */
        internal fun progress(sunMinutes: Double): Double =
            if (sunMinutes >= 360 && sunMinutes < 1080) {
                (sunMinutes - 360) / 720
            } else {
                ((sunMinutes - 1080) % 1440 + 1440) % 1440 / 720
            }

        /**
         * Sun time minus local time in whole minutes, wrapped into
         * [-720, 720): the difference of the two clocks as they are shown
         * (both drop the seconds), so it always agrees with them. Same as
         * lib/widget_editor.dart and ios/SunClockWidget/WidgetViews.swift.
         */
        internal fun offsetMinutes(sunMinutes: Double, localMinutes: Int): Int =
            Math.floorMod(floor(sunMinutes).toInt() - localMinutes + 720, 1440) - 720

        /**
         * A sunrise or sunset time: the phone's 12/24-hour setting, as the
         * widget's TextClocks use, in the app's language.
         */
        private fun timeText(c: Context, lc: Context, at: Long): String {
            val loc = lc.resources.configuration.locales[0]
            val skeleton = if (DateFormat.is24HourFormat(c)) "Hm" else "hm"
            return SimpleDateFormat(DateFormat.getBestDateTimePattern(loc, skeleton), loc)
                .format(Date(at))
        }

        /** The information line, as lib/widget_editor.dart previews it. */
        private fun detail(
            c: Context, lc: Context, cfg: WidgetConfig, now: Long, r: SunReading?, place: String,
        ): String {
            if (r == null) {
                return if (cfg.showsSun) lc.getString(R.string.widget_no_position) else ""
            }
            val parts = mutableListOf<String>()
            if (cfg.dayNight) {
                parts += lc.getString(if (r.isDay) R.string.widget_day else R.string.widget_night)
            }
            val next = r.next
            val prev = r.prev
            if (cfg.next) {
                parts += if (next != null) {
                    val at = timeText(c, lc, next.first)
                    lc.getString(
                        if (next.second) R.string.widget_sunrise_at else R.string.widget_sunset_at, at,
                    )
                } else {
                    lc.getString(R.string.widget_solar_time) // polar day or night
                }
            }
            // Sunrise to sunset or back; not in polar day or night.
            if (next != null && prev != null) {
                if (cfg.switchTime) {
                    parts += if (cfg.countsDown) {
                        val d = duration(lc, clockMinutesBetween(now, next.first))
                        // Next to "sunset 17:42" a plain "in 2 h 14 min" is enough.
                        when {
                            cfg.next -> lc.getString(R.string.widget_in, d)
                            next.second -> lc.getString(R.string.notif_sunrise_in, d)
                            else -> lc.getString(R.string.notif_sunset_in, d)
                        }
                    } else {
                        val d = duration(lc, clockMinutesBetween(prev.first, now))
                        lc.getString(
                            if (prev.second) R.string.widget_since_sunrise
                            else R.string.widget_since_sunset,
                            d,
                        )
                    }
                }
                if (cfg.percent) parts += percentText(lc, cfg, r)
                if (cfg.dayLength) {
                    val d = duration(lc, Math.round((next.first - prev.first) / 60_000.0))
                    parts += lc.getString(
                        if (r.isDay) R.string.widget_day_length else R.string.widget_night_length, d,
                    )
                }
            }
            if (cfg.hourLength) {
                r.realMinutesPerHour?.let {
                    parts += lc.getString(
                        if (r.isDay) R.string.notif_day_hour else R.string.notif_night_hour,
                        Math.round(it).toInt(),
                    )
                }
            }
            if (cfg.offset) {
                val cal = Calendar.getInstance().apply { timeInMillis = now }
                val local = cal.get(Calendar.HOUR_OF_DAY) * 60 + cal.get(Calendar.MINUTE)
                val m = offsetMinutes(r.sunMinutes, local)
                val d = duration(lc, m.toLong())
                parts += when {
                    m > 0 -> lc.getString(R.string.widget_offset_ahead, d)
                    m < 0 -> lc.getString(R.string.widget_offset_behind, d)
                    else -> lc.getString(R.string.widget_offset_same)
                }
            }
            // Lines break only between items ("in 5 h 0 min" and "2:29 PM"
            // stay whole), after the dot, so no line starts with one; a long
            // place name may still wrap.
            val glued = parts.map { it.replace(' ', '\u00A0') }
            return (glued + listOfNotNull(place.takeIf { cfg.place && it.isNotEmpty() }))
                .joinToString("\u00A0· ")
        }

        private fun tickIntent(c: Context): PendingIntent =
            PendingIntent.getBroadcast(
                c, 0,
                Intent(c, SunWidget::class.java).setAction(ACTION_TICK),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )

        private fun scheduleNext(c: Context, now: Long, r: SunReading, everyMinute: Boolean) {
            // Real time until the shown minute changes; +50 ms so the next
            // reading is safely past the boundary.
            val toNext = msToNextChange(now, r, everyMinute)
            val interactive = (c.getSystemService(Context.POWER_SERVICE) as PowerManager).isInteractive
            val delay = if (toNext <= UNFUZZED_MS || !interactive) {
                toNext
            } else {
                // Latest delivery is lead * 1.75; land before the change.
                ((toNext - LAND_BEFORE_MS) / 1.75).toLong().coerceAtLeast(1_000L)
            }
            val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            // ELAPSED_REALTIME (not RTC) so clock changes don't move it; not
            // a wakeup alarm, so a sleeping phone is never woken for it.
            am.set(AlarmManager.ELAPSED_REALTIME, SystemClock.elapsedRealtime() + delay, tickIntent(c))
        }

        /**
         * While the status-bar service ticks the widget: a late alarm that
         * only fires if the ticks stop, e.g. when Android kills the service
         * without onDestroy (which would otherwise hand the alarms back).
         * Every tick moves it on (same PendingIntent); the service ticks at
         * least every 2 min, so this lands after the next tick.
         */
        private fun scheduleFallback(c: Context, r: SunReading) {
            val delay = (2 * r.msPerSunMinute).toLong().coerceIn(150_000L, 300_000L)
            val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            am.set(AlarmManager.ELAPSED_REALTIME, SystemClock.elapsedRealtime() + delay, tickIntent(c))
        }

        /**
         * Real milliseconds until the sun-minute changes or, with
         * [everyMinute], the local minute if that comes first; +50 ms so the
         * next reading is safely past the boundary.
         */
        internal fun msToNextChange(now: Long, r: SunReading, everyMinute: Boolean): Long {
            val sun = ceil((1.0 - (r.sunMinutes - floor(r.sunMinutes))) * r.msPerSunMinute).toLong()
            val local = 60_000L - Math.floorMod(now, 60_000L)
            return (if (everyMinute) minOf(sun, local) else sun) + 50L
        }

        private fun cancel(c: Context) {
            val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            am.cancel(tickIntent(c))
        }
    }

    override fun onUpdate(c: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        updateAll(c)
        LocationFollower.sync(c)
    }

    override fun onDisabled(c: Context) {
        cancel(c)
        LocationFollower.sync(c)
    }

    override fun onDeleted(c: Context, appWidgetIds: IntArray) =
        WidgetStore.delete(c, appWidgetIds)

    /** Resized: redraw so the parts fit the new size. */
    override fun onAppWidgetOptionsChanged(
        c: Context, manager: AppWidgetManager, appWidgetId: Int, newOptions: Bundle,
    ) = updateAll(c)

    /** Restored from a backup or moved to a new launcher: the ids changed. */
    override fun onRestored(c: Context, oldWidgetIds: IntArray, newWidgetIds: IntArray) {
        WidgetStore.restore(c, oldWidgetIds, newWidgetIds)
        updateAll(c)
    }

    override fun onReceive(c: Context, intent: Intent) {
        when (intent.action) {
            ACTION_TICK, Intent.ACTION_LOCALE_CHANGED -> updateAll(c)
            Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> {
                cache = null // the clock jumped: rebuild the sun data around it
                updateAll(c)
            }
            else -> super.onReceive(c, intent)
        }
    }
}

/**
 * What a widget shows at its size ([SunWidget.fit]): the clocks side by
 * side or one [small] below, the clock names, the information line's
 * [detailLines] (0 hides it), the bar, and the height left for the large
 * clock in dp (null when the size is unknown). [detailMaxLines] is the
 * information line's limit: [detailLines] is the room kept for it, the
 * limit can be one more where the clock can spare it. [detailSp] is its
 * text size.
 */
internal data class WidgetFit(
    val side: Boolean,
    val small: Boolean,
    val labels: Boolean,
    val detailLines: Int,
    val bar: Boolean,
    val clockDp: Float?,
    val detailMaxLines: Int = detailLines,
    val detailSp: Float = 12f,
)
