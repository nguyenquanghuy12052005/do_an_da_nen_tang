package com.lingosign.lingosign_ai

import android.os.Build
import android.speech.tts.TextToSpeech
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var speech: TextToSpeech? = null
    private var speechReady = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        speech = TextToSpeech(this) { status ->
            speechReady = status == TextToSpeech.SUCCESS
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lingosign/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "version" -> {
                        val info = packageManager.getPackageInfo(packageName, 0)
                        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            info.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            info.versionCode.toLong()
                        }
                        result.success("${info.versionName} ($code)")
                    }
                    "speak" -> {
                        val text = call.arguments as? String
                        val engine = speech?.takeIf { speechReady }
                        val voice = engine?.voices?.firstOrNull {
                            it.locale.language == "vi" && !it.isNetworkConnectionRequired &&
                                !it.features.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED)
                        }
                        if (text.isNullOrBlank() || text.length > TextToSpeech.getMaxSpeechInputLength() ||
                            engine == null || voice == null ||
                            engine.setVoice(voice) != TextToSpeech.SUCCESS ||
                            engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "lingosign-phrase") != TextToSpeech.SUCCESS
                        ) {
                            result.error("speech-unavailable", "Offline Vietnamese voice unavailable", null)
                        } else {
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onStop() {
        speech?.stop()
        super.onStop()
    }

    override fun onDestroy() {
        speech?.shutdown()
        speech = null
        super.onDestroy()
    }
}
