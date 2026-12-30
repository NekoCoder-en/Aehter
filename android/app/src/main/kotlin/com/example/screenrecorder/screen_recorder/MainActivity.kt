package com.example.screenrecorder.screen_recorder

import android.annotation.SuppressLint
import android.content.Intent
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaScannerConnection
import android.os.Handler
import android.os.Looper
import android.webkit.WebView
import android.webkit.WebViewClient
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONTokener
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val CHANNEL = "com.example.screenrecorder.screen_recorder/media_muxer"
    }

    private val ioExecutor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var jsWebView: WebView? = null
    private var jsInitialized = false
    private val pendingJsReadyCallbacks = mutableListOf<() -> Unit>()
    private var jsPageLoaded = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AetherChannel.register(flutterEngine.dartExecutor.binaryMessenger, applicationContext)
        AetherChannel.attach(this)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "initJs" -> {
                        val initCode = call.argument<String>("initCode") ?: ""
                        initJsEngine(initCode, result)
                    }
                    "evalJs" -> {
                        val code = call.argument<String>("code")
                        if (code.isNullOrEmpty()) {
                            result.error("INVALID_ARGS", "Missing JS code", null)
                        } else {
                            evalJs(code, result)
                        }
                    }
                    "muxVideoAndAudio" -> {
                        val videoPath = call.argument<String>("videoPath")
                        val audioPath = call.argument<String>("audioPath")
                        val outputPath = call.argument<String>("outputPath")
                        if (videoPath == null || audioPath == null || outputPath == null) {
                            result.error("INVALID_ARGS", "Missing file paths for muxing", null)
                        } else {
                            ioExecutor.execute {
                                try {
                                    muxVideoAndAudio(videoPath, audioPath, outputPath)
                                    mainHandler.post { result.success(outputPath) }
                                } catch (e: Exception) {
                                    mainHandler.post {
                                        result.error("MUX_ERROR", e.message ?: "Error muxing video and audio", null)
                                    }
                                }
                            }
                        }
                    }
                    "convertToM4a" -> {
                        val inputPath = call.argument<String>("inputPath")
                        val outputPath = call.argument<String>("outputPath")
                        val bitrate = call.argument<Int>("bitrate") ?: 128000
                        if (inputPath == null || outputPath == null) {
                            result.error("INVALID_ARGS", "Missing file paths for audio conversion", null)
                        } else {
                            ioExecutor.execute {
                                try {
                                    convertOrRemuxToM4a(inputPath, outputPath, bitrate)
                                    mainHandler.post { result.success(outputPath) }
                                } catch (e: Exception) {
                                    mainHandler.post {
                                        result.error("AUDIO_CONVERT_ERROR", e.message ?: "Error converting audio", null)
                                    }
                                }
                            }
                        }
                    }
                    "scanMedia" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.success(false)
                        } else {
                            var completed = false
                            val timeoutRunnable = Runnable {
                                if (!completed) {
                                    completed = true
                                    result.success(false)
                                }
                            }
                            mainHandler.postDelayed(timeoutRunnable, 4000)
                            MediaScannerConnection.scanFile(applicationContext, arrayOf(path), null) { _, _ ->
                                mainHandler.post {
                                    mainHandler.removeCallbacks(timeoutRunnable)
                                    if (!completed) {
                                        completed = true
                                        result.success(true)
                                    }
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun ensureWebViewReady(onReady: () -> Unit) {
        if (jsWebView != null && jsPageLoaded) {
            onReady()
            return
        }
        pendingJsReadyCallbacks.add(onReady)
        if (jsWebView != null) return

        val wv = WebView(applicationContext)
        wv.settings.javaScriptEnabled = true
        wv.settings.domStorageEnabled = false
        wv.webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView?, url: String?) {
                if (!jsPageLoaded) {
                    jsPageLoaded = true
                    val callbacks = pendingJsReadyCallbacks.toList()
                    pendingJsReadyCallbacks.clear()
                    callbacks.forEach { it() }
                }
            }
        }
        jsWebView = wv
        wv.loadDataWithBaseURL(
            "https://www.youtube.com",
            "<!DOCTYPE html><html><head></head><body></body></html>",
            "text/html",
            "utf-8",
            null
        )
    }

    private fun initJsEngine(initCode: String, result: MethodChannel.Result) {
        ensureWebViewReady {
            if (jsInitialized) {
                result.success(true)
                return@ensureWebViewReady
            }
            jsWebView?.evaluateJavascript("$initCode; 'ok';") { raw ->
                val unwrapped = unwrapJsResult(raw)
                if (unwrapped == "ok") {
                    jsInitialized = true
                    result.success(true)
                } else {
                    // Still mark initialized if global jsc exists
                    jsWebView?.evaluateJavascript("typeof jsc === 'function' ? 'ok' : 'fail'") { check ->
                        if (unwrapJsResult(check) == "ok") {
                            jsInitialized = true
                            result.success(true)
                        } else {
                            result.error("JS_INIT_ERROR", "Failed to initialize EJS engine: $raw", null)
                        }
                    }
                }
            }
        }
    }

    private fun evalJs(code: String, result: MethodChannel.Result) {
        ensureWebViewReady {
            val script = """
                (function() {
                    try {
                        return $code;
                    } catch (e) {
                        return '__ERR__:' + (e && e.message ? e.message : String(e));
                    }
                })()
            """.trimIndent()
            jsWebView?.evaluateJavascript(script) { raw ->
                val unwrapped = unwrapJsResult(raw)
                if (unwrapped == null || unwrapped == "null" || unwrapped.startsWith("__ERR__:")) {
                    result.error("JS_EVAL_ERROR", unwrapped ?: "Null JS result", null)
                } else {
                    result.success(unwrapped)
                }
            }
        }
    }

    private fun unwrapJsResult(raw: String?): String? {
        if (raw == null || raw == "null") return null
        return try {
            val parsed = JSONTokener(raw).nextValue()
            parsed?.toString()
        } catch (_: Exception) {
            raw
        }
    }

    @SuppressLint("WrongConstant")
    private fun muxVideoAndAudio(videoPath: String, audioPath: String, outputPath: String) {
        val outFile = File(outputPath)
        outFile.parentFile?.mkdirs()
        if (outFile.exists()) outFile.delete()

        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        var muxer: MediaMuxer? = null

        try {
            videoExtractor.setDataSource(videoPath)
            audioExtractor.setDataSource(audioPath)

            var videoTrackIndex = -1
            var videoFormat: MediaFormat? = null
            for (i in 0 until videoExtractor.trackCount) {
                val format = videoExtractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("video/")) {
                    videoExtractor.selectTrack(i)
                    videoTrackIndex = i
                    videoFormat = format
                    break
                }
            }
            if (videoTrackIndex == -1 || videoFormat == null) {
                throw IllegalStateException("No video track found in $videoPath")
            }

            var audioTrackIndex = -1
            var audioFormat: MediaFormat? = null
            for (i in 0 until audioExtractor.trackCount) {
                val format = audioExtractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("audio/")) {
                    audioExtractor.selectTrack(i)
                    audioTrackIndex = i
                    audioFormat = format
                    break
                }
            }
            if (audioTrackIndex == -1 || audioFormat == null) {
                throw IllegalStateException("No audio track found in $audioPath")
            }

            muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            val muxVideoTrack = muxer.addTrack(videoFormat)
            val muxAudioTrack = muxer.addTrack(audioFormat)
            muxer.start()

            val bufferSize = 1024 * 1024 // 1 MB buffer for 1080p/4K keyframes
            val buffer = ByteBuffer.allocate(bufferSize)
            val bufferInfo = MediaCodec.BufferInfo()

            // Copy video samples
            videoExtractor.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            while (true) {
                bufferInfo.offset = 0
                bufferInfo.size = videoExtractor.readSampleData(buffer, 0)
                if (bufferInfo.size < 0) break
                bufferInfo.presentationTimeUs = videoExtractor.sampleTime
                bufferInfo.flags = videoExtractor.sampleFlags
                muxer.writeSampleData(muxVideoTrack, buffer, bufferInfo)
                videoExtractor.advance()
            }

            // Copy audio samples
            audioExtractor.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            while (true) {
                bufferInfo.offset = 0
                bufferInfo.size = audioExtractor.readSampleData(buffer, 0)
                if (bufferInfo.size < 0) break
                bufferInfo.presentationTimeUs = audioExtractor.sampleTime
                bufferInfo.flags = audioExtractor.sampleFlags
                muxer.writeSampleData(muxAudioTrack, buffer, bufferInfo)
                audioExtractor.advance()
            }

            muxer.stop()
        } finally {
            try { videoExtractor.release() } catch (_: Exception) {}
            try { audioExtractor.release() } catch (_: Exception) {}
            try { muxer?.release() } catch (_: Exception) {}
        }
    }

    @SuppressLint("WrongConstant")
    private fun convertOrRemuxToM4a(inputPath: String, outputPath: String, targetBitrate: Int) {
        val outFile = File(outputPath)
        outFile.parentFile?.mkdirs()
        if (outFile.exists()) outFile.delete()

        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(inputPath)
            var audioTrack = -1
            var inputFormat: MediaFormat? = null
            var inputMime = ""

            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("audio/")) {
                    audioTrack = i
                    inputFormat = format
                    inputMime = mime
                    break
                }
            }
            if (audioTrack == -1 || inputFormat == null) {
                throw IllegalStateException("No audio track found in $inputPath")
            }
            extractor.selectTrack(audioTrack)

            // Fast path: already AAC (audio/mp4a-latm) -> direct packet remux into clean non-fragmented M4A
            if (inputMime.startsWith("audio/mp4a")) {
                var muxer: MediaMuxer? = null
                try {
                    muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                    val dstTrack = muxer.addTrack(inputFormat)
                    muxer.start()

                    val buffer = ByteBuffer.allocate(256 * 1024)
                    val info = MediaCodec.BufferInfo()
                    extractor.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                    while (true) {
                        info.offset = 0
                        info.size = extractor.readSampleData(buffer, 0)
                        if (info.size < 0) break
                        info.presentationTimeUs = extractor.sampleTime
                        info.flags = extractor.sampleFlags
                        muxer.writeSampleData(dstTrack, buffer, info)
                        extractor.advance()
                    }
                    muxer.stop()
                } finally {
                    try { muxer?.release() } catch (_: Exception) {}
                }
                return
            }

            // Transcode path: WebM/Opus or Vorbis -> AAC-LC M4A at targetBitrate
            transcodeToAacM4a(extractor, inputFormat, inputMime, outputPath, targetBitrate)
        } finally {
            try { extractor.release() } catch (_: Exception) {}
        }
    }

        private fun transcodeToAacM4a(
        extractor: MediaExtractor,
        inputFormat: MediaFormat,
        inputMime: String,
        outputPath: String,
        targetBitrate: Int
    ) {
        var decoder: MediaCodec? = null
        var encoder: MediaCodec? = null
        var muxer: MediaMuxer? = null
        var muxerStarted = false
        var muxerTrack = -1

        try {
            decoder = MediaCodec.createDecoderByType(inputMime)
            decoder.configure(inputFormat, null, null, 0)
            decoder.start()

            var currentSampleRate =
                if (inputFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE))
                    inputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE) else 48000
            var currentChannels =
                if (inputFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT))
                    inputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceIn(1, 2) else 2

            fun ensureEncoderStarted(pcmFormat: MediaFormat): MediaCodec {
                encoder?.let { return it }
                val sampleRate = if (pcmFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE))
                    pcmFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE) else currentSampleRate
                val channelCount = (if (pcmFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT))
                    pcmFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT) else currentChannels).coerceIn(1, 2)
                val safeBitrate = targetBitrate.coerceIn(48000, 256000)

                val outFormat = MediaFormat.createAudioFormat(
                    MediaFormat.MIMETYPE_AUDIO_AAC,
                    sampleRate,
                    channelCount
                ).apply {
                    setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                    setInteger(MediaFormat.KEY_BIT_RATE, safeBitrate)
                    setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 262144)
                }

                val enc = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
                enc.configure(outFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                enc.start()
                encoder = enc
                return enc
            }

            muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)

            val decInfo = MediaCodec.BufferInfo()
            val encInfo = MediaCodec.BufferInfo()
            var extractorDone = false
            var decoderDone = false
            var eosSent = false
            var encoderDone = false

            var pendingPcm: ByteArray? = null
            var pendingOff = 0
            var pendingPtsUs = 0L
            var pendingEos = false

            // 5 min de margen como red de seguridad; ya no debería tardar ni 15s.
            val deadlineMs = System.currentTimeMillis() + 300_000L

            while (!encoderDone) {
                if (System.currentTimeMillis() > deadlineMs) {
                    throw IllegalStateException("Audio transcode timed out")
                }
                var didWork = false

                // 1) Extractor -> Decoder (sin bloquear)
                if (!extractorDone) {
                    val inIdx = decoder.dequeueInputBuffer(0)
                    if (inIdx >= 0) {
                        val inBuf = decoder.getInputBuffer(inIdx)!!
                        inBuf.clear()
                        val n = extractor.readSampleData(inBuf, 0)
                        if (n < 0) {
                            decoder.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            extractorDone = true
                        } else {
                            decoder.queueInputBuffer(
                                inIdx, 0, n, extractor.sampleTime.coerceAtLeast(0L), 0
                            )
                            extractor.advance()
                        }
                        didWork = true
                    }
                }

                // 2) Decoder -> buffer PCM pendiente (libera SIEMPRE el buffer)
                if (pendingPcm == null && !decoderDone) {
                    val outIdx = decoder.dequeueOutputBuffer(decInfo, 0)
                    when {
                        outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            val fmt = decoder.outputFormat
                            if (fmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                                currentSampleRate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                            }
                            if (fmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                                currentChannels = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceIn(1, 2)
                            }
                            ensureEncoderStarted(fmt)
                            didWork = true
                        }
                        outIdx >= 0 -> {
                            val isEos = (decInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                            if (decInfo.size > 0) {
                                val buf = decoder.getOutputBuffer(outIdx)
                                if (buf != null) {
                                    buf.limit(decInfo.offset + decInfo.size)
                                    buf.position(decInfo.offset)
                                    val pcm = ByteArray(decInfo.size)
                                    buf.get(pcm)
                                    pendingPcm = pcm
                                    pendingOff = 0
                                    pendingPtsUs = decInfo.presentationTimeUs.coerceAtLeast(0L)
                                    pendingEos = isEos
                                }
                            }
                            decoder.releaseOutputBuffer(outIdx, false)
                            if (isEos) {
                                // EOS ya consumido del decoder: NUNCA volver a pedirle salida.
                                decoderDone = true
                                if (pendingPcm == null) {
                                    pendingEos = true
                                    // Enviamos el EOS sin datos en el paso 3.
                                    pendingPcm = ByteArray(0)
                                }
                            }
                            didWork = true
                        }
                    }
                }

                // 3) Buffer PCM pendiente -> Encoder (non-blocking)
                val pcm = pendingPcm
                if (pcm != null && pendingEos && pcm.isEmpty() && pendingOff == 0) {
                    // Caso EOS puro (sin PCM)
                    val enc = ensureEncoderStarted(inputFormat)
                    val encInIdx = enc.dequeueInputBuffer(0)
                    if (encInIdx >= 0) {
                        enc.queueInputBuffer(encInIdx, 0, 0, pendingPtsUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        eosSent = true
                        pendingPcm = null
                        pendingEos = false
                        didWork = true
                    }
                } else if (pcm != null) {
                    val enc = ensureEncoderStarted(inputFormat)
                    val encInIdx = enc.dequeueInputBuffer(0)
                    if (encInIdx >= 0) {
                        val encInBuf = enc.getInputBuffer(encInIdx)!!
                        encInBuf.clear()
                        val remaining = pcm.size - pendingOff
                        val toCopy = minOf(remaining, encInBuf.remaining())
                        if (toCopy > 0) encInBuf.put(pcm, pendingOff, toCopy)
                        pendingOff += toCopy
                        val isLastChunk = pendingOff >= pcm.size
                        val flags = if (isLastChunk && pendingEos) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0
                        enc.queueInputBuffer(encInIdx, 0, toCopy, pendingPtsUs, flags)

                        val bytesPerSec = (currentSampleRate * currentChannels * 2).coerceAtLeast(1)
                        pendingPtsUs += (toCopy * 1_000_000L) / bytesPerSec

                        if (isLastChunk) {
                            if (pendingEos) eosSent = true
                            pendingPcm = null
                            pendingOff = 0
                        }
                        didWork = true
                    }
                }

                // 4) Encoder -> muxer (drena TODOS los buffers disponibles)
                val enc = encoder
                if (enc != null) {
                    while (true) {
                        val outIdx = enc.dequeueOutputBuffer(encInfo, 0)
                        when {
                            outIdx == MediaCodec.INFO_TRY_AGAIN_LATER -> break
                            outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                                if (!muxerStarted) {
                                    muxerTrack = muxer.addTrack(enc.outputFormat)
                                    muxer.start()
                                    muxerStarted = true
                                    didWork = true
                                }
                            }
                            outIdx >= 0 -> {
                                val isConfig = (encInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                                val outBuf = enc.getOutputBuffer(outIdx)
                                if (!isConfig && encInfo.size > 0 && muxerStarted && outBuf != null) {
                                    outBuf.limit(encInfo.offset + encInfo.size)
                                    outBuf.position(encInfo.offset)
                                    muxer.writeSampleData(muxerTrack, outBuf, encInfo)
                                }
                                enc.releaseOutputBuffer(outIdx, false)
                                didWork = true
                                if (encInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                                    encoderDone = true
                                    break
                                }
                            }
                        }
                    }
                }

                // Solo cede CPU cuando de verdad no hubo nada que hacer.
                if (!didWork) Thread.sleep(1)
            }

            if (muxerStarted) {
                muxer.stop()
            }
        } finally {
            try { decoder?.stop() } catch (_: Exception) {}
            try { decoder?.release() } catch (_: Exception) {}
            try { encoder?.stop() } catch (_: Exception) {}
            try { encoder?.release() } catch (_: Exception) {}
            try { muxer?.release() } catch (_: Exception) {}
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        AetherChannel.onActivityResult(requestCode, resultCode)
    }

    override fun onDestroy() {
        AetherChannel.detach(this)
        jsWebView?.destroy()
        jsWebView = null
        jsPageLoaded = false
        jsInitialized = false
        super.onDestroy()
    }
}
