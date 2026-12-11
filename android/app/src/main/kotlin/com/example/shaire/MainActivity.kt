package com.example.shaire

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
    }

    private var widgetLaunchChannel: MethodChannel? = null
    private var appUpdateChannel: MethodChannel? = null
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
