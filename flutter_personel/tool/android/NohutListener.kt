package __PACKAGE__

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest

/**
 * Hears the review notifications of the Yemeksepeti and Migros restaurant apps
 * (owner 2026-12-23): neither gives reviews to us through an API. Android lets
 * a listener see every notification of the phone; everything that is not from
 * these two is dropped on the first line and never stored or sent. The app
 * (heard_reviews.dart) decides what is a review and hands it to the server.
 */
class NohutListener : NotificationListenerService() {
    companion object {
        const val PARTNER = "com.deliveryhero.yemeksepetipartner"
        private const val CUSTOMER_MIGROS = "com.inomera.sm"
        private const val STORE = "nohut_heard"
        private const val WAITING = "waiting"
        private const val LIMIT = 60

        /** Set by the running app: something new is waiting. */
        @Volatile
        var onHeard: (() -> Unit)? = null

        fun allowed(context: Context): Boolean =
            Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners")
                ?.split(":")?.any { ComponentName.unflattenFromString(it)?.packageName == context.packageName } == true

        fun partnerHere(context: Context): Boolean = try {
            context.packageManager.getPackageInfo(PARTNER, 0)
            true
        } catch (e: Exception) {
            false
        }

        fun settingsPages(context: Context): List<Intent> {
            val all = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
            if (Build.VERSION.SDK_INT < 30) return listOf(all)
            val own = Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS).putExtra(
                Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,
                ComponentName(context, NohutListener::class.java).flattenToString(),
            )
            return listOf(own, all)
        }

        private fun store(context: Context) = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)

        @Synchronized
        fun waiting(context: Context): String = store(context).getString(WAITING, "[]") ?: "[]"

        @Synchronized
        fun done(context: Context, ids: Set<String>) {
            val now = JSONArray(waiting(context))
            val left = JSONArray()
            for (i in 0 until now.length()) {
                val row = now.getJSONObject(i)
                if (row.getString("id") !in ids) left.put(row)
            }
            store(context).edit().putString(WAITING, left.toString()).commit()
        }

        @Synchronized
        private fun add(context: Context, row: JSONObject): Boolean {
            val now = JSONArray(waiting(context))
            val rows = (0 until now.length()).map { now.getJSONObject(it) }
            if (rows.any { it.getString("id") == row.getString("id") }) return false
            val next = JSONArray()
            (rows + row).takeLast(LIMIT).forEach { next.put(it) }
            return store(context).edit().putString(WAITING, next.toString()).commit()
        }

        /** Which of the two sent it; null for everything else on the phone. */
        fun platform(packageName: String, site: String): String? {
            val name = packageName.lowercase()
            val from = site.lowercase()
            return when {
                name == PARTNER -> "yemeksepeti"
                name == CUSTOMER_MIGROS -> null
                name.contains("migros") -> "migros_yemek"
                // The restaurant panel opened in a browser that may notify.
                from.contains("restoran.migros") -> "migros_yemek"
                from.contains("partner.yemeksepeti") || from.contains("partner-app.yemeksepeti") -> "yemeksepeti"
                else -> null
            }
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        try {
            val note = sbn.notification ?: return
            val extras = note.extras ?: return
            val source = platform(sbn.packageName, extras.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString() ?: "") ?: return
            if (sbn.isOngoing || (note.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return
            val title = (extras.getCharSequence(Notification.EXTRA_TITLE) ?: "").toString().trim()
            val text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
                ?: extras.getCharSequence(Notification.EXTRA_TEXT) ?: "").toString().trim()
            if (title.isEmpty() && text.isEmpty()) return
            // `when` stays the same if the app shows the notification again.
            val at = if (note.`when` > 0) note.`when` else sbn.postTime
            val id = MessageDigest.getInstance("SHA-256").digest("$source\n$title\n$text\n$at".toByteArray())
                .take(16).joinToString("") { "%02x".format(it) }
            val row = JSONObject().put("id", id).put("platform", source)
                .put("title", title.take(300)).put("text", text.take(1800)).put("at", at)
            if (add(applicationContext, row)) Handler(Looper.getMainLooper()).post { onHeard?.invoke() }
        } catch (e: Exception) {
            // Another app's odd notification must never stop the listener.
        }
    }
}
