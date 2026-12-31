package com.shadowtag.shadowtag

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.bluetooth.BluetoothManager
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.BluetoothLeAdvertiser
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import java.nio.charset.StandardCharsets
import java.util.UUID
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.DistanceRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.TotalCaloriesBurnedRecord
import androidx.health.connect.client.records.metadata.Metadata
import androidx.health.connect.client.units.Energy
import androidx.health.connect.client.units.Length
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.time.Instant
import java.time.ZoneOffset

class MainActivity : FlutterActivity() {
    private val channelName = "com.shadowtag.app/lockscreen"
    private val fitnessChannelName = "com.shadowtag.app/fitness"
    private val updaterChannelName = "com.shadowtag.app/updater"
    private val displayChannelName = "com.shadowtag.app/display"
    private val iconChannelName = "com.shadowtag.app/icon"
    private val bleChannelName = "com.shadowtag.app/ble"
    private val bleServiceUuid = ParcelUuid(UUID.fromString("0000F57A-0000-1000-8000-00805F9B34FB"))
    private val notifChannelId = "shadowtag_tag_code"
    private val notifId = 4201
    private val reqPostNotif = 4202
    private val reqHealthConnect = 4203

    private var pendingHcPermResult: MethodChannel.Result? = null
    private var fitnessChannel: MethodChannel? = null
    private var bleAdvertiser: BluetoothLeAdvertiser? = null
    private var bleAdvertiseCallback: AdvertiseCallback? = null
    private var bleScanner: BluetoothLeScanner? = null
    private var bleScanCallback: ScanCallback? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val activityScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var pendingNotification: Triple<String, String, ByteArray?>? = null

    private val hcPermissions = setOf(
        HealthPermission.getWritePermission(ExerciseSessionRecord::class),
        HealthPermission.getWritePermission(DistanceRecord::class),
        HealthPermission.getWritePermission(TotalCaloriesBurnedRecord::class)
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
    }

    override fun onDestroy() {
        stopBleAdvertising()
        stopBleScan()
        activityScope.cancel()
        val pending = pendingHcPermResult
        pendingHcPermResult = null
        try {
            pending?.success(false)
        } catch (_: Throwable) {}
        fitnessChannel = null
        super.onDestroy()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        window?.decorView?.post { applySavedRefreshRate() }
    }

    private fun cleanupCachedUpdateApk() {
        try {
            for (rel in listOf(
                "updates/shadowtag_update.apk",
                "updates/shadowtag_update.tag",
                "shadowtag_update.apk"
            )) {
                val cached = File(cacheDir, rel)
                if (cached.exists()) {
                    cached.delete()
                }
            }
        } catch (_: Throwable) {}
    }

    private fun clearAppCaches() {
        fun deleteChildren(dir: File?) {
            if (dir == null || !dir.exists()) return
            dir.listFiles()?.forEach { child ->
                try {
                    child.deleteRecursively()
                } catch (_: Throwable) {}
            }
        }
        try {
            deleteChildren(cacheDir)
            deleteChildren(externalCacheDir)
        } catch (_: Throwable) {}
    }

