package com.ariuan.snake

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import com.ariuan.snake.ui.Open
import com.ariuan.snake.ui.SnakeApp
import com.ariuan.snake.ui.SnakeTheme
import com.ariuan.snake.ui.Tab

class MainActivity : ComponentActivity() {
    private val model: AppModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Phrasebook.load(this)
        AppUpdater.open(this)
        if (savedInstanceState == null) AppUpdater.back(this, anew = true)
        // Each time: a new language changes their words.
        AppShortcut.publish(this)
        enableEdgeToEdge()
        // For pictures of the demo build (CI): open on a page, switched on.
        //   am start -n com.ariuan.snake.demo/com.ariuan.snake.MainActivity --es page policies --ez on true
        val page = Tab.entries.firstOrNull { it.name.equals(intent?.getStringExtra("page"), ignoreCase = true) } ?: Tab.Overview
        if (model.demo && intent?.getBooleanExtra("on", false) == true && savedInstanceState == null) {
            SnakeVpnService.start(this)
        }
        // After Restart: routing on again if it was on.
        if (savedInstanceState == null) Restart.resumeIfAsked(this)
        //   ... --ez relaunch true: restarts after two seconds (the new process does not get it)
        if (model.demo && intent?.getBooleanExtra("relaunch", false) == true && savedInstanceState == null) {
            window.decorView.postDelayed({ Restart.now(this) }, 2000)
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
        //   ... --es follow allowed | waiting: the first saved router is followed, or was asked
        intent?.getStringExtra("follow")?.takeIf { model.demo && savedInstanceState == null }?.let { state ->
            kotlin.concurrent.thread { Snake.core(this).call("POST", "/demo/follow/$state") }
        }
        //   ... --es sync on | key: the phone syncs, or lacks the key
        intent?.getStringExtra("sync")?.takeIf { model.demo && savedInstanceState == null }?.let { state ->
            kotlin.concurrent.thread { Snake.core(this).call("POST", "/demo/sync/$state") }
        }
        //   ... --es closed Office: that folder of the Policies page shows closed
        intent?.getStringExtra("closed")?.takeIf { model.demo && savedInstanceState == null }?.let { name ->
            getSharedPreferences(com.ariuan.snake.ui.POLICIES_PREFS, MODE_PRIVATE).edit()
                .putStringSet(com.ariuan.snake.ui.CLOSED_FOLDERS, setOf(name)).apply()
        }
        //   ... --ei policy 1 --es tab mitm | --es exit e1 | --es screen settings | --es screen router | --es folder Work | --es tunnel <id> | --es screen invite
        val open = intent?.takeIf { model.demo && savedInstanceState == null }?.let {
            Open(it.getIntExtra("policy", 0), it.getStringExtra("tab") ?: "", it.getStringExtra("screen") ?: "", it.getStringExtra("folder") ?: "", it.getStringExtra("exit") ?: "", it.getStringExtra("tunnel") ?: "", it.getBooleanExtra("rules", false))
        }?.takeIf { it != Open() }
        setContent {
            SnakeTheme {
                SnakeApp(model, startTab = page, open = open)
            }
        }
    }
}
