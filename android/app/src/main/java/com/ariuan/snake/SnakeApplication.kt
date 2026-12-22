package com.ariuan.snake

import android.app.Application
import android.content.res.Configuration

class SnakeApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        Phrasebook.load(this)
    }

    /** The phone's or the app's language changed (Settings); the screens are made again after this. */
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        Phrasebook.load(this)
    }
}
