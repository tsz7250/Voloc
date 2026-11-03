package com.tsz7250.voloc

import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            RECORDING_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val intent = Intent(this, RecordingService::class.java)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    result.success(null)
                }
                "stop" -> {
                    // Plain startService: the app is foreground when the user
                    // taps stop, and the service must not be forced to call
                    // startForeground on this path.
                    val intent = Intent(this, RecordingService::class.java)
                        .setAction(RecordingService.ACTION_STOP)
                    startService(intent)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        val audioEncoder = AacAdtsEncoder()
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            AUDIO_ENCODER_CHANNEL
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "begin" -> {
                        audioEncoder.begin(call.argument<String>("path")!!)
                        result.success(null)
                    }
                    "encode" -> {
                        audioEncoder.encode(call.arguments as ByteArray)
                        result.success(null)
                    }
                    "finish" -> {
                        audioEncoder.finish()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("encode", e.message, null)
            }
        }
    }

    private companion object {
        const val RECORDING_CHANNEL = "voloc/recording_service"
        const val AUDIO_ENCODER_CHANNEL = "voloc/audio_encoder"
    }
}
