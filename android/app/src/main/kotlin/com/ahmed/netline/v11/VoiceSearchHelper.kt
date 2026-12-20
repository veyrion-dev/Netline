package com.ahmed.netline.v11

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import java.util.Locale

/**
 * Voice search via the system speech recognizer UI (RecognizerIntent).
 *
 * No permission needed for this route: the recognizer app records with its
 * own RECORD_AUDIO grant (Netline already declares it anyway for Gecko).
 * Launch [createIntent] with startActivityForResult / ActivityResult API,
 * then read the text with [parseResult].
 *
 * Manifest: on API 30+ package visibility hides recognizer apps, so add
 *   <queries>
 *       <intent>
 *           <action android:name="android.speech.action.RECOGNIZE_SPEECH"/>
 *       </intent>
 *   </queries>
 * (merge into the existing <queries> block) for [isAvailable] to be true.
 */
object VoiceSearchHelper {

    /** True when a speech recognition service is available on this device. */
    fun isAvailable(context: Context): Boolean {
        if (SpeechRecognizer.isRecognitionAvailable(context)) return true
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
        @Suppress("DEPRECATION")
        return context.packageManager
            .queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
            .isNotEmpty()
    }

    /**
     * Intent that opens the system voice-input UI.
     * [languageTag] is a BCP-47 tag like "ar-EG" / "en-US"; null = device
     * default locale. [prompt] is shown by the recognizer UI if supported.
     */
    fun createIntent(languageTag: String? = null, prompt: String? = null): Intent {
        return Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_WEB_SEARCH
            )
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, languageTag ?: Locale.getDefault().toLanguageTag())
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false)
            if (!prompt.isNullOrBlank()) {
                putExtra(RecognizerIntent.EXTRA_PROMPT, prompt)
            }
        }
    }

    /**
     * Recognized alternatives from the result intent, best first.
     * Empty list when the user cancelled or nothing was recognized.
     */
    fun parseResult(data: Intent?): List<String> {
        if (data == null) return emptyList()
        return data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
            ?.filter { it.isNotBlank() }
            ?: emptyList()
    }

    /** Best single transcription from the result intent, or null. */
    fun parseBestResult(data: Intent?): String? = parseResult(data).firstOrNull()
}
