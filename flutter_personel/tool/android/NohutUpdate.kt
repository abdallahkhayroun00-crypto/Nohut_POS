package __PACKAGE__

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Notification
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.io.File
import java.util.concurrent.Executors

/**
 * Hands a downloaded and checked APK to Android (owner 2026-12-22). Android
 * itself refuses a file with another signing key. The first time it asks the
 * person; from Android 12 an app that Nohut itself installed may be renewed
 * without a question.
 */
object NohutUpdate {
    /** Turkish reason of the last failure, read by the app. */
    @Volatile
    var problem: String? = null
        private set

    @Volatile
    var working = false
        private set

    private val work = Executors.newSingleThreadExecutor()

    fun allowed(context: Context) =
        Build.VERSION.SDK_INT < 26 || context.packageManager.canRequestPackageInstalls()

    /** True when Android will not ask the person. */
    fun silent(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 31 || !allowed(context)) return false
        return try {
            context.packageManager.getInstallSourceInfo(context.packageName).installingPackageName == context.packageName
        } catch (e: Exception) {
            false
        }
    }

    /**
     * Wi-Fi or cable, not a hotspot that counts its data. Android marks every
     * VPN as counted, so with a VPN only the network under it is asked.
     */
    fun onWifi(context: Context): Boolean {
        val net = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val now = net.getNetworkCapabilities(net.activeNetwork ?: return false) ?: return false
        if (now.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) return false
        if (!now.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
            !now.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
        ) return false
        return now.hasTransport(NetworkCapabilities.TRANSPORT_VPN) || !net.isActiveNetworkMetered
    }

    fun permissionPage(context: Context): Intent =
        if (Build.VERSION.SDK_INT >= 26) {
            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))
        } else {
            Intent(Settings.ACTION_SECURITY_SETTINGS)
        }

    fun install(context: Context, path: String) {
        if (working) return
        working = true
        problem = null
        val app = context.applicationContext
        work.execute {
            try {
                val file = File(path)
                val installer = app.packageManager.packageInstaller
                // A session left over from an attempt nobody finished.
                installer.mySessions.forEach { try { installer.abandonSession(it.sessionId) } catch (_: Exception) {} }
                val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
                params.setAppPackageName(app.packageName)
                params.setSize(file.length())
                if (Build.VERSION.SDK_INT >= 31) {
                    params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
                }
                val id = installer.createSession(params)
                installer.openSession(id).use { session ->
                    session.openWrite("nohut.apk", 0, file.length()).use { out ->
                        file.inputStream().use { it.copyTo(out, 1 shl 16) }
                        session.fsync(out)
                    }
                    val answer = Intent(app, NohutUpdateReceiver::class.java)
                        .setAction(NohutUpdateReceiver.RESULT).setPackage(app.packageName)
                    // Android fills in the answer, so this one must be mutable.
                    val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                        (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                    session.commit(PendingIntent.getBroadcast(app, id, answer, flags).intentSender)
                }
            } catch (e: Exception) {
                failed("Kurulum başlatılamadı. Yeniden deneyin.")
            }
        }
    }

    fun failed(reason: String?) {
        problem = reason
        working = false
    }
}

/** Android's answer about an install, and the moment after a finished one. */
class NohutUpdateReceiver : BroadcastReceiver() {
    companion object {
        const val RESULT = "com.nohutfalafel.UPDATE_RESULT"
        private const val CHANNEL = "nohut_update_v1"
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            updated(context)
            return
        }
        if (intent.action != RESULT) return
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val ask = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                try {
                    if (ask != null) context.startActivity(ask.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    NohutUpdate.failed(null) // the person may close the question and press again
                } catch (e: Exception) {
                    NohutUpdate.failed("Android kurulum sorusunu gösteremedi. Yeniden deneyin.")
                }
            }
            PackageInstaller.STATUS_SUCCESS -> NohutUpdate.failed(null)
            PackageInstaller.STATUS_FAILURE_ABORTED -> NohutUpdate.failed("Kurulum onaylanmadı.")
            PackageInstaller.STATUS_FAILURE_STORAGE -> NohutUpdate.failed("Telefonda yeterli boş yer yok.")
            PackageInstaller.STATUS_FAILURE_CONFLICT, PackageInstaller.STATUS_FAILURE_INVALID,
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE ->
                NohutUpdate.failed("Bu telefondaki sürümle uyuşmuyor. Yöneticinizden kurulum bağlantısı isteyin.")
            PackageInstaller.STATUS_FAILURE_BLOCKED -> NohutUpdate.failed("Telefon kurulumu engelledi.")
            else -> NohutUpdate.failed("Kurulum tamamlanamadı. Yeniden deneyin.")
        }
    }

    /** The app was closed for the update; order notices start again once it is open. */
    private fun updated(context: Context) {
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Güncellemeler", NotificationManager.IMPORTANCE_DEFAULT)
            )
            Notification.Builder(context, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        val open = PendingIntent.getActivity(
            context, 1, Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        manager.notify(
            7402,
            builder.setContentTitle("Nohut güncellendi")
                .setContentText("Bildirimlerin devam etmesi için dokunup açın.")
                .setSmallIcon(R.drawable.ic_nohut_alert)
                .setContentIntent(open)
                .setAutoCancel(true)
                .build(),
        )
    }
}
