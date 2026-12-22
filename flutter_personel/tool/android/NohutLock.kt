package __PACKAGE__

import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import io.flutter.plugin.common.MethodChannel

/** Face or fingerprint question of the phone itself (owner 2026-12-22). */
object NohutLock {
    fun supported(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 28) return false
        if (Build.VERSION.SDK_INT >= 30) {
            val manager = context.getSystemService(BiometricManager::class.java)
            return manager?.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_WEAK) ==
                BiometricManager.BIOMETRIC_SUCCESS
        }
        if (Build.VERSION.SDK_INT == 29) {
            @Suppress("DEPRECATION")
            return context.getSystemService(BiometricManager::class.java)?.canAuthenticate() ==
                BiometricManager.BIOMETRIC_SUCCESS
        }
        return context.packageManager.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)
    }

    fun confirm(activity: Activity, texts: List<*>?, result: MethodChannel.Result) {
        if (!supported(activity)) {
            result.success(false)
            return
        }
        var answered = false
        fun answer(ok: Boolean) {
            if (answered) return
            answered = true
            result.success(ok)
        }
        val builder = BiometricPrompt.Builder(activity)
            .setTitle("Nohut")
            .setSubtitle(texts?.getOrNull(0) as? String ?: "Yüzünüz veya parmak iziniz ile açın")
            .setNegativeButton(texts?.getOrNull(1) as? String ?: "PIN kullan", activity.mainExecutor) { _, _ -> answer(false) }
        if (Build.VERSION.SDK_INT >= 29) builder.setConfirmationRequired(false)
        if (Build.VERSION.SDK_INT >= 30) {
            builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_WEAK)
        }
        builder.build().authenticate(
            CancellationSignal(),
            activity.mainExecutor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult) = answer(true)
                override fun onAuthenticationError(code: Int, message: CharSequence) = answer(false)
            },
        )
    }
}
