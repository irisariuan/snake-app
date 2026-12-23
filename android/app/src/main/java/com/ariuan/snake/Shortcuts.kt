package com.ariuan.snake

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.net.VpnService
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import kotlin.concurrent.thread

/**
 * The shortcuts on the app's icon (touch and hold it): turn on, turn off,
 * pause and resume, as in the Mac's and iPhone's Shortcuts.
 */
enum class AppShortcut(val short: String, val long: String, val icon: Int) {
    ON(mark("Turn on"), mark("Turn on Snake"), R.drawable.shortcut_on),
    OFF(mark("Turn off"), mark("Turn off Snake"), R.drawable.shortcut_off),
    PAUSE(mark("Pause"), mark("Pause 30 min"), R.drawable.shortcut_pause),
    RESUME(mark("Resume"), mark("Resume Snake"), R.drawable.shortcut_resume);

    companion object {
        /**
         * Hands them to the launcher, in the app's language. They are made
         * here and not in a resource file, because that could not use the
         * app's own translations.
         */
        fun publish(context: Context) {
            val app = context.applicationContext
            // Android: may take seconds, so not on the main thread.
            thread(name = "snake-shortcuts") {
                val manager = app.getSystemService(ShortcutManager::class.java) ?: return@thread
                val all = entries.take(manager.maxShortcutCountPerActivity).mapIndexed { i, s ->
                    ShortcutInfo.Builder(app, s.name)
                        .setShortLabel(tr(s.short))
                        .setLongLabel(tr(s.long))
                        .setIcon(Icon.createWithResource(app, s.icon))
                        .setRank(i)
                        .setIntent(Intent(app, ShortcutActivity::class.java).setAction(s.name))
                        .build()
                }
                // It refuses before the phone is unlocked for the first time.
                runCatching { manager.dynamicShortcuts = all }
            }
        }
    }
}

/**
 * Does what a shortcut says, with no screen of its own. Not exported: a
 * launcher starts it in Snake's name, and no other app can switch the VPN
 * off through it.
 */
class ShortcutActivity : ComponentActivity() {
    /** Android's question whether Snake may be the VPN. */
    private val askVpn = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == RESULT_OK) SnakeVpnService.start(this)
        else Snake.startError.value = tr("Android did not allow Snake to be the VPN.")
        showApp()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Made again (the phone was turned) while Android asks: once is enough.
        if (savedInstanceState != null) return
        val shortcut = AppShortcut.entries.firstOrNull { it.name == intent?.action } ?: return finish()
        getSystemService(ShortcutManager::class.java)?.let { m -> runCatching { m.reportShortcutUsed(shortcut.name) } }
        when (shortcut) {
            AppShortcut.ON -> turnOn()
            AppShortcut.OFF -> {
                SnakeVpnService.stop(this)
                say(tr("Snake is off"))
                finish()
            }
            AppShortcut.PAUSE -> pause(true)
            AppShortcut.RESUME -> pause(false)
        }
    }

    private fun turnOn() {
        Snake.startError.value = null
        val question = if (Snake.core(this).demo) null else VpnService.prepare(this)
        if (question != null) {
            askVpn.launch(question)
        } else {
            if (!Snake.routing.value) SnakeVpnService.start(this)
            showApp()
        }
    }

    /** The app shows whether it starts, and why not. */
    private fun showApp() {
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        finish()
    }

    private fun pause(on: Boolean) {
        if (!Snake.routing.value) {
            say(tr("Snake is off"))
            return finish()
        }
        val app = applicationContext
        // Shown at once; a refusal says why.
        say(if (on) tr("Paused for 30 minutes") else tr("Resumed"))
        thread(name = "snake-pause") {
            val why = (if (on) Pause.pause(app, 30) else Pause.resume(app)).exceptionOrNull() ?: return@thread
            app.mainExecutor.execute {
                Toast.makeText(app, (if (on) tr("Could not pause. ") else tr("Could not resume. ")) + why.reason, Toast.LENGTH_LONG).show()
            }
        }
        finish()
    }

    private fun say(text: String) = Toast.makeText(applicationContext, text, Toast.LENGTH_SHORT).show()
}
