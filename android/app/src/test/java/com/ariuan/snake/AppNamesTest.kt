package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Test

class AppNamesTest {
    @Test
    fun asksTheSystemOncePerApp() {
        var asked = 0
        val names = AppNames { asked++; "app$it" }
        assertEquals("app10001", names.of(10001))
        assertEquals("app10001", names.of(10001))
        assertEquals("app10002", names.of(10002))
        assertEquals(2, asked)
    }

    @Test
    fun asksAgainAfterAppsChanged() {
        var path = "/data/app/one/base.apk"
        val names = AppNames { "com.example\t$path" }
        assertEquals("com.example\t/data/app/one/base.apk", names.of(10001))
        // An update moved the APK.
        path = "/data/app/two/base.apk"
        assertEquals("com.example\t/data/app/one/base.apk", names.of(10001))
        names.forget()
        assertEquals("com.example\t/data/app/two/base.apk", names.of(10001))
    }

    @Test
    fun anAnswerFromBeforeAChangeIsNotKept() {
        var name = "old"
        lateinit var names: AppNames
        var changeWhileAsking = true
        names = AppNames {
            val answer = name
            if (changeWhileAsking) {
                // The app changes and the system says so while this
                // call is still on its way back with the old answer.
                changeWhileAsking = false
                name = "new"
                names.forget()
            }
            answer
        }
        assertEquals("old", names.of(10001))
        assertEquals("new", names.of(10001))
    }
}
