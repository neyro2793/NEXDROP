package com.nexdrop.nexdrop

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.Uri
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.StatFs
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.documentfile.provider.DocumentFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.net.Inet4Address
import java.net.NetworkInterface
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL = "com.nexdrop.nexdrop/platform"
        private const val TAG = "NEXDROP"
        private const val REQ_SAF_TREE = 5101
        private const val REQ_LOCAL_NETWORK = 5102
        private const val REQ_HOTSPOT_PERMISSION = 5103
        private const val REQ_JOIN_WIFI = 5104
        private const val ACCESS_LOCAL_NETWORK_PERMISSION = "android.permission.ACCESS_LOCAL_NETWORK"
    }

    private data class JoinWifiRequest(
        val ssid: String,
        val passphrase: String,
        val result: MethodChannel.Result
    )

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingSafResult: MethodChannel.Result? = null
    private var pendingLocalNetworkResult: MethodChannel.Result? = null
    private var pendingHotspotPermResult: MethodChannel.Result? = null
    private var pendingJoinWifi: JoinWifiRequest? = null
    private var hotspotReservation: WifiManager.LocalOnlyHotspotReservation? = null
    private var joinNetworkCallback: ConnectivityManager.NetworkCallback? = null
    private var joinedWifiNetwork: Network? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getDeviceModel" -> {
                    val manufacturer = Build.MANUFACTURER.orEmpty().trim()
                    val model = Build.MODEL.orEmpty().trim()
                    val label = if (model.lowercase().startsWith(manufacturer.lowercase())) {
                        model
                    } else {
                        "$manufacturer $model".trim()
                    }
                    result.success(label.ifEmpty { "Android Device" })
                }

                "getSdkInt" -> {
                    result.success(Build.VERSION.SDK_INT)
                }

                "getStorageInfo" -> {
                    try {
                        val stat = StatFs(Environment.getDataDirectory().path)
                        result.success(
                            mapOf(
                                "availableBytes" to stat.availableBytes,
                                "totalBytes" to stat.totalBytes
                            )
                        )
                    } catch (e: Exception) {
                        result.error("STORAGE_ERROR", e.message, null)
                    }
                }

                "getWifiIpAddress" -> {
                    result.success(findBestLocalNetworkInterface())
                }

                "startLocalHotspot" -> {
                    handleStartLocalHotspot(result)
                }

                "stopLocalHotspot" -> {
                    stopHotspotReservation()
                    result.success(true)
                }

                "joinReceiverWifi" -> {
                    handleJoinReceiverWifi(call, result)
                }

                "leaveReceiverWifi" -> {
                    releaseJoinedWifi()
                    result.success(true)
                }

                "openHotspotSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_WIRELESS_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SETTINGS_ERROR", e.message, null)
                    }
                }

                "openWifiSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_WIFI_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SETTINGS_ERROR", e.message, null)
                    }
                }

                "saveToMediaStore" -> {
                    val tempPath = call.argument<String>("tempPath")
                    val displayName = call.argument<String>("displayName")
                    val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                    val kind = call.argument<String>("kind") ?: "document"
                    val safTreeUri = call.argument<String>("safTreeUri")

                    if (tempPath.isNullOrBlank() || displayName.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "tempPath and displayName are required", null)
                        return@setMethodCallHandler
                    }

                    ioExecutor.execute {
                        try {
                            val saved = saveFileToDestination(tempPath, displayName, mimeType, kind, safTreeUri)
                            runOnUiThread { result.success(saved) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("SAVE_FAILED", e.message ?: "Failed to save file", null) }
                        }
                    }
                }

                "openContentUri" -> {
                    val uriStr = call.argument<String>("uri")
                    val filePath = call.argument<String>("filePath")
                    val mimeType = call.argument<String>("mimeType") ?: "*/*"
                    try {
                        val targetUri: Uri = when {
                            !uriStr.isNullOrBlank() -> Uri.parse(uriStr)
                            !filePath.isNullOrBlank() -> FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                File(filePath)
                            )
                            else -> {
                                result.error("INVALID_ARGS", "No URI or filePath provided", null)
                                return@setMethodCallHandler
                            }
                        }

                        val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(targetUri, mimeType)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        val chooser = Intent.createChooser(viewIntent, "Open with")
                        chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(chooser)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("OPEN_FAILED", e.message ?: "No compatible app found", null)
                    }
                }

                "pickSafFolder" -> {
                    if (pendingSafResult != null) {
                        result.error("BUSY", "Folder picker already open", null)
                        return@setMethodCallHandler
                    }
                    pendingSafResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                        )
                    }
                    startActivityForResult(intent, REQ_SAF_TREE)
                }

                "clearSafFolder" -> {
                    val treeUri = call.argument<String>("uri")
                    if (!treeUri.isNullOrBlank()) {
                        try {
                            contentResolver.releasePersistableUriPermission(
                                Uri.parse(treeUri),
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                            )
                        } catch (_: Throwable) {}
                    }
                    result.success(true)
                }

                "startForegroundService" -> {
                    val title = call.argument<String>("title") ?: "NEXDROP Receiver Active"
                    val body = call.argument<String>("body") ?: "Waiting for iPhone uploads"
                    val svcIntent = Intent(this, NexdropForegroundService::class.java).apply {
                        putExtra(NexdropForegroundService.EXTRA_TITLE, title)
                        putExtra(NexdropForegroundService.EXTRA_BODY, body)
                    }
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(svcIntent)
                        } else {
                            startService(svcIntent)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SERVICE_ERROR", e.message, null)
                    }
                }

                "stopForegroundService" -> {
                    try {
                        stopService(Intent(this, NexdropForegroundService::class.java))
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SERVICE_ERROR", e.message, null)
                    }
                }

                "checkLocalNetworkPermission" -> {
                    result.success(getLocalNetworkPermissionStatus())
                }

                "requestLocalNetworkPermission" -> {
                    val current = getLocalNetworkPermissionStatus()
                    if (current == "granted" || current == "not_required") {
                        result.success(current)
                    } else if (pendingLocalNetworkResult != null) {
                        result.error("BUSY", "Permission request already in progress", null)
                    } else {
                        pendingLocalNetworkResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(ACCESS_LOCAL_NETWORK_PERMISSION),
                            REQ_LOCAL_NETWORK
                        )
                    }
                }

                "isIgnoringBatteryOptimizations" -> {
                    val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                    result.success(pm.isIgnoringBatteryOptimizations(packageName))
                }

                "openBatteryOptimizationSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SETTINGS_ERROR", e.message, null)
                    }
                }

                "openAppSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                            data = Uri.fromParts("package", packageName, null)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SETTINGS_ERROR", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun requiredHotspotPermission(): String {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.NEARBY_WIFI_DEVICES
        } else {
            Manifest.permission.ACCESS_FINE_LOCATION
        }
    }

    private fun hasHotspotPermission(): Boolean {
        return ContextCompat.checkSelfPermission(this, requiredHotspotPermission()) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun handleStartLocalHotspot(result: MethodChannel.Result) {
        if (!hasHotspotPermission()) {
            if (pendingHotspotPermResult != null) {
                result.error("BUSY", "Permission prompt already active", null)
                return
            }
            pendingHotspotPermResult = result
            ActivityCompat.requestPermissions(
                this,
                arrayOf(requiredHotspotPermission()),
                REQ_HOTSPOT_PERMISSION
            )
            return
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
            val enabled = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                lm.isLocationEnabled
            } else {
                true
            }
            if (!enabled) {
                result.error(
                    "LOCATION_DISABLED",
                    "Android 10-12 requires Location Services turned ON to start a Direct Wi-Fi Hotspot.",
                    null
                )
                return
            }
        }

        startLocalHotspotInternal(result)
    }

    private fun joinOutcome(ok: Boolean, reason: String? = null): Map<String, Any> =
        mapOf("ok" to ok, "reason" to (reason ?: ""))

    private fun handleJoinReceiverWifi(call: MethodCall, result: MethodChannel.Result) {
        val ssid = call.argument<String>("ssid")?.trim().orEmpty()
        val passphrase = call.argument<String>("passphrase")?.trim().orEmpty()
        if (ssid.isEmpty() || passphrase.length < 8) {
            result.success(joinOutcome(false, "invalid"))
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            // WifiNetworkSpecifier requires Android 10+
            result.success(joinOutcome(false, "unsupported"))
            return
        }
        if (!hasHotspotPermission()) {
            if (pendingJoinWifi != null) {
                result.error("BUSY", "Permission prompt already active", null)
                return
            }
            pendingJoinWifi = JoinWifiRequest(ssid, passphrase, result)
            ActivityCompat.requestPermissions(
                this,
                arrayOf(requiredHotspotPermission()),
                REQ_JOIN_WIFI
            )
            return
        }
        startWifiJoin(ssid, passphrase, result)
    }

    @Suppress("MissingPermission")
    private fun startWifiJoin(
        ssid: String,
        passphrase: String,
        result: MethodChannel.Result
    ) {
        releaseJoinedWifi()
        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        if (!wm.isWifiEnabled) {
            result.success(joinOutcome(false, "wifi_off"))
            return
        }
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        try {
            val specifier = WifiNetworkSpecifier.Builder()
                .setSsid(ssid)
                .setWpa2Passphrase(passphrase)
                .build()
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(specifier)
                .build()

            val callback = object : ConnectivityManager.NetworkCallback() {
                @Volatile
                var finished = false

                override fun onAvailable(network: Network) {
                    if (finished) return
                    finished = true
                    Log.i(TAG, "joinReceiverWifi: onAvailable for $ssid")
                    joinedWifiNetwork = network
                    cm.bindProcessToNetwork(network)
                    mainHandler.post { result.success(joinOutcome(true)) }
                }

                override fun onUnavailable() {
                    if (finished) return
                    finished = true
                    Log.w(TAG, "joinReceiverWifi: onUnavailable for $ssid")
                    releaseJoinedWifi()
                    mainHandler.post { result.success(joinOutcome(false, "unavailable")) }
                }

                override fun onLost(network: Network) {
                    if (joinedWifiNetwork == network) {
                        cm.bindProcessToNetwork(null)
                        joinedWifiNetwork = null
                    }
                }
            }
            joinNetworkCallback = callback
            // 60s window so the user can approve the system Wi-Fi dialog
            cm.requestNetwork(request, callback, 60_000)
        } catch (e: Throwable) {
            Log.w(TAG, "joinReceiverWifi: requestNetwork threw for $ssid", e)
            releaseJoinedWifi()
            result.success(joinOutcome(false, "error"))
        }
    }

    @Suppress("MissingPermission")
    private fun releaseJoinedWifi() {
        try {
            joinNetworkCallback?.let { callback ->
                val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                cm.unregisterNetworkCallback(callback)
            }
        } catch (_: Throwable) {}
        joinNetworkCallback = null
        if (joinedWifiNetwork != null) {
            try {
                val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                cm.bindProcessToNetwork(null)
            } catch (_: Throwable) {}
        }
        joinedWifiNetwork = null
    }

    @Suppress("MissingPermission")
    private fun startLocalHotspotInternal(result: MethodChannel.Result) {
        stopHotspotReservation()
        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager

        // Pin the SoftAp to 2.4 GHz on Android 13+: every phone (including
        // 2.4-only radios) can see and auto-join it. Forcing 5 GHz made the
        // sender's WifiNetworkSpecifier fail with UNKNOWN/onUnavailable.
        // Fall back to standard public startLocalOnlyHotspot if restricted by OEM/OS.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            tryStartBandedLocalHotspot(wm) { fastResult ->
                if (fastResult != null) {
                    result.success(fastResult)
                } else {
                    startDefaultLocalHotspot(wm, result)
                }
            }
        } else {
            startDefaultLocalHotspot(wm, result)
        }
    }

    @Suppress("MissingPermission")
    private fun tryStartBandedLocalHotspot(
        wm: WifiManager,
        onComplete: (Map<String, Any>?) -> Unit
    ) {
        var finished = false
        try {
            val chars = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
            val passChars = "abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"
            val rnd = java.security.SecureRandom()
            val suffix = (1..4).map { chars[rnd.nextInt(chars.length)] }.joinToString("")
            val genSsid = "NEXDROP_$suffix"
            val genPass = (1..12).map { passChars[rnd.nextInt(passChars.length)] }.joinToString("")

            val builderClass = Class.forName("android.net.wifi.SoftApConfiguration\$Builder")
            val builder = builderClass.getDeclaredConstructor().newInstance()
            builderClass.getMethod("setSsid", String::class.java).invoke(builder, genSsid)
            // SECURITY_TYPE_WPA2_PSK = 1
            builderClass.getMethod("setPassphrase", String::class.java, Int::class.javaPrimitiveType)
                .invoke(builder, genPass, 1)
            // BAND_2GHZ = 1
            builderClass.getMethod("setBand", Int::class.javaPrimitiveType).invoke(builder, 1)
            val softApConfig = builderClass.getMethod("build").invoke(builder)

            val startMethod = WifiManager::class.java.getMethod(
                "startLocalOnlyHotspot",
                Class.forName("android.net.wifi.SoftApConfiguration"),
                java.util.concurrent.Executor::class.java,
                WifiManager.LocalOnlyHotspotCallback::class.java
            )

            val executor = ContextCompat.getMainExecutor(this)
            startMethod.invoke(
                wm,
                softApConfig,
                executor,
                object : WifiManager.LocalOnlyHotspotCallback() {
                    override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation) {
                        super.onStarted(reservation)
                        if (finished) {
                            reservation.close()
                            return
                        }
                        hotspotReservation = reservation
                        val (actualSsid, actualPass) = extractHotspotCredentials(reservation)
                        val finalSsid = actualSsid?.takeIf { it.isNotBlank() } ?: genSsid
                        val finalPass = actualPass?.takeIf { it.isNotBlank() } ?: genPass
                        pollHotspotIp(attemptsLeft = 20) { ifaceInfo ->
                            if (finished) return@pollHotspotIp
                            finished = true
                            if (ifaceInfo == null) {
                                stopHotspotReservation()
                                onComplete(null)
                            } else {
                                onComplete(
                                    mapOf(
                                        "ssid" to finalSsid,
                                        "passphrase" to finalPass,
                                        "ip" to ifaceInfo["ip"]!!,
                                        "interfaceName" to ifaceInfo["interfaceName"]!!,
                                        "bandLabel" to "2.4 GHz Direct Wi-Fi"
                                    )
                                )
                            }
                        }
                    }

                    override fun onStopped() {
                        super.onStopped()
                        hotspotReservation = null
                    }

                    override fun onFailed(reason: Int) {
                        super.onFailed(reason)
                        if (!finished) {
                            finished = true
                            stopHotspotReservation()
                            onComplete(null)
                        }
                    }
                }
            )
        } catch (_: Throwable) {
            if (!finished) {
                finished = true
                stopHotspotReservation()
                onComplete(null)
            }
        }
    }

    @Suppress("MissingPermission")
    private fun startDefaultLocalHotspot(wm: WifiManager, result: MethodChannel.Result) {
        var completed = false
        try {
            wm.startLocalOnlyHotspot(
                object : WifiManager.LocalOnlyHotspotCallback() {
                    override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation) {
                        super.onStarted(reservation)
                        if (completed) {
                            reservation.close()
                            return
                        }
                        hotspotReservation = reservation
                        val (ssid, passphrase) = extractHotspotCredentials(reservation)
                        if (ssid.isNullOrBlank() || passphrase.isNullOrBlank()) {
                            completed = true
                            stopHotspotReservation()
                            result.error(
                                "HOTSPOT_CREDENTIALS_ERROR",
                                "Started hotspot but could not read SSID/passphrase.",
                                null
                            )
                            return
                        }

                        pollHotspotIp(attemptsLeft = 20) { ifaceInfo ->
                            if (completed) return@pollHotspotIp
                            completed = true
                            if (ifaceInfo == null) {
                                stopHotspotReservation()
                                result.error(
                                    "HOTSPOT_IP_ERROR",
                                    "Direct Hotspot started, but IPv4 address was not assigned in time.",
                                    null
                                )
                            } else {
                                result.success(
                                    mapOf(
                                        "ssid" to ssid,
                                        "passphrase" to passphrase,
                                        "ip" to ifaceInfo["ip"],
                                        "interfaceName" to ifaceInfo["interfaceName"],
                                        "bandLabel" to "Direct Wi-Fi"
                                    )
                                )
                            }
                        }
                    }

                    override fun onStopped() {
                        super.onStopped()
                        hotspotReservation = null
                    }

                    override fun onFailed(reason: Int) {
                        super.onFailed(reason)
                        if (completed) return
                        completed = true
                        val msg = when (reason) {
                            ERROR_NO_CHANNEL -> "No Wi-Fi channel available. Turn Wi-Fi ON and retry."
                            ERROR_TETHERING_DISALLOWED -> "Hotspot tethering is disallowed by device policy."
                            ERROR_INCOMPATIBLE_MODE -> "Portable Hotspot is already active. Turn it off or use Same Wi-Fi / Hotspot mode."
                            else -> "Could not start Direct Hotspot (code $reason). Ensure Wi-Fi is turned ON."
                        }
                        result.error("HOTSPOT_FAILED", msg, null)
                    }
                },
                mainHandler
            )
        } catch (e: SecurityException) {
            if (!completed) {
                completed = true
                result.error("HOTSPOT_PERMISSION_DENIED", e.message ?: "Missing hotspot permission", null)
            }
        } catch (e: Exception) {
            if (!completed) {
                completed = true
                result.error("HOTSPOT_FAILED", e.message ?: "Failed to start Direct Hotspot", null)
            }
        }
    }

    private fun extractHotspotCredentials(reservation: WifiManager.LocalOnlyHotspotReservation): Pair<String?, String?> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val cfg = reservation.softApConfiguration
            if (cfg != null) {
                val rawSsid = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    cfg.wifiSsid?.bytes?.toString(Charsets.UTF_8)
                } else {
                    @Suppress("DEPRECATION")
                    cfg.ssid
                }
                val cleanSsid = rawSsid?.trim()?.removeSurrounding("\"")
                val passphrase = cfg.passphrase
                if (!cleanSsid.isNullOrBlank() && !passphrase.isNullOrBlank()) {
                    return Pair(cleanSsid, passphrase)
                }
            }
        }
        @Suppress("DEPRECATION")
        val legacy = reservation.wifiConfiguration
        val ssid = legacy?.SSID?.trim()?.removeSurrounding("\"")
        @Suppress("DEPRECATION")
        val key = legacy?.preSharedKey?.trim()?.removeSurrounding("\"")
        return Pair(ssid, key)
    }

    private fun pollHotspotIp(attemptsLeft: Int, onDone: (Map<String, Any>?) -> Unit) {
        val candidate = findHotspotInterfaceOnly()
        if (candidate != null) {
            onDone(candidate)
            return
        }
        if (attemptsLeft <= 0) {
            onDone(null)
            return
        }
        mainHandler.postDelayed({
            pollHotspotIp(attemptsLeft - 1, onDone)
        }, 150)
    }

    private fun findHotspotInterfaceOnly(): Map<String, Any>? {
        try {
            val interfaces = NetworkInterface.getNetworkInterfaces()?.toList() ?: emptyList()
            val fallbacks = mutableListOf<Map<String, Any>>()
            for (iface in interfaces) {
                if (!iface.isUp || iface.isLoopback || iface.isVirtual) continue
                val name = iface.name.lowercase()
                if (name.startsWith("tun") || name.startsWith("ppp") || name.startsWith("rmnet") || name.startsWith("ccmni")) {
                    continue
                }
                for (addr in iface.inetAddresses.toList()) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress && !addr.isLinkLocalAddress) {
                        val host = addr.hostAddress ?: continue
                        val isSoftAp = name.startsWith("ap") ||
                            name.startsWith("swlan") ||
                            name.contains("p2p") ||
                            name.contains("hotspot") ||
                            host.startsWith("192.168.43.") ||
                            host.startsWith("192.168.49.")
                        if (isSoftAp) {
                            return mapOf(
                                "ip" to host,
                                "interfaceName" to iface.name,
                                "isWifi" to true,
                                "isHotspot" to true
                            )
                        }
                        if (name.startsWith("wlan")) {
                            fallbacks.add(
                                mapOf(
                                    "ip" to host,
                                    "interfaceName" to iface.name,
                                    "isWifi" to true,
                                    "isHotspot" to true
                                )
                            )
                        }
                    }
                }
            }
            return fallbacks.firstOrNull()
        } catch (_: Throwable) {}
        return null
    }

    private fun stopHotspotReservation() {
        try {
            hotspotReservation?.close()
        } catch (_: Throwable) {}
        hotspotReservation = null
    }

    private fun getLocalNetworkPermissionStatus(): String {
        if (Build.VERSION.SDK_INT < 36) {
            return "not_required"
        }
        return try {
            packageManager.getPermissionInfo(ACCESS_LOCAL_NETWORK_PERMISSION, 0)
            val granted = ContextCompat.checkSelfPermission(this, ACCESS_LOCAL_NETWORK_PERMISSION) ==
                PackageManager.PERMISSION_GRANTED
            if (granted) "granted" else "denied"
        } catch (_: PackageManager.NameNotFoundException) {
            "not_required"
        } catch (_: Throwable) {
            "not_required"
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_LOCAL_NETWORK) {
            val pending = pendingLocalNetworkResult
            pendingLocalNetworkResult = null
            if (pending != null) {
                val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
                pending.success(if (granted) "granted" else "denied")
            }
        } else if (requestCode == REQ_HOTSPOT_PERMISSION) {
            val pending = pendingHotspotPermResult
            pendingHotspotPermResult = null
            if (pending != null) {
                val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
                if (granted) {
                    handleStartLocalHotspot(pending)
                } else {
                    pending.error(
                        "HOTSPOT_PERMISSION_DENIED",
                        "Nearby Wi-Fi / Location permission is required to create a Direct Wi-Fi Hotspot.",
                        null
                    )
                }
            }
        } else if (requestCode == REQ_JOIN_WIFI) {
            val pending = pendingJoinWifi
            pendingJoinWifi = null
            if (pending != null) {
                val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
                if (granted) {
                    startWifiJoin(pending.ssid, pending.passphrase, pending.result)
                } else {
                    pending.result.success(joinOutcome(false, "permission"))
                }
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_SAF_TREE) {
            val pending = pendingSafResult
            pendingSafResult = null
            if (pending != null) {
                if (resultCode == Activity.RESULT_OK && data?.data != null) {
                    val uri = data.data!!
                    try {
                        contentResolver.takePersistableUriPermission(
                            uri,
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                        )
                    } catch (_: Throwable) {}
                    pending.success(uri.toString())
                } else {
                    pending.success(null)
                }
            }
        }
    }

    private fun findBestLocalNetworkInterface(): Map<String, Any>? {
        // 1. Prefer hotspot interface if active
        findHotspotInterfaceOnly()?.let { softAp ->
            if ((softAp["ip"] as? String)?.startsWith("192.168.43.") == true ||
                (softAp["interfaceName"] as? String)?.lowercase()?.let {
                    it.startsWith("ap") || it.startsWith("swlan")
                } == true
            ) {
                return softAp
            }
        }

        // 2. Check active ConnectivityManager Wi-Fi network
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            for (network in cm.allNetworks) {
                val caps = cm.getNetworkCapabilities(network) ?: continue
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                    val lp = cm.getLinkProperties(network) ?: continue
                    for (linkAddr in lp.linkAddresses) {
                        val addr = linkAddr.address
                        if (addr is Inet4Address && !addr.isLoopbackAddress && !addr.isLinkLocalAddress) {
                            return mapOf(
                                "ip" to (addr.hostAddress ?: continue),
                                "interfaceName" to (lp.interfaceName ?: "wlan0"),
                                "isWifi" to true,
                                "isHotspot" to false
                            )
                        }
                    }
                }
            }
        } catch (_: Throwable) {}

        // 3. Fallback to NetworkInterface scan
        try {
            val interfaces = NetworkInterface.getNetworkInterfaces()?.toList() ?: emptyList()
            val candidates = mutableListOf<Map<String, Any>>()
            for (iface in interfaces) {
                if (!iface.isUp || iface.isLoopback || iface.isVirtual) continue
                val name = iface.name.lowercase()
                if (name.startsWith("tun") || name.startsWith("ppp") || name.startsWith("rmnet") || name.startsWith("ccmni")) {
                    continue
                }
                for (addr in iface.inetAddresses.toList()) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress && !addr.isLinkLocalAddress) {
                        val host = addr.hostAddress ?: continue
                        val isHotspot = name.startsWith("ap") || name.startsWith("swlan") || name.contains("hotspot")
                        val isWifi = name.startsWith("wlan") || isHotspot
                        candidates.add(
                            mapOf(
                                "ip" to host,
                                "interfaceName" to iface.name,
                                "isWifi" to isWifi,
                                "isHotspot" to isHotspot
                            )
                        )
                    }
                }
            }
            return candidates.firstOrNull { (it["isWifi"] as? Boolean) == true } ?: candidates.firstOrNull()
        } catch (_: Throwable) {}

        return null
    }

    private fun saveFileToDestination(
        tempPath: String,
        displayName: String,
        mimeType: String,
        kind: String,
        safTreeUri: String?
    ): Map<String, String> {
        val sourceFile = File(tempPath)
        if (!sourceFile.exists()) {
            throw IllegalStateException("Temporary file missing")
        }

        if (kind == "document" && !safTreeUri.isNullOrBlank()) {
            val treeDoc = DocumentFile.fromTreeUri(this, Uri.parse(safTreeUri))
            if (treeDoc != null && treeDoc.canWrite()) {
                val uniqueName = resolveUniqueSafName(treeDoc, displayName)
                val targetDoc = treeDoc.createFile(mimeType, uniqueName)
                    ?: throw IllegalStateException("Could not create document in selected folder")
                contentResolver.openOutputStream(targetDoc.uri)?.use { out ->
                    FileInputStream(sourceFile).use { input ->
                        input.copyTo(out, 262144)
                    }
                } ?: throw IllegalStateException("Failed to open SAF output stream")
                return mapOf(
                    "uri" to targetDoc.uri.toString(),
                    "savedName" to (targetDoc.name ?: uniqueName),
                    "displayPath" to "Custom Folder/$uniqueName"
                )
            }
        }

        val (collection, relativePath) = when (kind) {
            "image" -> Pair(
                MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),
                "${Environment.DIRECTORY_PICTURES}/NEXDROP"
            )
            "video" -> Pair(
                MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),
                "${Environment.DIRECTORY_MOVIES}/NEXDROP"
            )
            else -> Pair(
                MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),
                "${Environment.DIRECTORY_DOWNLOADS}/NEXDROP"
            )
        }

        val uniqueName = resolveUniqueMediaStoreName(collection, relativePath, displayName)
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, uniqueName)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }

        val itemUri = contentResolver.insert(collection, values)
            ?: throw IllegalStateException("MediaStore insert failed")

        try {
            contentResolver.openOutputStream(itemUri)?.use { out ->
                FileInputStream(sourceFile).use { input ->
                    input.copyTo(out, 262144)
                }
            } ?: throw IllegalStateException("Failed to open MediaStore output stream")

            val publishValues = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            contentResolver.update(itemUri, publishValues, null, null)
        } catch (e: Exception) {
            try {
                contentResolver.delete(itemUri, null, null)
            } catch (_: Throwable) {}
            throw e
        }

        return mapOf(
            "uri" to itemUri.toString(),
            "savedName" to uniqueName,
            "displayPath" to "$relativePath/$uniqueName"
        )
    }

    private fun resolveUniqueSafName(treeDoc: DocumentFile, originalName: String): String {
        if (treeDoc.findFile(originalName) == null) return originalName
        val (base, ext) = splitName(originalName)
        var counter = 1
        while (counter < 1000) {
            val candidate = "$base ($counter)$ext"
            if (treeDoc.findFile(candidate) == null) return candidate
            counter++
        }
        return "${base}_${System.currentTimeMillis()}$ext"
    }

    private fun resolveUniqueMediaStoreName(collection: Uri, relativePath: String, originalName: String): String {
        val (base, ext) = splitName(originalName)
        var candidate = originalName
        var counter = 1
        while (counter < 1000) {
            val selection = "${MediaStore.MediaColumns.RELATIVE_PATH} = ? AND ${MediaStore.MediaColumns.DISPLAY_NAME} = ?"
            val args = arrayOf("$relativePath/", candidate)
            val exists = contentResolver.query(
                collection,
                arrayOf(MediaStore.MediaColumns._ID),
                selection,
                args,
                null
            )?.use { cursor -> cursor.moveToFirst() } ?: false

            if (!exists) return candidate
            candidate = "$base ($counter)$ext"
            counter++
        }
        return "${base}_${System.currentTimeMillis()}$ext"
    }

    private fun splitName(name: String): Pair<String, String> {
        val dot = name.lastIndexOf('.')
        return if (dot > 0 && dot < name.length - 1) {
            Pair(name.substring(0, dot), name.substring(dot))
        } else {
            Pair(name, "")
        }
    }

    override fun onDestroy() {
        stopHotspotReservation()
        ioExecutor.shutdown()
        super.onDestroy()
    }
}
