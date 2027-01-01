package com.ariuan.snake

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Process

/**
 * Restart: ends the app's process and opens the app again.
 *
 * Android has no call that restarts an app. The app opens its own main
 * screen in a new task, "an Intent that can be used to re-launch an
 * application's task in its base state" (Intent.makeRestartActivityTask),
 * and then ends its own process (Process.killProcess), so Android starts
 * a fresh process for that screen.
 *
 * The VPN service lives in the same process, so routing stops with it.
 * When routing was on, the new process switches it on again by itself;
 * for that moment connections go out directly, unless Android's "Block
 * connections without VPN" is on.
 * https://developer.android.com/reference/android/content/Intent#makeRestartActivityTask(android.content.ComponentName)
 * https://developer.android.com/reference/android/os/Process#killProcess(int)
 */
object Restart {
    private const val PREFS = "restart"
    private const val RESUME = "resumeRouting"

    fun now(activity: Activity) {
        remember(activity)
        activity.startActivity(Intent.makeRestartActivityTask(ComponentName(activity, MainActivity::class.java)))
        Process.killProcess(Process.myPid())
    }

    /** The next process switches routing on again if it is on now. Also before an update (AppUpdater). */
    fun remember(context: Context) {
        // commit(), not apply(): written before the process ends.
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putBoolean(RESUME, Snake.routing.value).commit()
    }

    /** The process did not end after all. */
    fun forget(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove(RESUME).apply()
    }

    /** In the new process: routing on again if it was on before the restart. */
    fun resumeIfAsked(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(RESUME, false)) return
        prefs.edit().remove(RESUME).apply()
        if (Snake.routing.value) return
        // Android may have started the VPN again by itself (always-on);
        // otherwise only when it still lets Snake be the VPN without asking.
        if (Snake.core(context).demo || VpnService.prepare(context) == null) {
            SnakeVpnService.start(context)
        }
    }
}
