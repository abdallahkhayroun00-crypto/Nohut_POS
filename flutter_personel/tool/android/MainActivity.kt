package __PACKAGE__

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Owner 2026-12-22: notifications must keep coming while the app is in the
 * background. The Flutter engine belongs to the process, not to this screen,
 * and [NohutAlertService] keeps the process alive while alerts are wanted.
 */
class MainActivity : FlutterActivity() {
    companion object {
        private var shared: FlutterEngine? = null
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine =
        shared ?: FlutterEngine(context.applicationContext).also { shared = it }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val app = applicationContext
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nohut/lock")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "supported" -> result.success(NohutLock.supported(this))
                        "confirm" -> NohutLock.confirm(this, call.arguments as? List<*>, result)
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("lock", e.javaClass.simpleName, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nohut/files")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "save" -> result.success(
                            NohutFiles.save(
                                app,
                                call.argument<String>("name")!!,
                                call.argument<String>("mime")!!,
                                call.argument<ByteArray>("bytes")!!,
                            )
                        )
                        "open" -> result.success(
                            NohutFiles.open(app, call.argument<String>("uri")!!, call.argument<String>("mime")!!)
                        )
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("files", e.javaClass.simpleName, null)
                }
            }
        val heard = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nohut/heard")
        NohutListener.onHeard = { heard.invokeMethod("heard", null) }
        heard.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "status" -> result.success(
                        mapOf("allowed" to NohutListener.allowed(app), "partner" to NohutListener.partnerHere(app))
                    )
                    "waiting" -> result.success(NohutListener.waiting(app))
                    "done" -> {
                        NohutListener.done(app, (call.arguments as List<*>).map { "$it" }.toSet())
                        result.success(null)
                    }
                    "open" -> {
                        val opened = NohutListener.settingsPages(this).any {
                            try {
                                startActivity(it)
                                true
                            } catch (e: ActivityNotFoundException) {
                                false
                            }
                        }
                        result.success(opened)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("heard", e.javaClass.simpleName, null)
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nohut/update")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "status" -> result.success(
                            mapOf(
                                "allowed" to NohutUpdate.allowed(app),
                                "silent" to NohutUpdate.silent(app),
                                "working" to NohutUpdate.working,
                                "problem" to NohutUpdate.problem,
                                "alerts" to NohutAlertService.running,
                            )
                        )
                        // Shown to the person who accepts this phone.
                        "phone" -> result.success(
                            "${Build.MANUFACTURER.replaceFirstChar { it.uppercase() }} ${Build.MODEL} · Android ${Build.VERSION.RELEASE}"
                        )
                        "wifi" -> result.success(NohutUpdate.onWifi(app))
                        "allow" -> {
                            startActivity(NohutUpdate.permissionPage(app))
                            result.success(null)
                        }
                        "install" -> {
                            NohutUpdate.install(app, call.arguments as String)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("update", e.javaClass.simpleName, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nohut/alerts")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "status" -> result.success(
                            mapOf(
                                "battery" to batteryFree(app),
                                "running" to NohutAlertService.running,
                                "maker" to Build.MANUFACTURER.lowercase(),
                            )
                        )
                        "askBattery" -> {
                            // The system asks over the app: one tap, no settings page.
                            if (!batteryFree(app)) {
                                startActivity(
                                    Intent(
                                        Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                        Uri.parse("package:$packageName"),
                                    )
                                )
                            }
                            result.success(null)
                        }
                        "openNotificationSettings" -> {
                            val page = if (Build.VERSION.SDK_INT >= 26) {
                                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            } else {
                                appPage()
                            }
                            startActivity(page)
                            result.success(null)
                        }
                        "openAppSettings" -> {
                            startActivity(appPage())
                            result.success(null)
                        }
                        "start" -> {
                            NohutAlertService.texts = call.arguments as? List<*>
                            NohutAlertService.start(app)
                            result.success(null)
                        }
                        "stop" -> {
                            NohutAlertService.stop(app)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("alerts", e.javaClass.simpleName, null)
                }
            }
    }

    private fun appPage() =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))

    private fun batteryFree(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 23) return true
        val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        return power.isIgnoringBatteryOptimizations(context.packageName)
    }
}
