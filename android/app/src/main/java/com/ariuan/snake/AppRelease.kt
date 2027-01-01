package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONException
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.time.format.ResolverStyle

/**
 * A version of the Android app on the project's releases page, made by
 * .github/workflows/android-apk.yml. Its tag is "android-" and when it was
 * built, in UTC: "20270101.0331".
 *
 * size: of the APK, in bytes.
 */
data class AppRelease(val number: String, val size: Long) {
    /** The app's versionCode: the same moment, in minutes since 1970. */
    val code: Long = codeOf(number) ?: 0

    val download: String get() = "https://github.com/$REPOSITORY/releases/download/$TAG$number/$FILE"

    companion object {
        private const val REPOSITORY = "irisariuan/snake-app"
        private const val TAG = "android-"
        private const val FILE = "Snake.apk"
        const val LIST = "https://api.github.com/repos/$REPOSITORY/releases?per_page=100"

        /** An app built by hand has versionCode 1, and its own key: no release can replace it. */
        private const val FIRST_CODE = 20_000_000L

        fun isRelease(code: Long): Boolean = code >= FIRST_CODE

        private val shape = Regex("[0-9]{8}\\.[0-9]{4}")
        private val time = DateTimeFormatter.ofPattern("uuuuMMdd.HHmm").withResolverStyle(ResolverStyle.STRICT)

        /** null for anything that is not such a number: it becomes part of an address. */
        fun codeOf(number: String): Long? = try {
            if (shape.matches(number)) LocalDateTime.parse(number, time).toEpochSecond(ZoneOffset.UTC) / 60 else null
        } catch (e: DateTimeParseException) {
            null
        }

        /** The number of an installed app, from its versionCode. */
        fun numberOf(code: Long): String = LocalDateTime.ofEpochSecond(code * 60, 0, ZoneOffset.UTC).format(time)

        /** The newest one in GitHub's answer; null when there is none. */
        fun newest(answer: String): AppRelease? {
            val all = try {
                JSONArray(answer)
            } catch (e: JSONException) {
                throw Exception(tr("GitHub's answer could not be read."))
            }
            return (0 until all.length()).mapNotNull { i ->
                val r = all.optJSONObject(i) ?: return@mapNotNull null
                if (r.optBoolean("draft", true) || r.optBoolean("prerelease", true)) return@mapNotNull null
                val number = r.optString("tag_name").takeIf { it.startsWith(TAG) }?.removePrefix(TAG) ?: return@mapNotNull null
                if (codeOf(number) == null) return@mapNotNull null
                val files = r.optJSONArray("assets") ?: return@mapNotNull null
                val apk = (0 until files.length()).mapNotNull { files.optJSONObject(it) }
                    .firstOrNull { it.optString("name") == FILE && it.optString("state") == "uploaded" } ?: return@mapNotNull null
                val size = apk.optLong("size")
                if (size > 0) AppRelease(number, size) else null
            }.maxByOrNull { it.code }
        }
    }
}