    override fun onResume() {
        super.onResume()
        window?.decorView?.post { applySavedRefreshRate() }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            window?.decorView?.post { applySavedRefreshRate() }
        }
    }

    private fun applySavedRefreshRate() {
        try {
            val savedHz = getSharedPreferences("shadowtag_display_prefs", Context.MODE_PRIVATE)
                .getInt("target_hz", 120)
            applyRefreshRate(savedHz)
        } catch (_: Throwable) {}
    }

    private fun safeDisplay(): android.view.Display? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val d = display
                if (d != null) return d
            } catch (_: Throwable) {
                // On some Android 11 ROMs, getDisplay() throws before window attach.
            }
        }
        return try {
            @Suppress("DEPRECATION")
            windowManager?.defaultDisplay
        } catch (_: Throwable) {
            null
        }
    }

    private fun getSupportedRefreshRates(): List<Int> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return listOf(60)
        return try {
            val disp = safeDisplay() ?: return listOf(60)
            val current = disp.mode
            val rates = disp.supportedModes
                .filter {
                    it.physicalWidth == current.physicalWidth &&
                        it.physicalHeight == current.physicalHeight
                }
                .map { kotlin.math.round(it.refreshRate).toInt() }
                .distinct()
                .sorted()
            if (rates.isNotEmpty()) rates else listOf(60)
        } catch (_: Throwable) {
            listOf(60)
        }
    }

    private fun findSurfaceView(view: android.view.View?): android.view.SurfaceView? {
        if (view is android.view.SurfaceView) return view
        if (view is android.view.ViewGroup) {
            for (i in 0 until view.childCount) {
                val found = findSurfaceView(view.getChildAt(i))
                if (found != null) return found
            }
        }
        return null
    }

    private fun applyRefreshRate(targetHz: Int) {
        runOnUiThread {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !isFinishing && !isDestroyed) {
                    val disp = safeDisplay() ?: return@runOnUiThread
                    val params = window.attributes
                    var appliedRate = 0f
                    if (targetHz <= 0) {
                        params.preferredDisplayModeId = 0
                        params.preferredRefreshRate = 0f
                    } else {
                        val current = disp.mode
                        val sameRes = disp.supportedModes.filter {
                            it.physicalWidth == current.physicalWidth &&
                                it.physicalHeight == current.physicalHeight
                        }
                        val chosen = sameRes.minByOrNull {
                            kotlin.math.abs(it.refreshRate - targetHz.toFloat())
                        }
                        if (chosen != null) {
                            params.preferredDisplayModeId = chosen.modeId
                            params.preferredRefreshRate = chosen.refreshRate
                            appliedRate = chosen.refreshRate
                        }
                    }
                    window.attributes = params

                    if (Build.VERSION.SDK_INT >= 35) {
                        try {
                            window.javaClass
                                .getMethod(
                                    "setFrameRatePowerSavingsBalanced",
                                    Boolean::class.javaPrimitiveType
                                )
                                .invoke(window, targetHz <= 0)
                        } catch (_: Throwable) {}
                    }

                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        try {
                            val surface = findSurfaceView(window.decorView)?.holder?.surface
                            if (surface != null && surface.isValid) {
                                surface.setFrameRate(
                                    appliedRate,
                                    if (appliedRate > 0f) {
                                        android.view.Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE
                                    } else {
                                        android.view.Surface.FRAME_RATE_COMPATIBILITY_DEFAULT
                                    },
                                    if (appliedRate > 0f) {
                                        android.view.Surface.CHANGE_FRAME_RATE_ALWAYS
                                    } else {
                                        android.view.Surface.CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS
                                    }
                                )
                            }
                        } catch (_: Throwable) {}
                    }
                }
            } catch (_: Throwable) {}
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        createNotificationChannel()

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "showTagNotification" -> {
                        val title = call.argument<String>("title") ?: "ShadowTag Tag Code"
                        val body = call.argument<String>("body") ?: ""
                        val qrPng = call.argument<ByteArray>("qrPng")
                        if (ensureNotificationPermission(Triple(title, body, qrPng))) {
                            showLockScreenNotification(title, body, qrPng)
                        }
                        result.success(true)
                    }
                    "clearTagNotification" -> {
                        pendingNotification = null
                        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                        nm.cancel(notifId)
                        result.success(true)
                    }
                    "setShowWhenLocked" -> {
                        val enable = call.argument<Boolean>("enable") ?: false
                        applyShowWhenLocked(enable)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        val fChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, fitnessChannelName)
        fitnessChannel = fChannel
        fChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAppInstalled" -> {
                        val pkg = call.argument<String>("packageName") ?: ""
                        result.success(isFitnessAppAvailable(pkg))
                    }
                    "openFitnessApp" -> {
                        val pkg = call.argument<String>("packageName") ?: ""
                        val opened = launchFitnessApp(pkg)
                        result.success(opened)
                    }
                    "shareWorkout" -> {
                        val text = call.argument<String>("text") ?: ""
                        try {
                            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_TEXT, text)
                            }
                            startActivity(Intent.createChooser(sendIntent, "Share ShadowTag Workout"))
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "openUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        try {
                            val parsed = Uri.parse(url)
                            val scheme = parsed.scheme?.lowercase()
                            if (scheme == "http" || scheme == "https") {
                                val i = Intent(Intent.ACTION_VIEW, parsed).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(i)
                                result.success(true)
                            } else {
                                result.success(false)
                            }
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "requestHealthConnectPermissions" -> {
                        requestHcPermissions(result)
                    }
                    "hasHealthConnectPermissions" -> {
                        checkHcPermissions(result)
                    }
                    "recordHealthConnectWorkout" -> {
                        val startMs = (call.argument<Number>("startMs") ?: 0L).toLong()
                        val endMs = (call.argument<Number>("endMs") ?: 0L).toLong()
                        val distanceMeters = (call.argument<Number>("distanceMeters") ?: 0.0).toDouble()
                        val calories = (call.argument<Number>("calories") ?: 0.0).toDouble()
                        writeHcWorkout(startMs, endMs, distanceMeters, calories, result)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, updaterChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCacheDir" -> {
                        result.success(cacheDir.absolutePath)
                    }
                    "cleanupUpdateApk" -> {
                        cleanupCachedUpdateApk()
                        result.success(true)
                    }
                    "clearAllCache" -> {
                        clearAppCaches()
                        result.success(true)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path") ?: ""
                        if (path.isEmpty()) {
                            result.error("INVALID_PATH", "APK path is empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                                !packageManager.canRequestPackageInstalls()
                            ) {
                                val settingsIntent = Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName")
                                ).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(settingsIntent)
                                result.success(false)
                                return@setMethodCallHandler
                            }
                            val updatesDir = File(cacheDir, "updates").apply { mkdirs() }
                            val srcFile = File(path)
                            val cacheRoot = cacheDir.canonicalFile.path + File.separator
                            val srcCanonical = try {
                                srcFile.canonicalFile
                            } catch (_: Exception) {
                                result.error("INVALID_PATH", "Invalid APK path", null)
                                return@setMethodCallHandler
                            }
                            if (!srcCanonical.path.startsWith(cacheRoot) ||
                                !srcCanonical.name.endsWith(".apk", ignoreCase = true)
                            ) {
                                result.error("INVALID_PATH", "APK must reside inside app cache", null)
                                return@setMethodCallHandler
                            }
                            val targetFile = File(updatesDir, "shadowtag_update.apk")
                            activityScope.launch {
                                try {
                                    if (!srcFile.exists()) {
                                        withContext(Dispatchers.Main) {
                                            if (!isFinishing && !isDestroyed) {
                                                result.error("INSTALL_FAILED", "APK file not found", null)
                                            }
                                        }
                                        return@launch
                                    }
                                    val sameFile = try {
                                        srcFile.canonicalFile == targetFile.canonicalFile
                                    } catch (_: Exception) {
                                        false
                                    }
                                    if (!sameFile) {
                                        srcFile.copyTo(targetFile, overwrite = true)
                                    }
                                    val archiveInfo = try {
                                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                            packageManager.getPackageArchiveInfo(
                                                targetFile.absolutePath,
                                                PackageManager.PackageInfoFlags.of(0)
                                            )
                                        } else {
                                            @Suppress("DEPRECATION")
                                            packageManager.getPackageArchiveInfo(
                                                targetFile.absolutePath,
                                                0
                                            )
                                        }
                                    } catch (_: Exception) {
                                        null
                                    }
                                    if (archiveInfo == null || archiveInfo.packageName != packageName) {
                                        try {
                                            targetFile.delete()
                                        } catch (_: Exception) {}
                                        try {
                                            File(updatesDir, "shadowtag_update.tag").delete()
                                        } catch (_: Exception) {}
                                        withContext(Dispatchers.Main) {
                                            if (!isFinishing && !isDestroyed) {
                                                result.error(
                                                    "INVALID_APK",
                                                    "Downloaded APK appears corrupted or invalid. Please retry download.",
                                                    null
                                                )
                                            }
                                        }
                                        return@launch
                                    }
                                    withContext(Dispatchers.Main) {
                                        if (isFinishing || isDestroyed) return@withContext
                                        val uri = FileProvider.getUriForFile(
                                            this@MainActivity,
                                            "$packageName.fileprovider",
                                            targetFile
                                        )
                                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                                            setDataAndType(uri, "application/vnd.android.package-archive")
                                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        }
                                        startActivity(installIntent)
                                        result.success(true)
                                    }
                                } catch (e: Exception) {
                                    withContext(Dispatchers.Main) {
                                        if (!isFinishing && !isDestroyed) {
                                            result.error("INSTALL_FAILED", e.message ?: e.javaClass.simpleName, null)
                                        }
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            result.error("INSTALL_FAILED", e.message ?: e.javaClass.simpleName, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, displayChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSupportedRefreshRates" -> {
                        result.success(getSupportedRefreshRates())
                    }
                    "setRefreshRate" -> {
                        val hz = (call.argument<Number>("hz") ?: 120).toInt()
                        getSharedPreferences("shadowtag_display_prefs", Context.MODE_PRIVATE)
                            .edit()
                            .putInt("target_hz", hz)
                            .apply()
                        applyRefreshRate(hz)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, iconChannelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "setAppIcon") {
                    val logoId = call.argument<String>("logoId") ?: "13"
                    val allIds = listOf("13", "9", "10", "12", "3", "1", "2", "14")
                    val chosen = if (allIds.contains(logoId)) logoId else "13"
                    try {
                        val pm = packageManager
                        val chosenComp = ComponentName(this, "$packageName.LogoAlias$chosen")
                        if (pm.getComponentEnabledSetting(chosenComp) != PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
                            pm.setComponentEnabledSetting(
                                chosenComp,
                                PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                                PackageManager.DONT_KILL_APP
                            )
                        }
                        for (id in allIds) {
                            if (id == chosen) continue
                            val comp = ComponentName(this, "$packageName.LogoAlias$id")
                            if (pm.getComponentEnabledSetting(comp) != PackageManager.COMPONENT_ENABLED_STATE_DISABLED) {
                                pm.setComponentEnabledSetting(
                                    comp,
                                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                                    PackageManager.DONT_KILL_APP
                                )
                            }
                        }
                        result.success(true)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, bleChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startAdvertising" -> {
                        val roomCode = call.argument<String>("roomCode") ?: ""
                        result.success(startBleAdvertising(roomCode))
                    }
                    "stopAdvertising" -> {
                        stopBleAdvertising()
                        result.success(true)
                    }
                    "scanNearby" -> {
                        val roomCode = call.argument<String>("roomCode") ?: ""
                        val timeoutMs = (call.argument<Number>("timeoutMs") ?: 3000).toLong().coerceIn(1000L, 6000L)
                        scanBleNearby(roomCode, timeoutMs, result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasBlePermissions(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED &&
                ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_ADVERTISE) == PackageManager.PERMISSION_GRANTED &&
                ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
        } else {
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun roomBleBytes(roomCode: String): ByteArray {
        val clean = roomCode.trim().uppercase().take(6)
        return clean.toByteArray(StandardCharsets.US_ASCII)
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun startBleAdvertising(roomCode: String): Boolean {
        if (roomCode.isBlank() || !hasBlePermissions()) return false
        return try {
            stopBleAdvertising()
            val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager ?: return false
            val adapter = bm.adapter ?: return false
            if (!adapter.isEnabled) return false
            val advertiser = adapter.bluetoothLeAdvertiser ?: return false
            val settings = AdvertiseSettings.Builder()
                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_POWER)
                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM)
                .setConnectable(false)
                .build()
            val data = AdvertiseData.Builder()
                .addServiceUuid(bleServiceUuid)
                .addServiceData(bleServiceUuid, roomBleBytes(roomCode))
                .setIncludeDeviceName(false)
                .build()
            val cb = object : AdvertiseCallback() {}
            bleAdvertiser = advertiser
            bleAdvertiseCallback = cb
            advertiser.startAdvertising(settings, data, cb)
            true
        } catch (_: Throwable) {
            false
        }
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun stopBleAdvertising() {
        try {
            val cb = bleAdvertiseCallback
            val adv = bleAdvertiser
            bleAdvertiseCallback = null
            bleAdvertiser = null
            if (cb != null && adv != null && hasBlePermissions()) {
                adv.stopAdvertising(cb)
            }
        } catch (_: Throwable) {}
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun stopBleScan() {
        try {
            val cb = bleScanCallback
            val sc = bleScanner
            bleScanCallback = null
            bleScanner = null
            if (cb != null && sc != null && hasBlePermissions()) {
                sc.stopScan(cb)
            }
        } catch (_: Throwable) {}
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun scanBleNearby(roomCode: String, timeoutMs: Long, result: MethodChannel.Result) {
        if (roomCode.isBlank() || !hasBlePermissions()) {
            result.success(mapOf("available" to false, "found" to false, "rssi" to -999))
            return
        }
        try {
            val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            val adapter = bm?.adapter
            if (adapter == null || !adapter.isEnabled) {
                result.success(mapOf("available" to false, "found" to false, "rssi" to -999))
                return
            }
            val scanner = adapter.bluetoothLeScanner
            if (scanner == null) {
                result.success(mapOf("available" to false, "found" to false, "rssi" to -999))
                return
            }
            stopBleScan()
            val targetBytes = roomBleBytes(roomCode)
            var bestRssi = -999
            var answered = false
            val finish = {
                if (!answered) {
                    answered = true
                    stopBleScan()
                    // Arm's-reach threshold: >= -68 dBm (~2-4 meters).
                    val found = bestRssi >= -68
                    if (!isFinishing && !isDestroyed) {
                        result.success(mapOf("available" to true, "found" to found, "rssi" to bestRssi))
                    }
                }
            }
            val cb = object : ScanCallback() {
                override fun onScanResult(callbackType: Int, scanResult: ScanResult?) {
                    val data = scanResult?.scanRecord?.getServiceData(bleServiceUuid) ?: return
                    if (!data.contentEquals(targetBytes)) return
                    if (scanResult.rssi > bestRssi) {
                        bestRssi = scanResult.rssi
                        if (bestRssi >= -68) {
                            mainHandler.post(finish)
                        }
                    }
                }
            }
            val filter = ScanFilter.Builder().setServiceUuid(bleServiceUuid).build()
            val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
            bleScanner = scanner
            bleScanCallback = cb
            scanner.startScan(listOf(filter), settings, cb)
            mainHandler.postDelayed(finish, timeoutMs)
        } catch (_: Throwable) {
            result.success(mapOf("available" to false, "found" to false, "rssi" to -999))
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val uri = intent.data
        if (uri != null && uri.scheme == "shadowtag" && uri.host == "fitbit-callback") {
            fitnessChannel?.invokeMethod("onFitbitCallback", uri.toString())
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == reqHealthConnect) {
            val res = pendingHcPermResult
            pendingHcPermResult = null
            if (res != null) {
                checkHcPermissions(res)
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqPostNotif) {
            val pending = pendingNotification
            pendingNotification = null
            if (grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED &&
                pending != null
            ) {
                showLockScreenNotification(pending.first, pending.second, pending.third)
            }
        }
    }

    private fun checkHcPermissions(result: MethodChannel.Result) {
        val sdkAvailable = try {
            HealthConnectClient.getSdkStatus(this) == HealthConnectClient.SDK_AVAILABLE
        } catch (_: Throwable) {
            false
        }
        if (!sdkAvailable) {
            result.success(false)
            return
        }
        activityScope.launch {
            try {
                val client = HealthConnectClient.getOrCreate(this@MainActivity)
                val granted = client.permissionController.getGrantedPermissions()
                val ok = granted.containsAll(hcPermissions)
                withContext(Dispatchers.Main) {
                    if (!isFinishing && !isDestroyed) result.success(ok)
                }
            } catch (_: Throwable) {
                withContext(Dispatchers.Main) {
                    if (!isFinishing && !isDestroyed) result.success(false)
                }
            }
        }
    }

    private fun requestHcPermissions(result: MethodChannel.Result) {
        if (pendingHcPermResult != null) {
            result.success(false)
            return
        }
        val sdkAvailable = try {
            HealthConnectClient.getSdkStatus(this) == HealthConnectClient.SDK_AVAILABLE
        } catch (_: Throwable) {
            false
        }
        if (!sdkAvailable) {
            result.success(false)
            return
        }
        activityScope.launch {
            try {
                val client = HealthConnectClient.getOrCreate(this@MainActivity)
                val granted = client.permissionController.getGrantedPermissions()
                if (granted.containsAll(hcPermissions)) {
                    withContext(Dispatchers.Main) {
                        if (!isFinishing && !isDestroyed) result.success(true)
                    }
                    return@launch
                }
                withContext(Dispatchers.Main) {
                    if (isFinishing || isDestroyed) return@withContext
                    pendingHcPermResult = result
                    try {
                        val contract = PermissionController.createRequestPermissionResultContract()
                        val intent = contract.createIntent(this@MainActivity, hcPermissions)
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, reqHealthConnect)
                    } catch (_: Throwable) {
                        pendingHcPermResult = null
                        result.success(false)
                    }
                }
            } catch (_: Throwable) {
                withContext(Dispatchers.Main) {
                    if (pendingHcPermResult === result) pendingHcPermResult = null
                    if (!isFinishing && !isDestroyed) result.success(false)
                }
            }
        }
    }

    private fun writeHcWorkout(
        startMs: Long,
        endMs: Long,
        distanceMeters: Double,
        calories: Double,
        result: MethodChannel.Result
    ) {
        val sdkAvailable = try {
            HealthConnectClient.getSdkStatus(this) == HealthConnectClient.SDK_AVAILABLE
        } catch (_: Throwable) {
            false
        }
        if (!sdkAvailable) {
            result.success(false)
            return
        }
        activityScope.launch {
            try {
                val client = HealthConnectClient.getOrCreate(this@MainActivity)
                val granted = client.permissionController.getGrantedPermissions()
                if (!granted.containsAll(hcPermissions)) {
                    withContext(Dispatchers.Main) {
                        if (!isFinishing && !isDestroyed) result.success(false)
                    }
                    return@launch
                }
                val startInstant = Instant.ofEpochMilli(startMs)
                val endInstant = Instant.ofEpochMilli(maxOf(endMs, startMs + 1000L))
                val offset = ZoneOffset.systemDefault().rules.getOffset(startInstant)
                val clientId = "shadowtag-$startMs-${endMs - startMs}"
                val meta = Metadata.manualEntry(clientRecordId = clientId)

                val records = mutableListOf<androidx.health.connect.client.records.Record>()
                records.add(
                    ExerciseSessionRecord(
                        startTime = startInstant,
                        startZoneOffset = offset,
                        endTime = endInstant,
                        endZoneOffset = offset,
                        metadata = meta,
                        exerciseType = ExerciseSessionRecord.EXERCISE_TYPE_RUNNING,
                        title = "ShadowTag Match"
                    )
                )
                if (distanceMeters > 0) {
                    records.add(
                        DistanceRecord(
                            startTime = startInstant,
                            startZoneOffset = offset,
                            endTime = endInstant,
                            endZoneOffset = offset,
                            metadata = meta,
                            distance = Length.meters(distanceMeters)
                        )
                    )
                }
                if (calories > 0) {
                    records.add(
                        TotalCaloriesBurnedRecord(
                            startTime = startInstant,
                            startZoneOffset = offset,
                            endTime = endInstant,
                            endZoneOffset = offset,
                            metadata = meta,
                            energy = Energy.kilocalories(calories)
                        )
                    )
                }
                client.insertRecords(records)
                withContext(Dispatchers.Main) {
                    if (!isFinishing && !isDestroyed) result.success(true)
                }
            } catch (_: Exception) {
                withContext(Dispatchers.Main) {
                    if (!isFinishing && !isDestroyed) result.success(false)
                }
            }
        }
    }

    private fun isFitnessAppAvailable(pkg: String): Boolean {
        if (pkg == "com.google.android.apps.healthdata" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val hcIntent = Intent("android.health.connect.action.HEALTH_HOME_SETTINGS")
            if (hcIntent.resolveActivity(packageManager) != null) return true
        }
        return try {
            packageManager.getPackageInfo(pkg, 0)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun launchFitnessApp(pkg: String): Boolean {
        return try {
            if (pkg == "com.google.android.apps.healthdata" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val hcIntent = Intent("android.health.connect.action.HEALTH_HOME_SETTINGS").apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                if (hcIntent.resolveActivity(packageManager) != null) {
                    startActivity(hcIntent)
                    return true
                }
            }
            val launch = packageManager.getLaunchIntentForPackage(pkg)
            if (launch != null) {
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(launch)
                return true
            }
            val store = Intent(
                Intent.ACTION_VIEW,
                Uri.parse("https://play.google.com/store/apps/details?id=$pkg")
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(store)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun ensureNotificationPermission(payload: Triple<String, String, ByteArray?>): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                pendingNotification = payload
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    reqPostNotif
                )
                return false
            }
        }
        return true
    }

    private fun applyShowWhenLocked(enable: Boolean) {
        runOnUiThread {
            if (isFinishing || isDestroyed) return@runOnUiThread
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                    setShowWhenLocked(enable)
                    setTurnScreenOn(enable)
                } else {
                    @Suppress("DEPRECATION")
                    if (enable) {
                        window.addFlags(
                            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
                        )
                    } else {
                        window.clearFlags(
                            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
                        )
                    }
                }
            } catch (_: Throwable) {}
        }
    }

    private fun createNotificationChannel() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    notifChannelId,
                    "Runner Tag Code",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Shows your Runner Tag Code and QR on the lock screen during active matches."
                    lockscreenVisibility = NotificationCompat.VISIBILITY_PUBLIC
                }
                val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.createNotificationChannel(channel)
            }
        } catch (_: Throwable) {}
    }

    private fun showLockScreenNotification(title: String, body: String, qrPng: ByteArray?) {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(
            this,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = NotificationCompat.Builder(this, notifChannelId)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle(title)
            .setContentText(body)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(pi)

        if (qrPng != null && qrPng.isNotEmpty()) {
            val bmp = BitmapFactory.decodeByteArray(qrPng, 0, qrPng.size)
            if (bmp != null) {
                builder.setLargeIcon(bmp)
                builder.setStyle(
                    NotificationCompat.BigPictureStyle()
                        .bigPicture(bmp)
                        .setBigContentTitle(title)
                        .setSummaryText(body)
                )
            } else {
                builder.setStyle(NotificationCompat.BigTextStyle().bigText(body))
            }
        } else {
            builder.setStyle(NotificationCompat.BigTextStyle().bigText(body))
        }

        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(notifId, builder.build())
    }
}
