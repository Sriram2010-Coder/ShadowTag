package com.shadowtag.shadowtag

import android.app.Activity
import com.google.android.play.core.appupdate.AppUpdateInfo
import com.google.android.play.core.appupdate.AppUpdateManager
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.appupdate.AppUpdateOptions
import com.google.android.play.core.install.InstallStateUpdatedListener
import com.google.android.play.core.install.model.AppUpdateType
import com.google.android.play.core.install.model.InstallStatus
import com.google.android.play.core.install.model.UpdateAvailability
import io.flutter.plugin.common.MethodChannel

/**
 * Google Play Store distribution updater powered by the official Play In-App Updates API.
 */
class PlayInAppUpdater(
    private val activity: Activity,
    private val channel: MethodChannel
) {
    companion object {
        const val REQUEST_CODE_PLAY_UPDATE = 4209
    }

    private val appUpdateManager: AppUpdateManager =
        AppUpdateManagerFactory.create(activity.applicationContext)

    private var cachedInfo: AppUpdateInfo? = null
    private var listenerRegistered = false

    private val installListener = InstallStateUpdatedListener { state ->
        val statusLabel = when (state.installStatus()) {
            InstallStatus.PENDING -> "pending"
            InstallStatus.DOWNLOADING -> "downloading"
            InstallStatus.DOWNLOADED -> "downloaded"
            InstallStatus.INSTALLING -> "installing"
            InstallStatus.INSTALLED -> "installed"
            InstallStatus.FAILED -> "failed"
            InstallStatus.CANCELED -> "canceled"
            else -> "unknown"
        }
        val bytesDownloaded = state.bytesDownloaded()
        val totalBytes = state.totalBytesToDownload()
        activity.runOnUiThread {
            if (!activity.isFinishing && !activity.isDestroyed) {
                channel.invokeMethod(
                    "onPlayUpdateState",
                    mapOf(
                        "status" to statusLabel,
                        "bytesDownloaded" to bytesDownloaded,
                        "totalBytesToDownload" to totalBytes,
                        "errorCode" to state.installErrorCode()
                    )
                )
            }
        }
        if (state.installStatus() == InstallStatus.INSTALLED) {
            unregisterListenerIfNeeded()
        }
    }

    private fun registerListenerIfNeeded() {
        if (!listenerRegistered) {
            try {
                appUpdateManager.registerListener(installListener)
                listenerRegistered = true
            } catch (_: Throwable) {}
        }
    }

    private fun unregisterListenerIfNeeded() {
        if (listenerRegistered) {
            try {
                appUpdateManager.unregisterListener(installListener)
            } catch (_: Throwable) {}
            listenerRegistered = false
        }
    }

    private fun infoToMap(info: AppUpdateInfo): Map<String, Any> {
        val available = info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE
        val inProgress =
            info.updateAvailability() == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS
        val downloaded = info.installStatus() == InstallStatus.DOWNLOADED
        return mapOf(
            "supported" to true,
            "available" to (available || inProgress || downloaded),
            "downloaded" to downloaded,
            "inProgress" to inProgress,
            "availableVersionCode" to info.availableVersionCode(),
            "updatePriority" to info.updatePriority(),
            "flexibleAllowed" to info.isUpdateTypeAllowed(AppUpdateType.FLEXIBLE),
            "immediateAllowed" to info.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE)
        )
    }

    fun checkForPlayUpdate(result: MethodChannel.Result) {
        try {
            appUpdateManager.appUpdateInfo
                .addOnSuccessListener { info ->
                    cachedInfo = info
                    result.success(infoToMap(info))
                }
                .addOnFailureListener {
                    // Common when app was sideloaded locally instead of installed via Play.
                    result.success(mapOf("available" to false, "supported" to false))
                }
        } catch (_: Throwable) {
            result.success(mapOf("available" to false, "supported" to false))
        }
    }

    fun startPlayUpdate(immediate: Boolean, result: MethodChannel.Result) {
        val launchWithInfo: (AppUpdateInfo) -> Unit = { info ->
            if (info.installStatus() == InstallStatus.DOWNLOADED) {
                try {
                    appUpdateManager.completeUpdate()
                    result.success(true)
                } catch (_: Throwable) {
                    result.success(false)
                }
            } else {
                val chosenType = when {
                    immediate && info.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE) ->
                        AppUpdateType.IMMEDIATE
                    !immediate && info.isUpdateTypeAllowed(AppUpdateType.FLEXIBLE) ->
                        AppUpdateType.FLEXIBLE
                    info.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE) ->
                        AppUpdateType.IMMEDIATE
                    info.isUpdateTypeAllowed(AppUpdateType.FLEXIBLE) ->
                        AppUpdateType.FLEXIBLE
                    else -> null
                }
                if (chosenType == null) {
                    result.success(false)
                } else {
                    try {
                        if (chosenType == AppUpdateType.FLEXIBLE) {
                            registerListenerIfNeeded()
                        }
                        val started = appUpdateManager.startUpdateFlowForResult(
                            info,
                            activity,
                            AppUpdateOptions.newBuilder(chosenType).build(),
                            REQUEST_CODE_PLAY_UPDATE
                        )
                        result.success(started)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }
            }
        }

        val current = cachedInfo
        if (current != null &&
            (current.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE ||
                current.updateAvailability() ==
                UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS ||
                current.installStatus() == InstallStatus.DOWNLOADED)
        ) {
            launchWithInfo(current)
            return
        }

        try {
            appUpdateManager.appUpdateInfo
                .addOnSuccessListener { fresh ->
                    cachedInfo = fresh
                    launchWithInfo(fresh)
                }
                .addOnFailureListener {
                    result.success(false)
                }
        } catch (_: Throwable) {
            result.success(false)
        }
    }

    fun completePlayUpdate(result: MethodChannel.Result) {
        try {
            appUpdateManager.completeUpdate()
                .addOnSuccessListener { result.success(true) }
                .addOnFailureListener { result.success(false) }
        } catch (_: Throwable) {
            result.success(false)
        }
    }

    fun onResume() {
        try {
            appUpdateManager.appUpdateInfo.addOnSuccessListener { info ->
                cachedInfo = info
                when {
                    info.installStatus() == InstallStatus.DOWNLOADED -> {
                        if (!activity.isFinishing && !activity.isDestroyed) {
                            channel.invokeMethod(
                                "onPlayUpdateState",
                                mapOf(
                                    "status" to "downloaded",
                                    "bytesDownloaded" to 1L,
                                    "totalBytesToDownload" to 1L,
                                    "errorCode" to 0
                                )
                            )
                        }
                    }
                    info.updateAvailability() ==
                        UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS &&
                        info.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE) -> {
                        try {
                            appUpdateManager.startUpdateFlowForResult(
                                info,
                                activity,
                                AppUpdateOptions.newBuilder(AppUpdateType.IMMEDIATE).build(),
                                REQUEST_CODE_PLAY_UPDATE
                            )
                        } catch (_: Throwable) {}
                    }
                }
            }
        } catch (_: Throwable) {}
    }

    fun onActivityResult(requestCode: Int, resultCode: Int) {
        if (requestCode == REQUEST_CODE_PLAY_UPDATE &&
            !activity.isFinishing &&
            !activity.isDestroyed
        ) {
            channel.invokeMethod(
                "onPlayUpdateResult",
                mapOf(
                    "resultCode" to resultCode,
                    "ok" to (resultCode == Activity.RESULT_OK),
                    "canceled" to (resultCode == Activity.RESULT_CANCELED)
                )
            )
        }
    }

    fun dispose() {
        unregisterListenerIfNeeded()
    }
}
