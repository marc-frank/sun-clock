package com.sunriseclock.sun_clock

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Restarts the status-bar clock and the widget after a reboot or an app
 * update. The service follows the location from here only with background
 * location (see SunClockService); otherwise it uses the stored position.
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> {
                // Alarms don't survive a reboot or an update: restart the
                // widget's chain (a no-op without widgets).
                SunWidget.updateAll(context)
                // Location requests don't survive either.
                LocationFollower.sync(context)
                if (SunClockStore.isEnabled(context) && SunClockStore.load(context) != null &&
                    SunClockService.canShow(context)
                ) {
                    try {
                        SunClockService.start(context)
                    } catch (_: Exception) {
                        // Not allowed to start from the background on this
                        // device; it starts again when the app is opened.
                    }
                }
            }
        }
    }
}
