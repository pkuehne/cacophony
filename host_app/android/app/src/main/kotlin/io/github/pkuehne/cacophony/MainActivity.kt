package io.github.pkuehne.cacophony

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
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
                when (call.method) {
                    "pageLoaded" -> {
                        val main = Handler(Looper.getMainLooper())
                        for (seconds in longArrayOf(1, 4, 12)) {
                            main.postDelayed({ Runtime.getRuntime().gc() }, seconds * 1000)
                        }
                        result.success(null)
                    }
                    "lanAccess" -> result.success(if (lanAllowed()) "allowed" else "refused")
                    "requestLanAccess" -> requestLanAccess(result)
                    "openSettings" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.fromParts("package", packageName, null),
                            ),
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // Before Android 17 there is no such permission, and asking about it reports a refusal.
    private fun lanAllowed() =
        Build.VERSION.SDK_INT < 37 ||
            checkSelfPermission(LAN_PERMISSION) == PackageManager.PERMISSION_GRANTED

    private fun requestLanAccess(result: MethodChannel.Result) {
        if (lanAllowed()) return result.success("allowed")
        // Android shows one request at a time, so an earlier one gets the same answer.
        lanRequests.add(result)
        if (lanRequests.size == 1) requestPermissions(arrayOf(LAN_PERMISSION), LAN_REQUEST)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != LAN_REQUEST) return
        val answer = when {
            lanAllowed() -> "allowed"
            // Empty means the question was interrupted, not answered.
            grantResults.isEmpty() || shouldShowRequestPermissionRationale(LAN_PERMISSION) -> "refused"
            else -> "blocked"
        }
        val waiting = lanRequests.toList()
        lanRequests.clear()
        waiting.forEach { it.success(answer) }
    }

    override fun onDestroy() {
        super.onDestroy()
        if (!isChangingConfigurations) {
            engine?.destroy()
            engine = null
            lanRequests.clear()
        }
    }

    private companion object {
        const val LAN_PERMISSION = "android.permission.ACCESS_LOCAL_NETWORK"
        const val LAN_REQUEST = 1
        var engine: FlutterEngine? = null

        // Like the engine, these outlive the activity: the screen can be rebuilt under the question.
        val lanRequests = mutableListOf<MethodChannel.Result>()
    }
}
