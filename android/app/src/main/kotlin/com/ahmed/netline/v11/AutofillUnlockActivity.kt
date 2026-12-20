package com.ahmed.netline.v11

import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.service.autofill.Dataset
import android.view.autofill.AutofillId
import android.view.autofill.AutofillManager
import android.view.autofill.AutofillValue
import android.widget.RemoteViews
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity

/**
 * Biometric/device-credential gate for system autofill. The dataset handed
 * to Android before authentication contains no credential values; the vault
 * is read only after authentication succeeds.
 */
class AutofillUnlockActivity : FragmentActivity() {
    companion object {
        const val EXTRA_HOST = "com.ahmed.netline.v11.AUTOFILL_HOST"
        const val EXTRA_USERNAME = "com.ahmed.netline.v11.AUTOFILL_USERNAME"
        const val EXTRA_USERNAME_ID = "com.ahmed.netline.v11.AUTOFILL_USERNAME_ID"
        const val EXTRA_PASSWORD_ID = "com.ahmed.netline.v11.AUTOFILL_PASSWORD_ID"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val authenticators = BiometricManager.Authenticators.BIOMETRIC_WEAK or
            BiometricManager.Authenticators.DEVICE_CREDENTIAL
        if (BiometricManager.from(this).canAuthenticate(authenticators) !=
            BiometricManager.BIOMETRIC_SUCCESS
        ) {
            setResult(RESULT_CANCELED)
            finish()
            return
        }
        val prompt = BiometricPrompt(
            this,
            ContextCompat.getMainExecutor(this),
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(
                    result: BiometricPrompt.AuthenticationResult
                ) {
                    completeWithDataset()
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    setResult(RESULT_CANCELED)
                    finish()
                }
            }
        )
        prompt.authenticate(
            BiometricPrompt.PromptInfo.Builder()
                .setTitle("Netline")
                .setSubtitle("Unlock password vault")
                .setAllowedAuthenticators(authenticators)
                .build()
        )
    }

    @Suppress("DEPRECATION")
    private fun parcelableId(name: String): AutofillId? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(name, AutofillId::class.java)
        } else {
            intent.getParcelableExtra(name)
        }

    @Suppress("DEPRECATION") // 3-arg setValue is required below API 33
    private fun completeWithDataset() {
        val host = intent.getStringExtra(EXTRA_HOST).orEmpty()
        val username = intent.getStringExtra(EXTRA_USERNAME).orEmpty()
        val entry = NetlineAutofillService.bridge.load(this).firstOrNull {
            it.host == host && it.username == username
        }
        if (entry == null) {
            setResult(RESULT_CANCELED)
            finish()
            return
        }
        val label = if (entry.username.isNotEmpty()) {
            "${entry.username}  ·  ${entry.host}"
        } else {
            entry.host
        }
        val presentation = RemoteViews(packageName, android.R.layout.simple_list_item_1)
            .apply { setTextViewText(android.R.id.text1, label) }
        val builder = Dataset.Builder(presentation)
        parcelableId(EXTRA_USERNAME_ID)?.let {
            builder.setValue(it, AutofillValue.forText(entry.username), presentation)
        }
        parcelableId(EXTRA_PASSWORD_ID)?.let {
            builder.setValue(it, AutofillValue.forText(entry.password), presentation)
        }
        val result = Intent().putExtra(
            AutofillManager.EXTRA_AUTHENTICATION_RESULT,
            builder.build()
        )
        setResult(RESULT_OK, result)
        finish()
    }
}
