package com.sunilkhatri.aerostep

import android.annotation.SuppressLint
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest

// FlutterFragmentActivity is required by the Health Connect permission contract.
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        WebViewDirGuard.prepare(applicationContext)
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aerostep/battery")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isIgnoringBatteryOptimizations" -> result.success(isIgnoring())
                    "requestIgnoreBatteryOptimizations" -> result.success(requestIgnore())
                    "openAutoStart" -> result.success(openFirst(autoStartIntents()))
                    "openOemBatteryManager" -> result.success(openFirst(batteryManagerIntents()))
                    else -> result.notImplemented()
                }
            }
        val app = applicationContext
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aerostep/steps")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "bootCount" -> result.success(StepRecorder.bootCount(app))
                    "subscribe" -> StepRecorder.subscribe(app) { result.success(it) }
                    "canFix" -> result.success(StepRecorder.canFix(this))
                    "fix" -> result.success(StepRecorder.fix(this))
                    "recordedSince" -> result.success(StepRecorder.recordedSince(app))
                    "read" -> {
                        val from = call.argument<Number>("from")!!.toLong()
                        val to = call.argument<Number>("to")!!.toLong()
                        StepRecorder.read(app, from, to) { samples ->
                            result.success(samples?.map { listOf(it.start, it.end, it.steps.toLong()) })
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aerostep/app")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "signingCertSha1" -> result.success(signingCertSha1())
                    else -> result.notImplemented()
                }
            }
    }

    /** SHA-1 of the signing certificate (uppercase hex, no colons) for Google API key restrictions. */
    private fun signingCertSha1(): String? = try {
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val info = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
            info.signingInfo?.apkContentsSigners
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES).signatures
        }
        signatures?.firstOrNull()?.let { sig ->
            MessageDigest.getInstance("SHA-1").digest(sig.toByteArray()).joinToString("") { "%02X".format(it) }
        }
    } catch (e: Exception) {
        null
    }

    private fun isIgnoring(): Boolean {
        val pm = getSystemService(POWER_SERVICE) as PowerManager
        return pm.isIgnoringBatteryOptimizations(packageName)
    }

    /** Standard Android REQUEST_IGNORE_BATTERY_OPTIMIZATIONS prompt. */
    @SuppressLint("BatteryLife") // Step counting is a core, user-initiated feature.
    private fun requestIgnore(): Boolean {
        if (isIgnoring()) return true
        val direct = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))
        return launch(direct) || launch(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
    }

    private fun component(pkg: String, cls: String) = Intent().setComponent(ComponentName(pkg, cls))

    /** Vendor auto-start managers (Xiaomi, Oppo/Realme, Vivo, OnePlus, Huawei...). */
    private fun autoStartIntents() = listOf(
        component("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"),
        // ColorOS 11+ (Oppo / Realme): exported action + relocated activity.
        Intent("com.coloros.safecenter.permission.startup.StartupAppListActivity"),
        component("com.coloros.safecenter", "com.coloros.safecenter.startupapp.view.StartupAppListActivity"),
        component("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"),
        component("com.coloros.safecenter", "com.coloros.safecenter.startupapp.StartupAppListActivity"),
        component("com.oppo.safe", "com.oppo.safe.permission.startup.StartupAppListActivity"),
        component("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
        component("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity"),
        component("com.oneplus.security", "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity"),
        component("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
        component("com.asus.mobilemanager", "com.asus.mobilemanager.autostart.AutoStartActivity"),
    )

    /** Vendor battery managers (Samsung "Never sleeping apps", MIUI saver...). */
    private fun batteryManagerIntents() = listOf(
        component("com.samsung.android.lool", "com.samsung.android.sm.battery.ui.BatteryActivity"),
        component("com.samsung.android.sm", "com.samsung.android.sm.ui.battery.BatteryActivity"),
        component("com.miui.powerkeeper", "com.miui.powerkeeper.ui.HiddenAppsConfigActivity")
            .putExtra("package_name", packageName)
            .putExtra("package_label", getString(applicationInfo.labelRes)),
        component("com.coloros.oppoguardelf", "com.coloros.powermanager.fuelgaue.PowerUsageModelActivity"),
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")),
    )

    private fun openFirst(intents: List<Intent>): Boolean = intents.any { launch(it) }

    private fun launch(intent: Intent): Boolean = try {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (intent.resolveActivity(packageManager) != null) {
            startActivity(intent)
            true
        } else {
            false
        }
    } catch (_: Exception) {
        false
    }
}
