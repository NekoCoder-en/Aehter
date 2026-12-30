package com.example.screenrecorder.screen_recorder

import android.app.Activity
import android.app.PendingIntent
import android.app.RecoverableSecurityException
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.IntentSender
import android.media.AudioManager
import android.media.MediaScannerConnection
import android.media.audiofx.Equalizer
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.RandomAccessFile
import java.util.concurrent.Executors

/**
 * Ecualizador, archivos de música e información de la app.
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

    private const val PERMISSION_REQUEST = 7301
    private val fileExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var activity: Activity? = null
    private var pendingPermission: ((Boolean) -> Unit)? = null

    fun attach(activity: Activity) {
        this.activity = activity
    }

    fun detach(activity: Activity) {
        if (this.activity !== activity) return
        this.activity = null
        finishPermission(false)
    }

    fun onActivityResult(requestCode: Int, resultCode: Int) {
        if (requestCode == PERMISSION_REQUEST) finishPermission(resultCode == Activity.RESULT_OK)
    }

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
                    "hasTags" -> inBackground(result) {
                        RandomAccessFile(call.argument<String>("path")!!, "r").use { Mp4Tagger.hasTags(it.channel) }
                    }
                    "writeTags" -> inBackground(result) {
                        val path = call.argument<String>("path")!!
                        writeTags(
                            appContext,
                            path,
                            call.argument<Number>("id")?.toLong(),
                            call.argument<String>("title"),
                            call.argument<String>("artist"),
                            call.argument<String>("album"),
                            call.argument<ByteArray>("cover")
                        )
                        MediaScannerConnection.scanFile(appContext, arrayOf(path), null, null)
                    }
                    "requestWrite" -> {
                        val ids = call.argument<List<Number>>("ids").orEmpty().map { it.toLong() }
                        requestWrite(ids) { result.success(it) }
                    }
                    "deleteAudio" -> deleteAudio(call.argument<Number>("id")!!.toLong()) { result.success(it) }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("NATIVE_ERROR", e.message, null)
            }
        }
    }

    /** Corre [work] fuera del hilo principal y responde con lo que devuelva. */
    private fun inBackground(result: MethodChannel.Result, work: () -> Any?) {
        fileExecutor.execute {
            try {
                val value = work()
                mainHandler.post { result.success(if (value is Unit) null else value) }
            } catch (e: Exception) {
                mainHandler.post { result.error("NATIVE_ERROR", e.message, null) }
            }
        }
    }

    private fun audioUri(id: Long): Uri =
        ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id)

    /**
     * Los archivos que descargó esta instalación se abren directo. Los demás
     * solo por MediaStore y con el permiso que da [requestWrite].
     */
    private fun writeTags(
        context: Context,
        path: String,
        id: Long?,
        title: String?,
        artist: String?,
        album: String?,
        cover: ByteArray?
    ) {
        val direct = try {
            RandomAccessFile(path, "rw")
        } catch (e: IOException) {
            if (id == null) throw e
            null
        }
        if (direct != null) {
            direct.use { Mp4Tagger.write(it.channel, it.channel, title, artist, album, cover) }
            return
        }
        val descriptor = context.contentResolver.openFileDescriptor(audioUri(id!!), "rw")
            ?: throw IOException("No se pudo abrir la canción")
        descriptor.use {
            val reader = FileInputStream(it.fileDescriptor).channel
            val writer = FileOutputStream(it.fileDescriptor).channel
            Mp4Tagger.write(reader, writer, title, artist, album, cover)
        }
    }

    /** Pide de una sola vez permiso para modificar varias canciones (Android 11+). */
    private fun requestWrite(ids: List<Long>, done: (Boolean) -> Unit) {
        val host = activity
        if (host == null || ids.isEmpty() || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            done(false)
            return
        }
        val request: PendingIntent = MediaStore.createWriteRequest(host.contentResolver, ids.map(::audioUri))
        askPermission(host, request.intentSender, done)
    }

    /**
     * Borra una canción que no es de esta instalación: Android le pregunta al
     * usuario. Responde false si no la borró.
     */
    private fun deleteAudio(id: Long, done: (Boolean) -> Unit) {
        val host = activity
        if (host == null) {
            done(false)
            return
        }
        val uri = audioUri(id)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val request = MediaStore.createDeleteRequest(host.contentResolver, listOf(uri))
            askPermission(host, request.intentSender, done)
            return
        }
        try {
            done(host.contentResolver.delete(uri, null, null) > 0)
        } catch (e: SecurityException) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || e !is RecoverableSecurityException) throw e
            askPermission(host, e.userAction.actionIntent.intentSender) { granted ->
                done(granted && host.contentResolver.delete(uri, null, null) > 0)
            }
        }
    }

    private fun askPermission(host: Activity, sender: IntentSender, done: (Boolean) -> Unit) {
        if (pendingPermission != null) {
            done(false)
            return
        }
        pendingPermission = done
        try {
            host.startIntentSenderForResult(sender, PERMISSION_REQUEST, null, 0, 0, 0)
        } catch (e: IntentSender.SendIntentException) {
            finishPermission(false)
        }
    }

    private fun finishPermission(granted: Boolean) {
        val done = pendingPermission ?: return
        pendingPermission = null
        done(granted)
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
