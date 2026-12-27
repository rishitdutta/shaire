package com.example.shaire

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val WIDGET_LAUNCH_CHANNEL = "shaire/widget_launch"
        private const val APP_UPDATE_CHANNEL = "shaire/app_update"
        private const val DIAGNOSTICS_CHANNEL = "shaire/diagnostics"
        private const val DIAG_PREFS = "shaire_diagnostics_prefs"
        private const val KEY_LAST_EXIT_TS = "last_reported_exit_ts"
        private const val MAX_TRACE_CHARS = 6000
        private const val MAX_EXIT_AGE_MS = 7L * 24L * 60L * 60L * 1000L
    }

    private var widgetLaunchChannel: MethodChannel? = null
    private var appUpdateChannel: MethodChannel? = null
    private var diagnosticsChannel: MethodChannel? = null
    private var pendingWidgetUri: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        captureWidgetIntent(intent, pushIfReady = false)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        widgetLaunchChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            WIDGET_LAUNCH_CHANNEL,
        ).apply {
            setMethodCallHandler { call, result ->
                if (call.method == "consumePendingUri") {
                    val uri = pendingWidgetUri
                    pendingWidgetUri = null
                    result.success(uri)
                } else {
                    result.notImplemented()
                }
            }
        }
        appUpdateChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_UPDATE_CHANNEL,
        ).apply {
            setMethodCallHandler { call, result ->
                if (call.method == "getSupportedAbis") {
                    result.success(Build.SUPPORTED_ABIS.toList())
                } else {
                    result.notImplemented()
                }
            }
        }
        diagnosticsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DIAGNOSTICS_CHANNEL,
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceInfo" -> result.success(
                        mapOf(
                            "manufacturer" to Build.MANUFACTURER,
                            "model" to Build.MODEL,
                            "device" to Build.DEVICE,
                            "androidVersion" to Build.VERSION.RELEASE,
                            "sdkInt" to Build.VERSION.SDK_INT,
                        ),
                    )
                    "consumeLastAbnormalExit" -> result.success(consumeLastAbnormalExit())
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun consumeLastAbnormalExit(): Map<String, Any?>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        return try {
            val am = getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
                ?: return null
            val prefs = getSharedPreferences(DIAG_PREFS, Context.MODE_PRIVATE)
            val lastReportedTs = prefs.getLong(KEY_LAST_EXIT_TS, 0L)
            val minTs = System.currentTimeMillis() - MAX_EXIT_AGE_MS

            val reasons = am.getHistoricalProcessExitReasons(packageName, 0, 5)
            if (reasons.isEmpty()) return null

            val newestTs = reasons.maxOfOrNull { it.timestamp } ?: 0L
            val abnormal = reasons.firstOrNull { info ->
                info.timestamp > lastReportedTs &&
                    info.timestamp >= minTs &&
                    isAbnormalExitReason(info.reason)
            }

            if (newestTs > lastReportedTs) {
                prefs.edit().putLong(KEY_LAST_EXIT_TS, newestTs).apply()
            }
            if (abnormal == null) return null

            val trace = try {
                abnormal.traceInputStream?.use { stream ->
                    val raw = stream.bufferedReader().use { it.readText() }
                    if (raw.length > MAX_TRACE_CHARS) raw.take(MAX_TRACE_CHARS) else raw
                }
            } catch (_: Exception) {
                null
            }

            mapOf(
                "reason" to exitReasonLabel(abnormal.reason),
                "reasonCode" to abnormal.reason,
                "description" to abnormal.description,
                "importance" to abnormal.importance,
                "status" to abnormal.status,
                "pssKb" to abnormal.pss,
                "rssKb" to abnormal.rss,
                "timestampMs" to abnormal.timestamp,
                "trace" to trace,
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun isAbnormalExitReason(reason: Int): Boolean {
        return when (reason) {
            ApplicationExitInfo.REASON_CRASH,
            ApplicationExitInfo.REASON_CRASH_NATIVE,
            ApplicationExitInfo.REASON_LOW_MEMORY,
            ApplicationExitInfo.REASON_ANR,
            ApplicationExitInfo.REASON_INITIALIZATION_FAILURE,
            ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> true
            else -> false
        }
    }

    private fun exitReasonLabel(reason: Int): String {
        return when (reason) {
            ApplicationExitInfo.REASON_CRASH -> "REASON_CRASH"
            ApplicationExitInfo.REASON_CRASH_NATIVE -> "REASON_CRASH_NATIVE"
            ApplicationExitInfo.REASON_LOW_MEMORY -> "REASON_LOW_MEMORY"
            ApplicationExitInfo.REASON_ANR -> "REASON_ANR"
            ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "REASON_INITIALIZATION_FAILURE"
            ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "REASON_EXCESSIVE_RESOURCE_USAGE"
            else -> "REASON_$reason"
        }
    }

    override fun onNewIntent(intent: Intent) {
        setIntent(intent)
        super.onNewIntent(intent)
        captureWidgetIntent(intent, pushIfReady = true)
    }

    private fun captureWidgetIntent(intent: Intent?, pushIfReady: Boolean) {
        if (intent == null) return
        val dataString = intent.data?.toString() ?: return
        val isWidgetLaunch =
            intent.action == HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION ||
                intent.data?.scheme == "shaire"
        if (!isWidgetLaunch) return

        if (pushIfReady && widgetLaunchChannel != null) {
            pendingWidgetUri = null
            widgetLaunchChannel?.invokeMethod("onWidgetUri", dataString)
        } else {
            pendingWidgetUri = dataString
        }
    }
}
