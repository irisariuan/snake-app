package com.ariuan.snake

import android.content.Intent
import android.net.VpnService
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import com.ariuan.snake.ui.Open
import com.ariuan.snake.ui.SnakeApp
import com.ariuan.snake.ui.SnakeTheme
import com.ariuan.snake.ui.Tab

class MainActivity : ComponentActivity() {
    private val model: AppModel by viewModels()

    /** Android's question whether Snake may be the VPN, for the Turn on shortcut. */
    private val askVpn = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == RESULT_OK) SnakeVpnService.start(this)
        else Snake.startError.value = "Android did not allow Snake to be the VPN."
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // An app shortcut (res/xml/shortcuts.xml) runs once, not again
        // when the activity is made anew (a rotation).
        if (savedInstanceState == null) runShortcut(intent)
        // For pictures of the demo build (CI): open on a page, switched on.
        //   am start -n com.ariuan.snake.demo/com.ariuan.snake.MainActivity --es page policies --ez on true
        val page = Tab.entries.firstOrNull { it.name.equals(intent?.getStringExtra("page"), ignoreCase = true) } ?: Tab.Overview
        if (model.demo && intent?.getBooleanExtra("on", false) == true && savedInstanceState == null) {
            SnakeVpnService.start(this)
        }
        //   ... --ei pause 30 (0: until resumed): paused, for the pictures
        val pause = intent?.getIntExtra("pause", -1) ?: -1
        if (model.demo && pause >= 0 && savedInstanceState == null) {
            kotlin.concurrent.thread { Pause.pause(this, pause) }
        }
        //   ... --es restart tokyo: that tunnel shows "Restarting…", for the pictures
        intent?.getStringExtra("restart")?.takeIf { model.demo && savedInstanceState == null }?.let { id ->
            kotlin.concurrent.thread {
                Snake.core(this).call("POST", "/demo/slow-restart")
                model.restartTunnel(id, id)
            }
        }
        //   ... --es closed Office: that folder of the Policies page shows closed
        intent?.getStringExtra("closed")?.takeIf { model.demo && savedInstanceState == null }?.let { name ->
            getSharedPreferences(com.ariuan.snake.ui.POLICIES_PREFS, MODE_PRIVATE).edit()
                .putStringSet(com.ariuan.snake.ui.CLOSED_FOLDERS, setOf(name)).apply()
        }
        //   ... --ei policy 1 --es tab away | --es screen settings | --es screen router | --es folder Work | --es tunnel <id> | --es screen invite
        val open = intent?.takeIf { model.demo && savedInstanceState == null }?.let {
            Open(it.getIntExtra("policy", 0), it.getStringExtra("tab") ?: "", it.getStringExtra("screen") ?: "", it.getStringExtra("folder") ?: "", it.getStringExtra("router") ?: "", it.getStringExtra("tunnel") ?: "", it.getBooleanExtra("rules", false))
        }?.takeIf { it != Open() }
        setContent {
            SnakeTheme {
                SnakeApp(model, startTab = page, open = open)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        runShortcut(intent)
    }

    /**
     * The app shortcuts: the same actions as the Mac's and iPhone's
     * Shortcuts. Each shows its result at once (the switch and the
     * notification follow the core); a refusal says why in a toast.
     */
    private fun runShortcut(given: Intent?) {
        val intent = given ?: return
        when (intent.action) {
            ACTION_TURN_ON -> {
                Snake.startError.value = null
                val question = if (model.demo) null else VpnService.prepare(this)
                if (question != null) askVpn.launch(question) else SnakeVpnService.start(this)
            }
            ACTION_TURN_OFF -> SnakeVpnService.stop(this)
            ACTION_PAUSE, ACTION_RESUME -> {
                if (!Snake.routing.value) {
                    Toast.makeText(this, "Snake is off", Toast.LENGTH_SHORT).show()
                    return
                }
                val pause = intent.action == ACTION_PAUSE
                kotlin.concurrent.thread(name = "snake-shortcut") {
                    val result = if (pause) Pause.pause(this, 30) else Pause.resume(this)
                    result.exceptionOrNull()?.let { e ->
                        runOnUiThread {
                            Toast.makeText(this, (if (pause) "Could not pause: " else "Could not resume: ") + (e.message ?: "unknown problem"), Toast.LENGTH_LONG).show()
                        }
                    }
                }
            }
            else -> return
        }
        // Handled: a later re-creation of the activity does not run it again.
        intent.action = Intent.ACTION_MAIN
    }

    companion object {
        const val ACTION_TURN_ON = "com.ariuan.snake.action.TURN_ON"
        const val ACTION_TURN_OFF = "com.ariuan.snake.action.TURN_OFF"
        const val ACTION_PAUSE = "com.ariuan.snake.action.PAUSE"
        const val ACTION_RESUME = "com.ariuan.snake.action.RESUME"
    }
}
