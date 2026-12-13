package com.ariuan.snake

import android.content.ComponentName
import android.content.Context
import android.service.quicksettings.TileService

/**
 * Pausing and resuming, for the app, the notification and the Quick
 * Settings tile. Each call talks to the core in this process; run it off
 * the main thread.
 */
object Pause {
    /** The core's status; null when it cannot be read. */
    fun status(context: Context): Status? = try {
        val r = Snake.core(context).call("GET", "/v1/status")
        if (r.ok) Status.parse(r.body) else null
    } catch (e: Throwable) {
        null
    }

    /** Pauses for this many minutes (0: until resumed). Returns the new status, or the error. */
    fun pause(context: Context, minutes: Int): Result<Status> = send(context, "/v1/pause", pauseBody(minutes))

    fun resume(context: Context): Result<Status> = send(context, "/v1/resume", null)

    private fun send(context: Context, path: String, body: String?): Result<Status> = try {
        val r = Snake.core(context).call("POST", path, body)
        if (r.ok) {
            val s = Status.parse(r.body)
            changed(context, s)
            Result.success(s)
        } else {
            Result.failure(Exception(apiError(r.body)))
        }
    } catch (e: Throwable) {
        Result.failure(e)
    }

    /** Tells the notification and the tile that the pause changed. */
    fun changed(context: Context, status: Status?) {
        Snake.service?.showState(status)
        TileService.requestListeningState(context, ComponentName(context, PauseTileService::class.java))
    }
}
