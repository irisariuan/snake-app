package com.ariuan.snake

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.ext.SdkExtensions
import kotlinx.coroutines.delay
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import java.net.Inet4Address
import kotlin.coroutines.resume

// Finding snakey servers that wait for a device (pairing by icons)
// with Android's own DNS-SD (NsdManager) instead of the core's Multicast
// DNS query: the core's sockets sit behind the VPN while Snake routes, and
// the system service does the same job outside it.
//
// developer.android.com, NsdManager: "Example finding and resolving a
// single service" (discoverServices, then resolveService; a Wi-Fi
// multicast lock only before Tiramisu extension 7). Local network access:
// the app targets SDK 36, so INTERNET is enough; ACCESS_LOCAL_NETWORK is
// needed only once it targets 37 ("Local network permission").

/** A snakey server on this network that waits for a device. */
data class PairServer(val name: String, val addr: String)

object PairNearby {
    /** The DNS-SD type of a waiting server (snakey-protocol snakey/pair). */
    const val SERVICE_TYPE = "_snakey-pair._tcp"

    /** Of a computer that waits for a device to manage it (snake-core control). */
    const val CONTROL_TYPE = "_snake-control._tcp"

    /** Of a home device that waits for a device to sync with. */
    const val SYNC_TYPE = "_snake-sync._tcp"

    /** Servers that answer within waitMs, each with an IPv4 address and port. */
    suspend fun find(context: Context, type: String = SERVICE_TYPE, waitMs: Long = 2500): List<PairServer> {
        val nsd = context.getSystemService(NsdManager::class.java) ?: return emptyList()
        val oldStack = SdkExtensions.getExtensionVersion(Build.VERSION_CODES.TIRAMISU) < 7
        val lock = if (oldStack) {
            context.applicationContext.getSystemService(WifiManager::class.java)?.createMulticastLock("snake-pair")?.apply {
                setReferenceCounted(false)
                acquire()
            }
        } else {
            null
        }
        try {
            val found = browse(nsd, type, waitMs)
            val out = mutableListOf<PairServer>()
            // One resolve at a time: older systems refuse a second one while
            // the first runs.
            for (info in found) {
                val addr = withTimeoutOrNull(3000) { resolve(nsd, info) } ?: continue
                if (out.none { it.addr == addr }) out += PairServer(info.serviceName, addr)
            }
            return out
        } finally {
            lock?.release()
        }
    }

    private suspend fun browse(nsd: NsdManager, type: String, waitMs: Long): List<NsdServiceInfo> {
        val found = java.util.Collections.synchronizedList(mutableListOf<NsdServiceInfo>())
        val failed = java.util.concurrent.atomic.AtomicReference<Int?>(null)
        val listener = object : NsdManager.DiscoveryListener {
            override fun onServiceFound(info: NsdServiceInfo) {
                synchronized(found) {
                    if (found.none { it.serviceName == info.serviceName }) found += info
                }
            }
            override fun onServiceLost(info: NsdServiceInfo) {
                synchronized(found) { found.removeAll { it.serviceName == info.serviceName } }
            }
            override fun onStartDiscoveryFailed(type: String, err: Int) { failed.set(err) }
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onStopDiscoveryFailed(type: String, err: Int) {}
        }
        nsd.discoverServices(type, NsdManager.PROTOCOL_DNS_SD, listener)
        try {
            delay(waitMs)
        } finally {
            if (failed.get() == null) {
                try {
                    nsd.stopServiceDiscovery(listener)
                } catch (_: IllegalArgumentException) {
                }
            }
        }
        failed.get()?.let { throw IllegalStateException(tr("Looking on this network failed (error {0}).", it)) }
        return synchronized(found) { found.toList() }
    }

    @Suppress("DEPRECATION") // resolveService works on every version this app runs on (API 31+).
    private suspend fun resolve(nsd: NsdManager, info: NsdServiceInfo): String? = suspendCancellableCoroutine { cont ->
        val listener = object : NsdManager.ResolveListener {
            override fun onServiceResolved(r: NsdServiceInfo) {
                val v4 = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    r.hostAddresses.firstOrNull { it is Inet4Address }
                } else {
                    r.host?.takeIf { it is Inet4Address }
                }
                if (cont.isActive) cont.resume(v4?.let { "${it.hostAddress}:${r.port}" })
            }
            override fun onResolveFailed(r: NsdServiceInfo, err: Int) {
                if (cont.isActive) cont.resume(null)
            }
        }
        nsd.resolveService(info, listener)
        cont.invokeOnCancellation {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                try {
                    nsd.stopServiceResolution(listener)
                } catch (_: IllegalArgumentException) {
                }
            }
        }
    }
}
