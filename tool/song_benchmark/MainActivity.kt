package cz.strnadi.tools.song_benchmark

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "strnadi/benchmark")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "device" -> {
                        val memory = ActivityManager.MemoryInfo()
                        (getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(memory)
                        result.success(mapOf("model" to "${Build.MANUFACTURER} ${Build.MODEL}",
                            "android" to Build.VERSION.RELEASE, "api" to Build.VERSION.SDK_INT,
                            "ram" to memory.totalMem, "abi" to Build.SUPPORTED_ABIS.first()))
                    }
                    "keepScreenOn" -> {
                        if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
