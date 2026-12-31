package com.ariuan.snake

import com.ariuan.snake.core.mobile.Core
import com.ariuan.snake.core.mobile.Host
import com.ariuan.snake.core.mobile.Mobile
import java.io.File

/** The Go core, bound by gomobile (app/libs/snakecore.aar). */
object CoreFactory {
    fun create(dir: File, host: CoreHost): CoreApi = GoCore(dir, host)
}

private class GoCore(dir: File, host: CoreHost) : CoreApi {
    private val core: Core = Mobile.open(dir.absolutePath, object : Host {
        override fun protect(fd: Int): Boolean = host.protect(fd)

        override fun app(protocol: Int, srcIP: String?, srcPort: Int, dstIP: String?, dstPort: Int): String =
            host.app(protocol, srcIP ?: "", srcPort, dstIP ?: "", dstPort)

        override fun gateway(): String = host.gateway()

        override fun resolvers(): String = host.resolvers()

        override fun log(line: String?) = host.log(line ?: "")
    })

    override val demo: Boolean get() = false
    override val version: String get() = Mobile.version()

    override fun call(method: String, path: String, body: String?): ApiResult {
        val r = core.call(method, path, body?.toByteArray())
        return ApiResult(r.status.toInt(), String(r.body ?: ByteArray(0)))
    }

    override fun tunSetup(): String = Mobile.tunSetup()

    override fun start(tunFd: Int) = core.start(tunFd)

    override fun stop() = core.stop()

    override val running: Boolean get() = core.running()

    override fun networkChanged() = core.networkChanged()

    override fun setNetworks(networks: String) = core.setNetworks(networks)

    override fun setOnline(online: Boolean) = core.setOnline(online)

    override fun setMetered(metered: Boolean) = core.setMetered(metered)

    override fun setZone(name: String, ahead: Int) = core.setZone(name, ahead)
}
