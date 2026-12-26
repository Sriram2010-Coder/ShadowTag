package com.shadowtag.shadowtag

import android.app.Activity
import io.flutter.plugin.common.MethodChannel

/**
 * Direct-distribution no-op stub: GitHub OTA handles in-app updates without
 * bundling Google Play Core dependencies into direct sideload APKs.
 */
class PlayInAppUpdater(
    @Suppress("UNUSED_PARAMETER") activity: Activity,
    @Suppress("UNUSED_PARAMETER") channel: MethodChannel
) {
    fun checkForPlayUpdate(result: MethodChannel.Result) {
        result.success(mapOf("available" to false, "supported" to false))
    }

    fun startPlayUpdate(
        @Suppress("UNUSED_PARAMETER") immediate: Boolean,
        result: MethodChannel.Result
    ) {
        result.success(false)
    }

    fun completePlayUpdate(result: MethodChannel.Result) {
        result.success(false)
    }

    fun onResume() {}

    fun onActivityResult(
        @Suppress("UNUSED_PARAMETER") requestCode: Int,
        @Suppress("UNUSED_PARAMETER") resultCode: Int
    ) {}

    fun dispose() {}
}
