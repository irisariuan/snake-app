package com.ariuan.snake

import android.app.AlertDialog
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import kotlin.concurrent.thread

/**
 * Quick Settings tile "Pause Snake". While Snake routes, a tap asks for
 * how long (5 or 30 minutes, 1 hour, until resumed); while paused, a tap
 * resumes. Unavailable while Snake is off. On a locked phone the person
 * unlocks first: a pause turns off every policy and kill switch.
 *
 * developer.android.com/develop/ui/views/quicksettings-tiles: active
 * mode (updated when the app asks), showDialog, unlockAndRun.
 */
class PauseTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        thread(name = "snake-tile") {
            val routing = Snake.routing.value
            val status = if (routing) Pause.status(this) else null
            android.os.Handler(mainLooper).post { show(routing, status) }
        }
    }

    private fun show(routing: Boolean, status: Status?) {
        val paused = status?.paused
        val tile = qsTile ?: return
        tile.label = tr("Pause Snake")
        when {
            !routing -> {
                tile.state = Tile.STATE_UNAVAILABLE
                tile.subtitle = tr("Snake is off")
            }
            paused != null -> {
                tile.state = Tile.STATE_ACTIVE
                tile.subtitle = paused.untilText()
            }
            else -> {
                tile.state = Tile.STATE_INACTIVE
                // The same state the notification shows, in a word or two.
                tile.subtitle = when ((status ?: Status()).summary(routing = true).state) {
                    SnakeState.AT_HOME -> tr("At home")
                    SnakeState.CONNECTING -> tr("Connecting")
                    SnakeState.TROUBLE -> tr("Tunnel problem")
                    else -> tr("Routing")
                }
            }
        }
        tile.stateDescription = tile.subtitle
        tile.updateTile()
    }

    override fun onClick() {
        super.onClick()
        if (!Snake.routing.value) return
        if (qsTile?.state == Tile.STATE_ACTIVE) {
            thread(name = "snake-tile") { Pause.resume(this) }
            return
        }
        if (isSecure) unlockAndRun { ask() } else ask()
    }

    private fun ask() {
        val dialog = AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
            .setTitle(tr("Pause Snake"))
            .setItems(PAUSE_CHOICES.map { it.second }.toTypedArray()) { _, which ->
                val minutes = PAUSE_CHOICES[which].first
                thread(name = "snake-tile") { Pause.pause(this, minutes) }
            }
            .setNegativeButton(tr("Cancel"), null)
            .create()
        dialog.setMessage(null)
        showDialog(dialog)
    }
}
