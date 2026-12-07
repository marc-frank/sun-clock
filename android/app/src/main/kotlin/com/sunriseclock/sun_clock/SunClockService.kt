package com.sunriseclock.sun_clock

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.Icon
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import kotlin.math.abs
import kotlin.math.floor

/**
 * Foreground service that keeps a notification showing the current sun time.
 * The small (status-bar) icon is drawn on the fly with the hours above the
 * minutes, so the sun time is visible in the status bar itself.
 *
 * It wakes once per sun-minute (the handler pauses while the device sleeps)
 * and, when the app uses GPS, follows the device location with low-power
 * updates so the sun times stay right after travelling with the app closed.
 * Location access relies on the app's while-in-use permission: the service
 * runs with the "location" foreground type when started from the app.
 *
 * Started from BootReceiver it may not use that type: Android 14+ throws for a
 * "location" service created in the background (BOOT_COMPLETED is not one of
 * the while-in-use exemptions), and Android 10-13 create it without location
 * access. It then runs as "specialUse" only (still allowed from BOOT_COMPLETED
 * on Android 15+, unlike e.g. dataSync) and uses the last stored position,
 * unless the user opted in to background location and Android grants it
 * ("Allow all the time"): then the same listener receives updates as a
 * background app. If that permission is revoked it falls back silently.
 */
class SunClockService : Service() {

    companion object {
        private const val CHANNEL_ID = "sun_time"
        private const val NOTIFICATION_ID = 1
        /** Notification.EXTRA_REQUEST_PROMOTED_ONGOING (a constant from 36.1 on). */
        private const val EXTRA_REQUEST_PROMOTED = "android.requestPromotedOngoing"

        /**
         * Android 16+ with the option on and Live Updates allowed for the app.
         * Then the notification asks to be promoted, and the status bar shows
         * a chip with the sun time as text instead of the stacked-digit icon.
         */
        fun wantsTextChip(c: Context): Boolean {
            if (Build.VERSION.SDK_INT < 36 || !SunClockStore.textChip(c)) return false
            val nm = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            return nm.canPostPromotedNotifications()
        }

        /** Read by the home-screen widget: while true, this service updates it. */
        @Volatile
        var running = false
            private set

        fun start(c: Context) {
            val i = Intent(c, SunClockService::class.java)
            if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i) else c.startService(i)
        }

        fun stop(c: Context) {
            c.stopService(Intent(c, SunClockService::class.java))
        }

        /**
         * The notification can be seen: notifications are allowed for the
         * app and its channel isn't blocked. Otherwise the service would run
         * (and follow the location) with nothing to show for it. The clock
         * stays switched on, so it comes back when the app is next opened.
         */
        fun canShow(c: Context): Boolean {
            val nm = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (!nm.areNotificationsEnabled()) return false
            if (Build.VERSION.SDK_INT >= 26) {
                val ch = nm.getNotificationChannel(CHANNEL_ID)
                if (ch != null && ch.importance == NotificationManager.IMPORTANCE_NONE) return false
            }
            return true
        }

