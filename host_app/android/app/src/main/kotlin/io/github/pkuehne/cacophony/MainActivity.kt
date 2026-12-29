package io.github.pkuehne.cacophony

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps the running app, and so the room and its guests, when Android rebuilds the screen.
 *
 * Android destroys and recreates the activity when some system settings change: bold text, the
 * system theme, a SIM coming online. By default the Flutter engine goes with it and the app starts
 * again from nothing. Not all of these can be opted out of in the manifest, so the engine outlives
 * the activity instead, until the person really leaves.
 */
class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine =
        engine ?: FlutterEngine(
            context.applicationContext,
            flutterEngineFlags.toTypedArray(),
        ).also { engine = it }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    // The running app already has its state; there is nothing to restore it from.
    override fun shouldRestoreAndSaveState(): Boolean = false

    /**
     * The first page a WebView shows makes it ask Play services for fonts. It keeps that connection
     * until the garbage collector finds it, and while it does, Android closes this app whenever Play
     * services restarts, which it does by itself after an update. So collect soon after a page loads.
     */
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cacophony/system")
            .setMethodCallHandler { call, result ->
                if (call.method == "pageLoaded") {
                    val main = Handler(Looper.getMainLooper())
                    for (seconds in longArrayOf(1, 4, 12)) {
                        main.postDelayed({ Runtime.getRuntime().gc() }, seconds * 1000)
                    }
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        super.onDestroy()
        if (!isChangingConfigurations) {
            engine?.destroy()
            engine = null
        }
    }

    private companion object {
        var engine: FlutterEngine? = null
    }
}
