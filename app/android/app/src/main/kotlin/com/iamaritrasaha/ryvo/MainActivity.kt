package com.iamaritrasaha.ryvo

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.util.ArrayDeque
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors

/**
 * Hosts two native Android channels (zero location or camera permissions):
 *  1. `com.iamaritrasaha.ryvo/discovery` — NSD (mDNS) browsing `_esphomelib._tcp.`,
 *     `_ryvo._tcp.` (secrets-free public node), and `_http._tcp.`.
 *  2. `com.iamaritrasaha.ryvo/wifi_setup` — Android 10+ `WifiNetworkSpecifier`
 *     to join a board's WPA2 setup hotspot and bind HTTP traffic to it.
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val DISCOVERY_CHANNEL = "com.iamaritrasaha.ryvo/discovery"
        private const val WIFI_SETUP_CHANNEL = "com.iamaritrasaha.ryvo/wifi_setup"
        private const val ESPHOME_SERVICE_TYPE = "_esphomelib._tcp."
        private const val RYVO_SERVICE_TYPE = "_ryvo._tcp."
        private const val HTTP_SERVICE_TYPE = "_http._tcp."
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val resolveExecutor = Executors.newSingleThreadExecutor()
    private var discoveryChannel: MethodChannel? = null
    private var nsdManager: NsdManager? = null
    private var connectivityManager: ConnectivityManager? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    @Volatile
    private var discovering = false
    private val discoveryListeners = CopyOnWriteArrayList<NsdManager.DiscoveryListener>()
    private val activeCallbacks = CopyOnWriteArrayList<NsdManager.ServiceInfoCallback>()

    private var hotspotCallback: ConnectivityManager.NetworkCallback? = null

    // Serialized resolve queue for Android < 14 (API < 34) where concurrent resolveService fails.
    private val resolveQueue = ArrayDeque<NsdServiceInfo>()
    private var resolvingLegacy = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        nsdManager = getSystemService(Context.NSD_SERVICE) as? NsdManager
        connectivityManager =
            applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DISCOVERY_CHANNEL)
        discoveryChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startDiscovery" -> {
                    startDiscovery()
                    result.success(null)
                }
                "stopDiscovery" -> {
                    stopDiscovery()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WIFI_SETUP_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "joinHotspot" -> {
                        val ssid = call.argument<String>("ssid")?.trim().orEmpty()
                        val passphrase = call.argument<String>("passphrase").orEmpty()
                        joinHotspot(ssid, passphrase, result)
                    }
                    "leaveHotspot" -> {
                        leaveHotspot()
                        result.success(null)
                    }
                    "openWifiSettings" -> {
                        try {
                            val intent = Intent(Settings.ACTION_WIFI_SETTINGS)
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        leaveHotspot()
        stopDiscovery()
        resolveExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun joinHotspot(ssid: String, passphrase: String, result: MethodChannel.Result) {
        if (ssid.isEmpty() || passphrase.length < 8) {
            result.success(mapOf("ok" to false, "error" to "invalid_credentials"))
            return
        }
        val cm = connectivityManager
        if (cm == null) {
            result.success(mapOf("ok" to false, "error" to "unavailable"))
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.success(mapOf("ok" to false, "error" to "manual_required"))
            return
        }

        leaveHotspot()

        val specifier = WifiNetworkSpecifier.Builder()
            .setSsid(ssid)
            .setWpa2Passphrase(passphrase)
            .build()
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(specifier)
            .build()

        var replied = false
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                cm.bindProcessToNetwork(network)
                mainHandler.post {
                    if (!replied) {
                        replied = true
                        result.success(mapOf("ok" to true, "bound" to true))
                    }
                }
            }

            override fun onUnavailable() {
                mainHandler.post {
                    if (!replied) {
                        replied = true
                        result.success(mapOf("ok" to false, "error" to "unavailable"))
                    }
                }
            }

            override fun onLost(network: Network) {
                cm.bindProcessToNetwork(null)
            }
        }
        hotspotCallback = callback
        try {
            cm.requestNetwork(request, callback, 30000)
        } catch (_: SecurityException) {
            hotspotCallback = null
            result.success(mapOf("ok" to false, "error" to "manual_required"))
        } catch (_: Exception) {
            hotspotCallback = null
            result.success(mapOf("ok" to false, "error" to "unavailable"))
        }
    }

    private fun leaveHotspot() {
        val cm = connectivityManager ?: return
        try {
            cm.bindProcessToNetwork(null)
        } catch (_: Exception) {}
        val cb = hotspotCallback
        hotspotCallback = null
        if (cb != null) {
            try {
                cm.unregisterNetworkCallback(cb)
            } catch (_: Exception) {}
        }
    }

    private fun startDiscovery() {
        stopDiscovery()
        val manager = nsdManager ?: run {
            emitError("Network discovery service unavailable on this device.")
            return
        }

        acquireMulticastLock()
        discovering = true

        startBrowse(manager, ESPHOME_SERVICE_TYPE)
        startBrowse(manager, RYVO_SERVICE_TYPE)
        startBrowse(manager, HTTP_SERVICE_TYPE)
    }

    private fun startBrowse(manager: NsdManager, serviceType: String) {
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {}

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                if (!discovering) return
                resolveService(manager, serviceInfo)
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) {
                if (!discovering) return
                mainHandler.post {
                    discoveryChannel?.invokeMethod(
                        "onServiceLost",
                        mapOf(
                            "serviceName" to serviceInfo.serviceName,
                            "serviceType" to serviceInfo.serviceType,
                        )
                    )
                }
            }

            override fun onDiscoveryStopped(serviceType: String) {}

            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                emitError("Discovery failed ($serviceType, error $errorCode).")
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
        }

        discoveryListeners.add(listener)
        try {
            manager.discoverServices(serviceType, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (e: Exception) {
            emitError("Could not start discovery for $serviceType: ${e.message ?: "unknown error"}")
        }
    }

    private fun resolveService(manager: NsdManager, serviceInfo: NsdServiceInfo) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val callback = object : NsdManager.ServiceInfoCallback {
                override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {}

                override fun onServiceUpdated(updated: NsdServiceInfo) {
                    if (!discovering) return
                    emitResolved(updated)
                }

                override fun onServiceLost() {
                    if (!discovering) return
                    mainHandler.post {
                        discoveryChannel?.invokeMethod(
                            "onServiceLost",
                            mapOf(
                                "serviceName" to serviceInfo.serviceName,
                                "serviceType" to serviceInfo.serviceType,
                            )
                        )
                    }
                }

                override fun onServiceInfoCallbackUnregistered() {}
            }
            activeCallbacks.add(callback)
            try {
                manager.registerServiceInfoCallback(serviceInfo, resolveExecutor, callback)
            } catch (_: Exception) {
                // Ignore transient registration errors for vanishing services.
            }
        } else {
            synchronized(resolveQueue) {
                resolveQueue.addLast(serviceInfo)
                drainLegacyResolveQueue(manager)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun drainLegacyResolveQueue(manager: NsdManager) {
        if (resolvingLegacy || !discovering) return
        val next = resolveQueue.pollFirst() ?: return
        resolvingLegacy = true
        try {
            manager.resolveService(next, object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                    synchronized(resolveQueue) {
                        resolvingLegacy = false
                        drainLegacyResolveQueue(manager)
                    }
                }

                override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
                    if (discovering) emitResolved(serviceInfo)
                    synchronized(resolveQueue) {
                        resolvingLegacy = false
                        drainLegacyResolveQueue(manager)
                    }
                }
            })
        } catch (_: Exception) {
            resolvingLegacy = false
            drainLegacyResolveQueue(manager)
        }
    }

    private fun emitResolved(info: NsdServiceInfo) {
        val ipv4: String? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            info.hostAddresses
                .firstOrNull { it is Inet4Address && !it.isLoopbackAddress }
                ?.hostAddress
                ?: info.hostAddresses.firstOrNull()?.hostAddress
        } else {
            @Suppress("DEPRECATION")
            info.host?.hostAddress
        }

        val txt = mutableMapOf<String, String>()
        info.attributes?.forEach { (key, value) ->
            if (value != null) {
                txt[key] = String(value, Charsets.UTF_8)
            }
        }

        val payload = mapOf<String, Any?>(
            "serviceName" to info.serviceName,
            "serviceType" to info.serviceType,
            "ip" to ipv4,
            "port" to info.port,
            "txt" to txt,
        )

        mainHandler.post {
            discoveryChannel?.invokeMethod("onServiceFound", payload)
        }
    }

    private fun stopDiscovery() {
        discovering = false
        val manager = nsdManager
        if (manager != null) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                activeCallbacks.forEach { cb ->
                    try {
                        manager.unregisterServiceInfoCallback(cb)
                    } catch (_: Exception) {}
                }
            }
            activeCallbacks.clear()

            discoveryListeners.forEach { listener ->
                try {
                    manager.stopServiceDiscovery(listener)
                } catch (_: Exception) {}
            }
        }
        discoveryListeners.clear()
        synchronized(resolveQueue) {
            resolveQueue.clear()
            resolvingLegacy = false
        }
        releaseMulticastLock()
    }

    private fun acquireMulticastLock() {
        try {
            if (multicastLock == null) {
                val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                multicastLock = wifi?.createMulticastLock("ryvo_mdns_lock")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (multicastLock?.isHeld == false) {
                multicastLock?.acquire()
            }
        } catch (_: Exception) {
            // Non-fatal: manual IP and .local hostname still work.
        }
    }

    private fun releaseMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        } catch (_: Exception) {}
    }

    private fun emitError(message: String) {
        mainHandler.post {
            discoveryChannel?.invokeMethod("onDiscoveryError", message)
        }
    }
}