        /**
         * Creates the channel or, when it exists, renames it in the app's
         * current language; the user's settings for it stay as they are.
         */
        private fun syncChannel(c: Context) {
            if (Build.VERSION.SDK_INT < 26) return
            val nm = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val loc = SunClockStore.localized(c)
            val channel = NotificationChannel(
                CHANNEL_ID, loc.getString(R.string.channel_name), NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = loc.getString(R.string.channel_description)
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
            }
            nm.createNotificationChannel(channel)
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var params: ClockParams? = null
    private var data: SunData? = null
    private var listening = false
    /** The last posted notification was actually promoted (it shows the chip). */
    private var promoted = false

    private val tick = object : Runnable {
        override fun run() {
            val delay = update()
            handler.postDelayed(this, delay)
        }
    }

    /**
     * The system may still decline promotion (e.g. manufacturer rules), so
     * the plain sun icon is only used once the posted notification carries
     * FLAG_PROMOTED_ONGOING; until then the digit icon stays. A named
     * runnable, so onDestroy can cancel it and ticks don't stack it up.
     */
    private val promotionCheck = Runnable {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        // Gone (dismissed, or the service is stopping): nothing to redraw.
        val active = nm.activeNotifications.firstOrNull { it.id == NOTIFICATION_ID }
            ?: return@Runnable
        val now = active.notification.flags and Notification.FLAG_PROMOTED_ONGOING != 0
        if (now != promoted) {
            promoted = now
            nm.notify(NOTIFICATION_ID, build(System.currentTimeMillis()))
        }
    }

    /**
     * Refresh right away when the screen comes on, the clock changes or
     * the phone's language changes.
     */
    private val refresh = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                // The clock jumped (maybe back past the data): rebuild the
                // sun data around the new time on this tick.
                Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> data = null
                Intent.ACTION_LOCALE_CHANGED -> syncChannel(this@SunClockService)
            }
            handler.removeCallbacks(tick)
            handler.post(tick)
        }
    }

    private val locationListener = object : LocationListener {
        override fun onLocationChanged(location: Location) = onMoved(location)

        // Needed before API 30, where these are not default methods.
        @Deprecated("Deprecated in Java")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
        override fun onProviderEnabled(provider: String) {}
        override fun onProviderDisabled(provider: String) {}
    }

    override fun onBind(intent: Intent?): IBinder? = null

    /** For texts: this service in the language chosen in the app. */
    private val loc: Context get() = SunClockStore.localized(this)

    override fun onCreate() {
        super.onCreate()
        running = true
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction(Intent.ACTION_LOCALE_CHANGED)
        }
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(refresh, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(refresh, filter)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Every start, not only onCreate: the app restarts the running
        // service after a language change, and the channel's name follows.
        syncChannel(this)
        val p = SunClockStore.load(this)
        params = p
        data = p?.let { SolarCalc.build(it.lat, it.lon, System.currentTimeMillis(), it.label) }

        val wantLocation = p != null && p.followLocation && hasLocationPermission()
        val withLocation = goForeground(build(System.currentTimeMillis()), wantLocation) ||
            (wantLocation && hasBackgroundLocation())

        if (p == null || !canShow(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        stopLocation()
        if (withLocation) startLocation(p.precise)
        handler.removeCallbacks(tick)
        handler.post(tick)
        return START_STICKY
    }

    override fun onDestroy() {
        // The tick, the promotion check and refreshes: none may run (and
        // post a notification) after the service has stopped.
        handler.removeCallbacksAndMessages(null)
        stopLocation()
        unregisterReceiver(refresh)
        running = false
        SunWidget.updateAll(this) // hand the widget back its own alarms
        super.onDestroy()
    }

    /**
     * Enters the foreground. With [wantLocation] it asks for the location type
     * too, which Android only allows while the app is in use (not after a
     * reboot); then it falls back to the plain type. Returns whether location
     * access is available.
     */
    private fun goForeground(n: Notification, wantLocation: Boolean): Boolean {
        if (Build.VERSION.SDK_INT >= 34) {
            val special = ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            if (wantLocation) {
                try {
                    startForeground(
                        NOTIFICATION_ID, n,
                        special or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION,
                    )
                    return true
                } catch (_: Exception) {
                    // Started from the background: no while-in-use location.
                }
            }
            startForeground(NOTIFICATION_ID, n, special)
            return false
        }
        if (Build.VERSION.SDK_INT >= 29 && wantLocation) {
            startForeground(NOTIFICATION_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            return true
        }
        startForeground(NOTIFICATION_ID, n)
        return wantLocation
    }

    private fun granted(p: String) = checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    private fun hasLocationPermission() =
        granted(Manifest.permission.ACCESS_COARSE_LOCATION) ||
            granted(Manifest.permission.ACCESS_FINE_LOCATION)

    /** Opted in, and "Allow all the time" is (still) granted. */
    private fun hasBackgroundLocation() = LocationFollower.backgroundAllowed(this)

    /**
     * Low-power updates: approximate uses the network provider every 15 min
     * or 1 km; precise uses the fused/GPS provider every 5 min or 250 m. The
     * passive provider adds fixes other apps (e.g. navigation) request anyway.
     */
    private fun startLocation(precise: Boolean) {
        val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val fine = granted(Manifest.permission.ACCESS_FINE_LOCATION)
        val requests = LocationFollower.requests(lm, precise && fine)

        for ((provider, minTime, minDistance) in requests) {
            try {
                if (!lm.allProviders.contains(provider)) continue
                lm.requestLocationUpdates(provider, minTime, minDistance, locationListener, Looper.getMainLooper())
                listening = true
                lm.getLastKnownLocation(provider)?.let { onMoved(it) }
            } catch (_: SecurityException) {
            } catch (_: IllegalArgumentException) {
            }
        }
    }

    private fun stopLocation() {
        if (!listening) return
        val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        try {
            lm.removeUpdates(locationListener)
        } catch (_: Exception) {
        }
        listening = false
    }

    private fun onMoved(location: Location) {
        val p = params ?: return
        val moved = LocationFollower.moved(p, location) ?: return
        params = moved
        SunClockStore.save(this, moved)
        data = SolarCalc.build(moved.lat, moved.lon, System.currentTimeMillis(), moved.label)
        handler.removeCallbacks(tick)
        handler.post(tick)
    }

    /** Posts the notification; returns the delay until its text next changes. */
    private fun update(): Long {
        val now = System.currentTimeMillis()
        val p = params
        // Keep the computed days around the clock (data covers two weeks
        // ahead and a little back), also when it was set back.
        if (p != null &&
            (data == null || abs(now - data!!.computedAt) > SunWidget.DATA_MAX_AGE_MS)
        ) {
            data = SolarCalc.build(p.lat, p.lon, now, p.label)
        }
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        // Notifications or the channel switched off while running: stop
        // (onDestroy hands the widget back its own alarms).
        if (!canShow(this)) {
            stopSelf()
            return 60_000L
        }
        val n = build(now)
        nm.notify(NOTIFICATION_ID, n)
        SunWidget.updateAll(this, schedule = false)
        checkPromoted(n)
        val r = data?.let { SunTime.read(now, it) } ?: return 60_000L
        // The sun-minute or, for the "sunrise in" countdown, the local
        // minute, whichever changes first.
        return SunWidget.msToNextChange(now, r, everyMinute = true).coerceIn(1_000L, 120_000L)
    }

    /** See [promotionCheck]. */
    private fun checkPromoted(posted: Notification) {
        handler.removeCallbacks(promotionCheck)
        if (Build.VERSION.SDK_INT < 36 || !posted.extras.getBoolean(EXTRA_REQUEST_PROMOTED)) {
            promoted = false
            return
        }
        // Posting is asynchronous: look a moment later and redraw on a change.
        handler.postDelayed(promotionCheck, 500L)
    }

    private fun build(now: Long): Notification {
        val d = data
        val r = d?.let { SunTime.read(now, it) }

        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        }

        val launch = packageManager.getLaunchIntentForPackage(packageName)
        val pending = PendingIntent.getActivity(
            this, 0, launch,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        builder.setContentIntent(pending)
            .setOngoing(true)
            .setShowWhen(false)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_STATUS)
            .setVisibility(Notification.VISIBILITY_PUBLIC)

        if (r == null) {
            return builder.setSmallIcon(R.drawable.ic_stat_sun)
                .setContentTitle(loc.getString(R.string.widget_label))
                .setContentText(loc.getString(R.string.widget_no_position))
                .build()
        }

        val total = floor(r.sunMinutes).toInt()
        val hh = (total / 60).toString().padStart(2, '0')
        val mm = (total % 60).toString().padStart(2, '0')

        val detail = buildString {
            append(loc.getString(if (r.isDay) R.string.widget_day else R.string.widget_night))
            val next = r.next
            if (next != null) {
                append(" · ")
                append(
                    loc.getString(
                        if (next.second) R.string.notif_sunrise_in else R.string.notif_sunset_in,
                        SunWidget.duration(loc, SunWidget.clockMinutesBetween(now, next.first)),
                    ),
                )
            } else {
                append(" · ").append(loc.getString(R.string.notif_solar))
            }
            r.realMinutesPerHour?.let {
                append(" · ").append(loc.getString(
                    if (r.isDay) R.string.notif_day_hour else R.string.notif_night_hour,
                    Math.round(it).toInt(),
                ))
            }
        }

        builder.setContentTitle(loc.getString(R.string.notif_title, "$hh:$mm"))
            .setContentText(detail)
        if (d.label.isNotEmpty()) builder.setSubText(d.label)
        if (Build.VERSION.SDK_INT >= 36 && wantsTextChip(this)) {
            // Live Update: standard style, ongoing, a title, not colourised,
            // channel above IMPORTANCE_MIN. The chip shows the small icon
            // plus this text (up to ~7 characters fit).
            builder.setShortCriticalText("$hh:$mm")
            builder.extras.putBoolean(EXTRA_REQUEST_PROMOTED, true)
        } else {
            promoted = false
        }
        // In the chip the time is already text: use the plain sun there.
        if (promoted) {
            builder.setSmallIcon(R.drawable.ic_stat_sun)
        } else {
            builder.setSmallIcon(Icon.createWithBitmap(timeIcon(hh, mm)))
        }
        return builder.build()
    }

    /**
     * Status-bar icon: hours above minutes, as large as the square icon slot
     * allows (Android keeps only the alpha channel). The digits keep their
     * normal proportions and are sized so the two lines fill the full height.
     */
    private fun timeIcon(hh: String, mm: String): Bitmap {
        val size = 96
        val gap = 4f
        val lineHeight = (size - gap) / 2f - 1f // 1 px margin: round digits overshoot
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            textAlign = Paint.Align.CENTER
            textSize = 100f
        }
        // Digit height (all digits share the cap height) → fill half the icon.
        val bounds = android.graphics.Rect()
        paint.getTextBounds("00", 0, 2, bounds)
        paint.textSize *= lineHeight / bounds.height()
        // Two digits are narrower than the icon at this height, so no
        // squeezing is needed; guard anyway for unusually wide fonts.
        val widest = maxOf(paint.measureText(hh), paint.measureText(mm))
        if (widest > size) paint.textSize *= size / widest
        // Baselines: digits have no descenders, so bottom = baseline.
        canvas.drawText(hh, size / 2f, 1f + lineHeight, paint)
        canvas.drawText(mm, size / 2f, size - 1f, paint)
        return bmp
    }
}
