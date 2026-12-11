package com.favlib.tv.sync

import android.content.Context
import android.net.ConnectivityManager
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import com.favlib.tv.data.FavLog
import java.net.Inet4Address
import java.net.NetworkInterface

/**
 * Advertises the sync server as `_favsync._tcp` with TXT id/h/p (tv/SYNC.md), holding a
 * Wi-Fi multicast lock while registered so mDNS queries reach the device on chips that filter multicast.
 */
class NsdAdvertiser(context: Context) {

    private val app = context.applicationContext
    private val nsd: NsdManager? = app.getSystemService(Context.NSD_SERVICE) as? NsdManager
    private val wifi: WifiManager? = app.getSystemService(Context.WIFI_SERVICE) as? WifiManager

    private var listener: NsdManager.RegistrationListener? = null
    private var registeredFor: String? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    @Synchronized
    fun register(tvId: String, host: String, port: Int) {
        val mgr = nsd ?: return
        val sig = "$tvId|$host|$port"
        if (listener != null && registeredFor == sig) return
        unregister()

        val info = NsdServiceInfo()
        info.serviceName = "FavoritesTV-" + tvId.take(6)
        info.serviceType = SERVICE_TYPE
        info.port = port
        info.setAttribute("id", tvId)
        info.setAttribute("h", host)
        info.setAttribute("p", port.toString())

        val l = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(serviceInfo: NsdServiceInfo) {
                FavLog.i("nsd registered as ${serviceInfo.serviceName}")
            }

            override fun onRegistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                FavLog.w("nsd registration failed: $errorCode")
                forget(this)
            }

            override fun onServiceUnregistered(serviceInfo: NsdServiceInfo) {
                FavLog.i("nsd unregistered")
            }

            override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                FavLog.w("nsd unregistration failed: $errorCode")
            }
        }
        try {
            acquireLock()
            mgr.registerService(info, NsdManager.PROTOCOL_DNS_SD, l)
            listener = l
            registeredFor = sig
        } catch (t: Throwable) {
            FavLog.w("nsd register threw", t)
            releaseLock()
        }
    }

    @Synchronized
    fun unregister() {
        val l = listener
        listener = null
        registeredFor = null
        if (l != null) {
            try {
                nsd?.unregisterService(l)
            } catch (t: Throwable) {
                // Not registered (e.g. registration failed earlier): nothing to undo.
                FavLog.w("nsd unregister threw", t)
            }
        }
        releaseLock()
    }

    @Synchronized
    private fun forget(l: NsdManager.RegistrationListener) {
        if (listener === l) {
            listener = null
            registeredFor = null
            releaseLock()
        }
    }

    private fun acquireLock() {
        if (multicastLock?.isHeld == true) return
        try {
            val lock = multicastLock ?: wifi?.createMulticastLock("favsync")?.also {
                it.setReferenceCounted(false)
                multicastLock = it
            }
            lock?.acquire()
        } catch (t: Throwable) {
            FavLog.w("multicast lock failed", t)
        }
    }

    private fun releaseLock() {
        try {
            val lock = multicastLock
            if (lock != null && lock.isHeld) lock.release()
        } catch (t: Throwable) {
            FavLog.w("multicast unlock failed", t)
        }
    }

    companion object {
        const val SERVICE_TYPE = "_favsync._tcp"
    }
}

/** The device's current IPv4 on the home network. */
object NetAddr {
    fun currentIPv4(context: Context): String? {
        try {
            val cm = context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val network = cm?.activeNetwork
            if (cm != null && network != null) {
                val lp = cm.getLinkProperties(network)
                val addr = lp?.linkAddresses
                    ?.map { it.address }
                    ?.firstOrNull { it is Inet4Address && !it.isLoopbackAddress && !it.isLinkLocalAddress }
                if (addr != null) return addr.hostAddress
            }
        } catch (t: Throwable) {
            FavLog.w("link properties lookup failed", t)
        }
        return fromInterfaces()
    }

    /** Fallback: first up, non-loopback interface with a private IPv4 (wlan/eth preferred). */
    private fun fromInterfaces(): String? {
        return try {
            val candidates = ArrayList<Pair<String, String>>()
            val ifaces = NetworkInterface.getNetworkInterfaces() ?: return null
            for (ni in ifaces.toList()) {
                if (!ni.isUp || ni.isLoopback) continue
                for (a in ni.inetAddresses.toList()) {
                    if (a is Inet4Address && !a.isLoopbackAddress && a.isSiteLocalAddress) {
                        val host = a.hostAddress ?: continue
                        candidates.add(ni.name to host)
                    }
                }
            }
            candidates.firstOrNull { it.first.startsWith("wlan") || it.first.startsWith("eth") }?.second
                ?: candidates.firstOrNull()?.second
        } catch (t: Throwable) {
            FavLog.w("interface lookup failed", t)
            null
        }
    }
}
