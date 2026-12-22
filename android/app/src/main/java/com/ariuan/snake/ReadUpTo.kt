package com.ariuan.snake

import java.io.ByteArrayOutputStream
import java.io.InputStream

/**
 * What is left of the stream, limit bytes at most. (InputStream.readNBytes
 * exists only from Android 13, API 33.)
 */
internal fun InputStream.readUpTo(limit: Int): ByteArray {
    val out = ByteArrayOutputStream()
    val part = ByteArray(1 shl 16)
    while (out.size() < limit) {
        val n = read(part, 0, minOf(part.size, limit - out.size()))
        if (n < 0) break
        out.write(part, 0, n)
    }
    return out.toByteArray()
}
