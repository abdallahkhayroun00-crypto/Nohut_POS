package __PACKAGE__

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Keeps Nohut running in the background so new orders, reviews and Mesai
 * notices still arrive (no Firebase). It does no work itself: the Flutter
 * engine of [MainActivity] goes on asking the server.
 */
class NohutAlertService : Service() {
    companion object {
        private const val CHANNEL = "nohut_background_v1"
        private const val ID = 7401

        @Volatile
        var running = false
            private set

        /** Title, text and channel name in the language of the app. */
        var texts: List<*>? = null

        fun start(context: Context) {
            val intent = Intent(context, NohutAlertService::class.java)
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
            else context.startService(intent)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, NohutAlertService::class.java))
        }
    }

    private var awake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = build()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(ID, notification)
        }
        if (awake == null) {
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
            awake = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "nohut:alerts").apply {
                setReferenceCounted(false)
                acquire()
            }
        }
        running = true
        // Not sticky: without the Flutter engine a restarted service would
        // only claim that alerts are on.
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        awake?.let { if (it.isHeld) it.release() }
        awake = null
        super.onDestroy()
    }

    private fun text(i: Int, turkish: String) = texts?.getOrNull(i) as? String ?: turkish

    private fun build(): Notification {
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0,
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, text(2, "Arka planda çalışma"), NotificationManager.IMPORTANCE_LOW)
                    .apply { setShowBadge(false) }
            )
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle(text(0, "Nohut bildirimleri açık"))
            .setContentText(text(1, "Yeni sipariş ve haberler telefonunuza gelir."))
            .setSmallIcon(R.drawable.ic_nohut_alert)
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }
}
