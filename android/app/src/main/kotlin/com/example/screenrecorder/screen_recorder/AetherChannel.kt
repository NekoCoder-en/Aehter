package com.example.screenrecorder.screen_recorder

import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.media.audiofx.Equalizer
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Ecualizador e información de la app.
 *
 * El ecualizador es el del sistema, conectado a la sesión de audio del
 * reproductor. Va aparte de just_audio para que, si un teléfono no lo soporta,
 * la música siga sonando. Es un object para que sobreviva si Android destruye
 * la actividad mientras se reproduce en segundo plano.
 */
object AetherChannel {
    private const val CHANNEL = "com.example.screenrecorder.screen_recorder/aether"

    private var equalizer: Equalizer? = null
    private var equalizerSession = 0

    fun register(messenger: BinaryMessenger, context: Context) {
        val appContext = context.applicationContext
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "equalizerInfo" -> result.success(equalizerInfo(appContext))
                    "equalizerApply" -> {
                        applyEqualizer(
                            call.argument<Int>("session") ?: 0,
                            call.argument<Boolean>("enabled") ?: false,
                            call.argument<List<Int>>("levels") ?: emptyList()
                        )
                        result.success(null)
                    }
                    "appVersion" -> {
                        val info = appContext.packageManager.getPackageInfo(appContext.packageName, 0)
                        result.success(info.versionName)
                    }
                    "openUrl" -> {
                        val uri = Uri.parse(call.argument<String>("url") ?: "")
                        require(uri.scheme == "https") { "Solo se abren enlaces https" }
                        appContext.startActivity(
                            Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("NATIVE_ERROR", e.message, null)
            }
        }
    }

    /** Bandas del teléfono. Usa una sesión propia para no depender de que haya música. */
    private fun equalizerInfo(context: Context): Map<String, Any> {
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val probe = Equalizer(0, audioManager.generateAudioSessionId())
        try {
            val range = probe.bandLevelRange
            val bands = probe.numberOfBands.toInt()
            return mapOf(
                "min" to range[0].toInt(),
                "max" to range[1].toInt(),
                // getCenterFreq viene en milihertz.
                "frequencies" to (0 until bands).map { probe.getCenterFreq(it.toShort()) / 1000 }
            )
        } finally {
            probe.release()
        }
    }

    private fun applyEqualizer(session: Int, enabled: Boolean, levels: List<Int>) {
        // La sesión 0 es la mezcla global del teléfono: nunca tocarla.
        if (!enabled || session == 0) {
            releaseEqualizer()
            return
        }
        try {
            if (equalizer == null || equalizerSession != session) {
                releaseEqualizer()
                equalizer = Equalizer(0, session)
                equalizerSession = session
            }
            val current = equalizer ?: return
            val min = current.bandLevelRange[0].toInt()
            val max = current.bandLevelRange[1].toInt()
            val bands = minOf(current.numberOfBands.toInt(), levels.size)
            for (band in 0 until bands) {
                current.setBandLevel(band.toShort(), levels[band].coerceIn(min, max).toShort())
            }
            current.setEnabled(true)
        } catch (e: Exception) {
            // Si el efecto quedó inservible, el siguiente intento crea otro.
            releaseEqualizer()
            throw e
        }
    }

    private fun releaseEqualizer() {
        equalizer?.release()
        equalizer = null
        equalizerSession = 0
    }
}
