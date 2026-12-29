package io.github.pkuehne.cacophony

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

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
