package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class AppReleaseTest {
    @Test
    fun theNumberIsTheVersionCode() {
        // date -u -d "2027-01-01 03:31" +%s, in minutes, as android-apk.yml makes it.
        assertEquals(1798774260L / 60, AppRelease.codeOf("20270101.0331"))
        assertEquals("20270101.0331", AppRelease.numberOf(1798774260L / 60))
        for (bad in listOf("", "1", "0.10.0", "20270101", "20270101.033", "20270101.03311", "20271301.0331", "20270230.0331", "20270101.2460", "20270101.0331/", "２０２７０１０１.0331")) {
            assertNull(bad, AppRelease.codeOf(bad))
        }
        assertFalse(AppRelease.isRelease(1))
        assertTrue(AppRelease.isRelease(1798774260L / 60))
    }

    private fun entry(tag: String, draft: Boolean = false, pre: Boolean = false, file: String = "Snake.apk", state: String = "uploaded", size: Long = 5) =
        """{"tag_name":"$tag","draft":$draft,"prerelease":$pre,"assets":[{"name":"$file","state":"$state","size":$size}]}"""

    private fun newest(vararg entries: String) = AppRelease.newest(entries.joinToString(",", "[", "]"))?.number

    @Test
    fun theNewestOfAndroidsReleases() {
        assertNull(newest())
        assertEquals("20261226.0800", newest(entry("android-20261225.1130"), entry("android-20261226.0800"), entry("android-20261226.0700")))
        assertEquals(
            "20261225.1130",
            newest(
                entry("android-20261225.1130"), entry("android-20261226.0800", draft = true), entry("android-20261226.0800", pre = true),
                entry("android-20261226.0800", file = "Other.apk"), entry("android-20261226.0800", state = "starter"), entry("android-20261226.0800", size = 0),
                entry("mac-20261226.0800"), entry("20261226.0800"), entry("android-9.9"),
            ),
        )
        assertThrows(Exception::class.java) { AppRelease.newest("{}") }
        assertEquals(
            "https://github.com/irisariuan/snake-app/releases/download/android-20261226.0800/Snake.apk",
            AppRelease("20261226.0800", 5).download,
        )
    }

    @Test
    fun onceADay() {
        val day = 86_400_000L
        assertTrue(AppUpdater.due(null, 5))
        assertFalse(AppUpdater.due(10, 10 + day - 1))
        assertTrue(AppUpdater.due(10, 10 + day))
        // The clock was set back.
        assertTrue(AppUpdater.due(10, 9))
    }
}
