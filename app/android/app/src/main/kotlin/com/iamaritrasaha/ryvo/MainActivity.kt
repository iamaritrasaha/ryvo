package com.iamaritrasaha.ryvo

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.OpenableColumns
import android.provider.Settings
import android.speech.tts.TextToSpeech
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.math.BigInteger
import java.net.Inet4Address
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import java.util.ArrayDeque
import java.util.Base64
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Hosts the native Android NSD (mDNS) discovery channel for finding Ryvo boards.
 * Browses strictly `_ryvo._tcp.` for paired-only Ryvo boards (TXT metadata:
 * friendly_name, project_name, project_version, mac, board, proto).
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val DISCOVERY_CHANNEL = "com.iamaritrasaha.ryvo/discovery"
        private const val TTS_CHANNEL = "com.iamaritrasaha.ryvo/tts"
        private const val FILE_PICKER_CHANNEL = "com.iamaritrasaha.ryvo/file_picker"
        private const val CRYPTO_CHANNEL = "com.iamaritrasaha.ryvo/crypto"
        private const val AUDIO_CHANNEL = "com.iamaritrasaha.ryvo/audio"
        private const val OFFLINE_VOICE_CHANNEL = "com.iamaritrasaha.ryvo/offline_voice"
        private const val WIFI_AP_CHANNEL = "com.iamaritrasaha.ryvo/wifi_ap"
        private const val REQ_PICK_BIN = 9013
        private const val REQ_CAMERA = 9014
        private const val REQ_MIC = 9015
        private const val RECORD_SAMPLE_RATE = 16000
        private const val MAX_RECORD_SECONDS = 30
        private const val RYVO_SERVICE_TYPE = "_ryvo._tcp."
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val resolveExecutor = Executors.newSingleThreadExecutor()
    private var discoveryChannel: MethodChannel? = null
    private var nsdManager: NsdManager? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var tts: TextToSpeech? = null
    @Volatile
    private var ttsReady = false
    private var ttsInitializing = false
    private val ttsInitWaiters = mutableListOf<() -> Unit>()
    private var mediaPlayer: MediaPlayer? = null
    private var pendingFileResult: MethodChannel.Result? = null
    private var pendingCameraResult: MethodChannel.Result? = null
    private var pendingMicResult: MethodChannel.Result? = null
    private val playbackExecutor = Executors.newSingleThreadExecutor()
    private val recordExecutor = Executors.newSingleThreadExecutor()
    private val playbackGen = AtomicLong(0L)
    @Volatile
    private var activeAudioTrack: AudioTrack? = null
    @Volatile
    private var recording = false
    private val micLevelMilli = AtomicInteger(0)
    @Volatile
    private var audioRecord: AudioRecord? = null
    @Volatile
    private var recordedStream: ByteArrayOutputStream? = null
    private val recordLock = Any()
    private class SoftApRequest(
        val callback: ConnectivityManager.NetworkCallback,
        val replyOnce: (Map<String, Any>) -> Unit,
        val answered: AtomicBoolean,
        @Volatile var timeoutRunnable: Runnable? = null,
    )

    @Volatile
    private var activeSoftApRequest: SoftApRequest? = null

    @Volatile
    private var discovering = false
    private val discoveryGeneration = AtomicLong(0L)
    private val discoveryListeners = CopyOnWriteArrayList<NsdManager.DiscoveryListener>()
    private val activeCallbacks = ConcurrentHashMap<Pair<String, String>, NsdManager.ServiceInfoCallback>()

    // Serialized resolve queue for Android < 14 (API < 34) where concurrent resolveService fails.
    private val resolveQueue = ArrayDeque<NsdServiceInfo>()
    private var resolvingLegacy = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        nsdManager = getSystemService(Context.NSD_SERVICE) as? NsdManager
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DISCOVERY_CHANNEL)
        discoveryChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startDiscovery" -> {
                    startDiscovery()
                    result.success(null)
                }
                "stopDiscovery" -> {
                    stopDiscovery()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, TTS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getVoices" -> {
                        withLazyTts { engine ->
                            if (engine == null) {
                                result.success(emptyList<Map<String, Any>>())
                            } else {
                                val list = try {
                                    engine.voices?.map { v ->
                                        mapOf(
                                            "voiceId" to v.name,
                                            "name" to v.name,
                                            "locale" to v.locale.toLanguageTag(),
                                            "localService" to !v.isNetworkConnectionRequired,
                                        )
                                    } ?: emptyList()
                                } catch (_: Exception) {
                                    emptyList()
                                }
                                result.success(list)
                            }
                        }
                    }
                    "speak" -> {
                        val text = call.argument<String>("text") ?: ""
                        if (text.isBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val localeTag = call.argument<String>("locale") ?: "en-IN"
                        val voiceId = call.argument<String>("voiceId") ?: ""
                        val rate = (call.argument<Double>("rate") ?: 0.98).toFloat().coerceIn(0.6f, 1.6f)
                        val pitch = (call.argument<Double>("pitch") ?: 1.02).toFloat().coerceIn(0.7f, 1.4f)
                        withLazyTts { engine ->
                            if (engine == null) {
                                result.success(false)
                            } else {
                                try {
                                    engine.setSpeechRate(rate)
                                    engine.setPitch(pitch)
                                    val matched = if (voiceId.isNotEmpty()) {
                                        engine.voices?.firstOrNull { it.name == voiceId }
                                    } else {
                                        null
                                    }
                                    if (matched != null) {
                                        engine.voice = matched
                                    } else {
                                        // No explicit voice matched: prefer a
                                        // voice with an explicit #female marker
                                        // for the locale (June is always
                                        // female) before the engine default,
                                        // which is male on many devices.
                                        val tag = Locale.forLanguageTag(localeTag)
                                        val female = engine.voices?.firstOrNull {
                                            it.name.contains("#female", ignoreCase = true) &&
                                                it.locale.language == tag.language &&
                                                it.locale.country == tag.country
                                        } ?: engine.voices?.firstOrNull {
                                            it.name.contains("#female", ignoreCase = true)
                                        }
                                        if (female != null) {
                                            engine.voice = female
                                        } else {
                                            engine.language = tag
                                        }
                                    }
                                    val rc = engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "ryvo_june")
                                    result.success(rc == TextToSpeech.SUCCESS)
                                } catch (_: Exception) {
                                    result.success(false)
                                }
                            }
                        }
                    }
                    "stop" -> {
                        // Never start Android TTS just to stop it.
                        try {
                            tts?.stop()
                        } catch (_: Exception) {}
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FILE_PICKER_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "pickBin") {
                    if (pendingFileResult != null) {
                        result.error("busy", "File picker is already open.", null)
                        return@setMethodCallHandler
                    }
                    pendingFileResult = result
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_PICK_BIN)
                    } catch (_: Exception) {
                        pendingFileResult = null
                        result.success(null)
                    }
                } else if (call.method == "getCacheDir") {
                    // App cache dir for app-driven firmware downloads.
                    result.success(cacheDir.absolutePath)
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WIFI_AP_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "connectSoftAp" -> {
                        val ssid = call.argument<String>("ssid")?.trim() ?: ""
                        val password = call.argument<String>("password") ?: ""
                        connectSoftAp(ssid, password, result)
                    }
                    "disconnectSoftAp" -> {
                        disconnectSoftAp()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CRYPTO_CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "generateEcdhP256" -> {
                            val kpg = KeyPairGenerator.getInstance("EC")
                            kpg.initialize(ECGenParameterSpec("secp256r1"))
                            val kp = kpg.generateKeyPair()
                            val ecPub = kp.public as ECPublicKey
                            val x = bigIntTo32(ecPub.w.affineX)
                            val y = bigIntTo32(ecPub.w.affineY)
                            val sec1 = ByteArray(65)
                            sec1[0] = 0x04
                            System.arraycopy(x, 0, sec1, 1, 32)
                            System.arraycopy(y, 0, sec1, 33, 32)
                            result.success(
                                mapOf(
                                    "privPkcs8" to kp.private.encoded,
                                    "pubSec1" to sec1,
                                )
                            )
                        }
                        "ecdhShared" -> {
                            val privBytes = call.argument<ByteArray>("privPkcs8")!!
                            val peerSec1 = call.argument<ByteArray>("peerPubSec1")!!
                            require(peerSec1.size == 65 && peerSec1[0] == 0x04.toByte()) { "Invalid P-256 point" }
                            val kf = KeyFactory.getInstance("EC")
                            val priv = kf.generatePrivate(PKCS8EncodedKeySpec(privBytes))
                            // Wrap raw 65-byte uncompressed SEC1 point into X.509 SPKI for secp256r1.
                            val spkiHeader = byteArrayOf(
                                0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86.toByte(),
                                0x48, 0xCE.toByte(), 0x3D, 0x02, 0x01, 0x06, 0x08, 0x2A,
                                0x86.toByte(), 0x48, 0xCE.toByte(), 0x3D, 0x03, 0x01, 0x07,
                                0x03, 0x42, 0x00,
                            )
                            val spki = ByteArray(spkiHeader.size + peerSec1.size)
                            System.arraycopy(spkiHeader, 0, spki, 0, spkiHeader.size)
                            System.arraycopy(peerSec1, 0, spki, spkiHeader.size, peerSec1.size)
                            val pub = kf.generatePublic(X509EncodedKeySpec(spki))
                            val ka = KeyAgreement.getInstance("ECDH")
                            ka.init(priv)
                            ka.doPhase(pub, true)
                            result.success(ka.generateSecret())
                        }
                        "hmacSha256" -> {
                            val key = call.argument<ByteArray>("key")!!
                            val msg = call.argument<ByteArray>("msg")!!
                            val mac = Mac.getInstance("HmacSHA256")
                            mac.init(SecretKeySpec(key, "HmacSHA256"))
                            result.success(mac.doFinal(msg))
                        }
                        "aesGcmEncrypt" -> {
                            val key = call.argument<ByteArray>("key")!!
                            val nonce = call.argument<ByteArray>("nonce")!!
                            val aad = call.argument<ByteArray>("aad") ?: ByteArray(0)
                            val pt = call.argument<ByteArray>("pt") ?: ByteArray(0)
                            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                            cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
                            if (aad.isNotEmpty()) cipher.updateAAD(aad)
                            result.success(cipher.doFinal(pt))
                        }
                        "aesGcmDecrypt" -> {
                            val key = call.argument<ByteArray>("key")!!
                            val nonce = call.argument<ByteArray>("nonce")!!
                            val aad = call.argument<ByteArray>("aad") ?: ByteArray(0)
                            val ct = call.argument<ByteArray>("ct")!!
                            try {
                                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                                cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
                                if (aad.isNotEmpty()) cipher.updateAAD(aad)
                                result.success(cipher.doFinal(ct))
                            } catch (_: Exception) {
                                result.success(null)
                            }
                        }
                        "sha256Bytes" -> {
                            val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                            val md = MessageDigest.getInstance("SHA-256")
                            result.success(md.digest(bytes))
                        }
                        "sha256File" -> {
                            val path = call.argument<String>("path")!!
                            resolveExecutor.execute {
                                try {
                                    val md = MessageDigest.getInstance("SHA-256")
                                    FileInputStream(File(path)).use { fis ->
                                        val buf = ByteArray(16 * 1024)
                                        while (true) {
                                            val n = fis.read(buf)
                                            if (n <= 0) break
                                            md.update(buf, 0, n)
                                        }
                                    }
                                    val digest = md.digest()
                                    mainHandler.post { result.success(digest) }
                                } catch (e: Exception) {
                                    mainHandler.post { result.error("io", e.message, null) }
                                }
                            }
                        }
                        "requestCameraPermission" -> {
                            if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                                result.success(true)
                            } else if (pendingCameraResult != null) {
                                result.success(false)
                            } else {
                                pendingCameraResult = result
                                requestPermissions(arrayOf(Manifest.permission.CAMERA), REQ_CAMERA)
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("crypto_error", e.message ?: "Crypto failure", null)
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "playWav" -> {
                        val wav = call.argument<ByteArray>("bytes")
                        if (wav == null || wav.size < 44) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            stopAudio()
                            val file = File(cacheDir, "ryvo_tts.wav")
                            FileOutputStream(file).use { it.write(wav) }
                            val mp = MediaPlayer().apply {
                                setAudioAttributes(
                                    AudioAttributes.Builder()
                                        .setUsage(AudioAttributes.USAGE_ASSISTANT)
                                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                                        .build()
                                )
                                setDataSource(file.absolutePath)
                                setOnCompletionListener {
                                    stopAudio()
                                }
                                setOnErrorListener { _, _, _ ->
                                    stopAudio()
                                    true
                                }
                                prepare()
                                start()
                            }
                            mediaPlayer = mp
                            result.success(true)
                        } catch (_: Exception) {
                            stopAudio()
                            result.success(false)
                        }
                    }
                    "stop" -> {
                        stopAudio()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, OFFLINE_VOICE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getModelsDir" -> {
                        val dir = File(filesDir, "ryvo_offline_models")
                        if (!dir.exists()) dir.mkdirs()
                        result.success(dir.absolutePath)
                    }
                    "getAvailableStorageBytes" -> {
                        try {
                            val stat = StatFs(filesDir.absolutePath)
                            result.success(stat.availableBytes)
                        } catch (_: Exception) {
                            result.success(-1L)
                        }
                    }
                    "hasMicPermission" -> {
                        result.success(checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED)
                    }
                    "openAppSettings" -> {
                        try {
                            val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                                data = Uri.fromParts("package", packageName, null)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "getMicAmplitude" -> {
                        result.success(micLevelMilli.get() / 1000.0)
                    }
                    "requestMicPermission" -> {
                        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                            result.success(true)
                        } else if (pendingMicResult != null) {
                            result.success(false)
                        } else {
                            pendingMicResult = result
                            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQ_MIC)
                        }
                    }
                    "startRecording" -> {
                        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                            result.error("mic_permission", "Microphone permission denied. Allow mic access in Android Settings.", null)
                        } else {
                            val err = startPcmRecording()
                            if (err == null) {
                                result.success(true)
                            } else {
                                result.error("mic_error", err, null)
                            }
                        }
                    }
                    "stopRecording" -> {
                        val bytes = stopPcmRecording(discard = false)
                        result.success(bytes)
                    }
                    "cancelRecording" -> {
                        stopPcmRecording(discard = true)
                        result.success(null)
                    }
                    "playPcm16" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val sampleRate = call.argument<Int>("sampleRate") ?: 24000
                        if (bytes == null || bytes.isEmpty() || sampleRate < 8000) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        playPcm16Interruptible(bytes, sampleRate, result)
                    }
                    "stopPlayback" -> {
                        stopPcmPlayback()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun withLazyTts(onReady: (TextToSpeech?) -> Unit) {
        val existing = tts
        if (ttsReady && existing != null) {
            onReady(existing)
            return
        }
        ttsInitWaiters.add { onReady(if (ttsReady) tts else null) }
        if (ttsInitializing) return
        ttsInitializing = true
        try {
            tts = TextToSpeech(applicationContext) { status ->
                mainHandler.post {
                    ttsReady = status == TextToSpeech.SUCCESS
                    ttsInitializing = false
                    val waiters = ttsInitWaiters.toList()
                    ttsInitWaiters.clear()
                    waiters.forEach { it() }
                }
            }
        } catch (_: Exception) {
            ttsInitializing = false
            ttsReady = false
            val waiters = ttsInitWaiters.toList()
            ttsInitWaiters.clear()
            waiters.forEach { it() }
        }
    }

    private fun bigIntTo32(v: BigInteger): ByteArray {
        val raw = v.toByteArray()
        val out = ByteArray(32)
        if (raw.size <= 32) {
            System.arraycopy(raw, 0, out, 32 - raw.size, raw.size)
        } else {
            System.arraycopy(raw, raw.size - 32, out, 0, 32)
        }
        return out
    }

    private fun stopAudio() {
        try {
            mediaPlayer?.stop()
        } catch (_: Exception) {}
        try {
            mediaPlayer?.release()
        } catch (_: Exception) {}
        mediaPlayer = null
        try {
            File(cacheDir, "ryvo_tts.wav").delete()
        } catch (_: Exception) {}
    }

    private fun startPcmRecording(): String? {
        synchronized(recordLock) {
            if (recording) return null
            val minBuf = AudioRecord.getMinBufferSize(
                RECORD_SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            if (minBuf <= 0) return "Microphone does not support 16 kHz mono recording."
            val bufSize = maxOf(minBuf * 2, RECORD_SAMPLE_RATE * 2 / 2)
            val rec = try {
                AudioRecord(
                    MediaRecorder.AudioSource.MIC,
                    RECORD_SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufSize,
                )
            } catch (e: Exception) {
                return e.message ?: "Could not open microphone."
            }
            if (rec.state != AudioRecord.STATE_INITIALIZED) {
                try { rec.release() } catch (_: Exception) {}
                return "Could not initialize microphone (may be in use by another app)."
            }
            val out = ByteArrayOutputStream(RECORD_SAMPLE_RATE * 4)
            audioRecord = rec
            recordedStream = out
            recording = true
            try {
                rec.startRecording()
            } catch (e: Exception) {
                recording = false
                audioRecord = null
                recordedStream = null
                try { rec.release() } catch (_: Exception) {}
                return e.message ?: "Could not start microphone recording."
            }
            val maxBytes = RECORD_SAMPLE_RATE * 2 * MAX_RECORD_SECONDS
            micLevelMilli.set(0)
            recordExecutor.execute {
                val chunk = ByteArray(3200)
                while (recording) {
                    val read = try { rec.read(chunk, 0, chunk.size) } catch (_: Exception) { -1 }
                    if (read <= 0) {
                        if (read < 0) break
                        continue
                    }
                    // Compute live RMS amplitude (0..1000) for waveform animation.
                    var sumSq = 0.0
                    val samples = read / 2
                    var i = 0
                    while (i + 1 < read) {
                        val s = ((chunk[i + 1].toInt() shl 8) or (chunk[i].toInt() and 0xFF)).toShort()
                        val norm = s / 32768.0
                        sumSq += norm * norm
                        i += 2
                    }
                    if (samples > 0) {
                        val rms = kotlin.math.sqrt(sumSq / samples)
                        val scaled = (rms * 5.0).coerceIn(0.0, 1.0)
                        micLevelMilli.set((scaled * 1000.0).toInt())
                    }
                    synchronized(recordLock) {
                        val s = recordedStream ?: return@execute
                        if (s.size() < maxBytes) {
                            val keep = minOf(read, maxBytes - s.size())
                            s.write(chunk, 0, keep)
                        } else {
                            recording = false
                        }
                    }
                }
                micLevelMilli.set(0)
            }
            return null
        }
    }

    private fun stopPcmRecording(discard: Boolean): ByteArray? {
        val rec: AudioRecord?
        val out: ByteArrayOutputStream?
        synchronized(recordLock) {
            recording = false
            rec = audioRecord
            out = recordedStream
            audioRecord = null
            recordedStream = null
        }
        if (rec != null) {
            try { rec.stop() } catch (_: Exception) {}
            try { rec.release() } catch (_: Exception) {}
        }
        if (discard || out == null) return null
        val bytes = out.toByteArray()
        return if (bytes.isEmpty()) null else bytes
    }

    private fun stopPcmPlayback() {
        playbackGen.incrementAndGet()
        val track = activeAudioTrack
        activeAudioTrack = null
        if (track != null) {
            try { track.pause() } catch (_: Exception) {}
            try { track.flush() } catch (_: Exception) {}
            try { track.stop() } catch (_: Exception) {}
            try { track.release() } catch (_: Exception) {}
        }
    }

    private fun playPcm16Interruptible(
        pcmBytes: ByteArray,
        sampleRate: Int,
        result: MethodChannel.Result,
    ) {
        stopPcmPlayback()
        val gen = playbackGen.get()
        val replied = AtomicBoolean(false)
        fun reply(ok: Boolean) {
            if (replied.compareAndSet(false, true)) {
                mainHandler.post {
                    try { result.success(ok) } catch (_: Exception) {}
                }
            }
        }
        playbackExecutor.execute {
            if (playbackGen.get() != gen) {
                reply(false)
                return@execute
            }
            val minBuf = AudioTrack.getMinBufferSize(
                sampleRate,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            if (minBuf <= 0) {
                reply(false)
                return@execute
            }
            val track = try {
                AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ASSISTANT)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build()
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(sampleRate)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .build()
                    )
                    .setBufferSizeInBytes(maxOf(minBuf * 2, sampleRate / 2))
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .build()
            } catch (_: Exception) {
                reply(false)
                return@execute
            }
            if (playbackGen.get() != gen) {
                try { track.release() } catch (_: Exception) {}
                reply(false)
                return@execute
            }
            activeAudioTrack = track
            var completed = true
            try {
                track.play()
                val step = maxOf(2048, (sampleRate / 10) * 2) // ~100 ms chunks
                var off = 0
                while (off < pcmBytes.size) {
                    if (playbackGen.get() != gen) {
                        completed = false
                        break
                    }
                    val len = minOf(step, pcmBytes.size - off)
                    val written = track.write(pcmBytes, off, len)
                    if (written < 0) {
                        completed = false
                        break
                    }
                    off += written
                }
                if (completed && playbackGen.get() == gen) {
                    // Brief tail wait so final buffer finishes playing unless interrupted.
                    val tailMs = ((minBuf.toLong() * 1000L) / (sampleRate.toLong() * 2L)).coerceIn(20L, 250L)
                    var waited = 0L
                    while (waited < tailMs && playbackGen.get() == gen) {
                        Thread.sleep(15L)
                        waited += 15L
                    }
                }
            } catch (_: Exception) {
                completed = false
            } finally {
                if (activeAudioTrack === track) activeAudioTrack = null
                try { track.stop() } catch (_: Exception) {}
                try { track.release() } catch (_: Exception) {}
            }
            reply(completed && playbackGen.get() == gen)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_CAMERA) {
            val cb = pendingCameraResult
            pendingCameraResult = null
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            cb?.success(granted)
        } else if (requestCode == REQ_MIC) {
            val cb = pendingMicResult
            pendingMicResult = null
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            cb?.success(granted)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_BIN) {
            val cb = pendingFileResult
            pendingFileResult = null
            if (cb == null) return
            val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
            if (uri == null) {
                cb.success(null)
                return
            }
            resolveExecutor.execute {
                try {
                    var displayName = "firmware.bin"
                    var sizeBytes = 0L
                    contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                        if (cursor.moveToFirst()) {
                            val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                            if (nameIdx >= 0 && !cursor.isNull(nameIdx)) {
                                displayName = cursor.getString(nameIdx)
                            }
                            val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                            if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                                sizeBytes = cursor.getLong(sizeIdx)
                            }
                        }
                    }
                    // Copy into app cache so Dart reads from disk (avoids 1 MB Binder cap).
                    val input = contentResolver.openInputStream(uri)
                    if (input == null) {
                        mainHandler.post { cb.success(null) }
                        return@execute
                    }
                    val dst = File(cacheDir, "ryvo_ota_upload.bin")
                    var copied = 0L
                    input.use { stream ->
                        FileOutputStream(dst).use { output ->
                            val buf = ByteArray(16 * 1024)
                            while (true) {
                                val n = stream.read(buf)
                                if (n <= 0) break
                                output.write(buf, 0, n)
                                copied += n
                            }
                        }
                    }
                    val finalSize = if (sizeBytes > 0) sizeBytes else copied
                    mainHandler.post {
                        cb.success(
                            mapOf(
                                "path" to dst.absolutePath,
                                "name" to displayName,
                                "size" to finalSize,
                            )
                        )
                    }
                } catch (_: Exception) {
                    mainHandler.post { cb.success(null) }
                }
            }
        }
    }

    override fun onStop() {
        // Ensure no audio playback or mic recording continues in the background.
        stopAudio()
        stopPcmPlayback()
        stopPcmRecording(discard = true)
        try {
            tts?.stop()
        } catch (_: Exception) {}
        super.onStop()
    }

    override fun onDestroy() {
        disconnectSoftAp()
        stopDiscovery()
        stopAudio()
        stopPcmPlayback()
        stopPcmRecording(discard = true)
        ttsInitWaiters.clear()
        ttsInitializing = false
        ttsReady = false
        try {
            tts?.stop()
            tts?.shutdown()
        } catch (_: Exception) {}
        tts = null
        pendingFileResult?.success(null)
        pendingFileResult = null
        pendingCameraResult?.success(false)
        pendingCameraResult = null
        pendingMicResult?.success(false)
        pendingMicResult = null
        playbackExecutor.shutdownNow()
        recordExecutor.shutdownNow()
        resolveExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun startDiscovery() {
        stopDiscovery()
        val manager = nsdManager ?: run {
            emitError("Network discovery service unavailable on this device.")
            return
        }

        acquireMulticastLock()
        val gen = discoveryGeneration.incrementAndGet()
        discovering = true

        startBrowse(manager, RYVO_SERVICE_TYPE, gen)
    }

    private fun nsdKey(serviceType: String, serviceName: String): Pair<String, String> =
        serviceType.trim().trimEnd('.').lowercase(Locale.US) to
            serviceName.trim().lowercase(Locale.US)

    private fun startBrowse(manager: NsdManager, serviceType: String, gen: Long) {
        lateinit var listener: NsdManager.DiscoveryListener
        listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {}

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                if (!discovering || discoveryGeneration.get() != gen) return
                resolveService(manager, serviceInfo, gen)
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) {
                if (!discovering || discoveryGeneration.get() != gen) return
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    val key = nsdKey(serviceInfo.serviceType, serviceInfo.serviceName)
                    val removed = activeCallbacks.remove(key)
                    if (removed != null) {
                        try {
                            manager.unregisterServiceInfoCallback(removed)
                        } catch (_: Exception) {}
                    }
                }
                mainHandler.post {
                    if (!discovering || discoveryGeneration.get() != gen) return@post
                    discoveryChannel?.invokeMethod(
                        "onServiceLost",
                        mapOf(
                            "serviceName" to serviceInfo.serviceName,
                            "serviceType" to serviceInfo.serviceType,
                        )
                    )
                }
            }

            override fun onDiscoveryStopped(serviceType: String) {}

            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                discoveryListeners.remove(listener)
                if (discoveryGeneration.get() == gen) {
                    emitError("Discovery failed ($serviceType, error $errorCode).")
                }
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
        }

        discoveryListeners.add(listener)
        try {
            manager.discoverServices(serviceType, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (e: Exception) {
            discoveryListeners.remove(listener)
            emitError("Could not start discovery for $serviceType: ${e.message ?: "unknown error"}")
        }
    }

    private fun resolveService(manager: NsdManager, serviceInfo: NsdServiceInfo, gen: Long) {
        if (!discovering || discoveryGeneration.get() != gen) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val key = nsdKey(serviceInfo.serviceType, serviceInfo.serviceName)
            lateinit var callback: NsdManager.ServiceInfoCallback
            callback = object : NsdManager.ServiceInfoCallback {
                override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {
                    activeCallbacks.remove(key, callback)
                }

                override fun onServiceUpdated(updated: NsdServiceInfo) {
                    if (!discovering || discoveryGeneration.get() != gen) return
                    emitResolved(updated, gen)
                }

                override fun onServiceLost() {
                    activeCallbacks.remove(key, callback)
                    if (!discovering || discoveryGeneration.get() != gen) return
                    mainHandler.post {
                        if (!discovering || discoveryGeneration.get() != gen) return@post
                        discoveryChannel?.invokeMethod(
                            "onServiceLost",
                            mapOf(
                                "serviceName" to serviceInfo.serviceName,
                                "serviceType" to serviceInfo.serviceType,
                            )
                        )
                    }
                }

                override fun onServiceInfoCallbackUnregistered() {
                    activeCallbacks.remove(key, callback)
                }
            }
            if (activeCallbacks.putIfAbsent(key, callback) != null) return
            try {
                manager.registerServiceInfoCallback(serviceInfo, resolveExecutor, callback)
            } catch (_: Exception) {
                activeCallbacks.remove(key, callback)
            }
        } else {
            synchronized(resolveQueue) {
                resolveQueue.addLast(serviceInfo)
                drainLegacyResolveQueue(manager, gen)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun drainLegacyResolveQueue(manager: NsdManager, gen: Long) {
        if (resolvingLegacy || !discovering || discoveryGeneration.get() != gen) return
        val next = resolveQueue.pollFirst() ?: return
        resolvingLegacy = true
        try {
            manager.resolveService(next, object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                    synchronized(resolveQueue) {
                        resolvingLegacy = false
                        drainLegacyResolveQueue(manager, gen)
                    }
                }

                override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
                    if (discovering && discoveryGeneration.get() == gen) emitResolved(serviceInfo, gen)
                    synchronized(resolveQueue) {
                        resolvingLegacy = false
                        drainLegacyResolveQueue(manager, gen)
                    }
                }
            })
        } catch (_: Exception) {
            synchronized(resolveQueue) {
                resolvingLegacy = false
                drainLegacyResolveQueue(manager, gen)
            }
        }
    }

    private fun emitResolved(info: NsdServiceInfo, gen: Long) {
        val ipv4: String? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            info.hostAddresses
                .firstOrNull { it is Inet4Address && !it.isLoopbackAddress }
                ?.hostAddress
                ?: info.hostAddresses.firstOrNull()?.hostAddress
        } else {
            @Suppress("DEPRECATION")
            info.host?.hostAddress
        }

        val txt = mutableMapOf<String, String>()
        info.attributes?.forEach { (key, value) ->
            if (value != null) {
                txt[key] = String(value, Charsets.UTF_8)
            }
        }

        val payload = mapOf<String, Any?>(
            "serviceName" to info.serviceName,
            "serviceType" to info.serviceType,
            "ip" to ipv4,
            "port" to info.port,
            "txt" to txt,
        )

        mainHandler.post {
            if (!discovering || discoveryGeneration.get() != gen) return@post
            discoveryChannel?.invokeMethod("onServiceFound", payload)
        }
    }

    private fun stopDiscovery() {
        discoveryGeneration.incrementAndGet()
        discovering = false
        val manager = nsdManager
        if (manager != null) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val callbacks = activeCallbacks.values.toList()
                activeCallbacks.clear()
                callbacks.forEach { cb ->
                    try {
                        manager.unregisterServiceInfoCallback(cb)
                    } catch (_: Exception) {}
                }
            } else {
                activeCallbacks.clear()
            }

            discoveryListeners.forEach { listener ->
                try {
                    manager.stopServiceDiscovery(listener)
                } catch (_: Exception) {}
            }
        } else {
            activeCallbacks.clear()
        }
        discoveryListeners.clear()
        synchronized(resolveQueue) {
            resolveQueue.clear()
            resolvingLegacy = false
        }
        releaseMulticastLock()
    }

    private fun acquireMulticastLock() {
        try {
            if (multicastLock == null) {
                val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                multicastLock = wifi?.createMulticastLock("ryvo_mdns_lock")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (multicastLock?.isHeld == false) {
                multicastLock?.acquire()
            }
        } catch (_: Exception) {
            // Non-fatal: manual IP and .local hostname still work.
        }
    }

    private fun releaseMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        } catch (_: Exception) {}
    }

    private fun emitError(message: String) {
        mainHandler.post {
            discoveryChannel?.invokeMethod("onDiscoveryError", message)
        }
    }

    private fun connectSoftAp(ssid: String, password: String, result: MethodChannel.Result) {
        if (ssid.isEmpty()) {
            result.success(mapOf("ok" to false, "reason" to "invalid_ssid", "message" to "Missing setup hotspot name."))
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.success(
                mapOf(
                    "ok" to false,
                    "reason" to "unsupported",
                    "message" to "Join \"$ssid\" manually in Android Wi-Fi settings, then return to Ryvo.",
                )
            )
            return
        }
        disconnectSoftAp()
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: run {
            result.success(mapOf("ok" to false, "reason" to "error", "message" to "Connectivity service unavailable."))
            return
        }

        val specBuilder = WifiNetworkSpecifier.Builder().setSsid(ssid)
        if (password.isNotEmpty()) {
            specBuilder.setWpa2Passphrase(password)
        }
        val req = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(specBuilder.build())
            .build()

        val answered = AtomicBoolean(false)
        lateinit var softApReq: SoftApRequest
        val replyOnce: (Map<String, Any>) -> Unit = { payload ->
            if (answered.compareAndSet(false, true)) {
                softApReq.timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
                softApReq.timeoutRunnable = null
                mainHandler.post {
                    try {
                        result.success(payload)
                    } catch (_: Exception) {}
                }
            }
        }

        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (activeSoftApRequest !== softApReq) return
                try {
                    cm.bindProcessToNetwork(network)
                    replyOnce(mapOf("ok" to true))
                } catch (e: Exception) {
                    clearSoftApRequest(softApReq)
                    replyOnce(
                        mapOf(
                            "ok" to false,
                            "reason" to "error",
                            "message" to (e.message ?: "Could not bind to board hotspot."),
                        )
                    )
                }
            }

            override fun onUnavailable() {
                if (activeSoftApRequest !== softApReq) return
                clearSoftApRequest(softApReq)
                replyOnce(
                    mapOf(
                        "ok" to false,
                        "reason" to "denied",
                        "message" to "Hotspot connection was declined or \"$ssid\" was not found nearby.",
                    )
                )
            }

            override fun onLost(network: Network) {
                if (activeSoftApRequest !== softApReq) return
                try {
                    cm.bindProcessToNetwork(null)
                } catch (_: Exception) {}
            }
        }

        softApReq = SoftApRequest(callback = cb, replyOnce = replyOnce, answered = answered)
        activeSoftApRequest = softApReq
        val timeout = Runnable {
            if (activeSoftApRequest === softApReq && !answered.get()) {
                clearSoftApRequest(softApReq)
                replyOnce(
                    mapOf(
                        "ok" to false,
                        "reason" to "timeout",
                        "message" to "Timed out joining \"$ssid\". You can join it manually in Wi-Fi settings.",
                    )
                )
            }
        }
        softApReq.timeoutRunnable = timeout
        mainHandler.postDelayed(timeout, 20000L)
        try {
            cm.requestNetwork(req, cb)
        } catch (e: Exception) {
            clearSoftApRequest(softApReq)
            replyOnce(
                mapOf(
                    "ok" to false,
                    "reason" to "error",
                    "message" to (e.message ?: "Could not request hotspot connection."),
                )
            )
        }
    }

    private fun clearSoftApRequest(target: SoftApRequest) {
        if (activeSoftApRequest !== target) return
        activeSoftApRequest = null
        target.timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        target.timeoutRunnable = null
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        try {
            cm?.bindProcessToNetwork(null)
        } catch (_: Exception) {}
        try {
            cm?.unregisterNetworkCallback(target.callback)
        } catch (_: Exception) {}
    }

    private fun disconnectSoftAp() {
        val current = activeSoftApRequest
        if (current != null) {
            clearSoftApRequest(current)
            if (!current.answered.get()) {
                current.replyOnce(
                    mapOf(
                        "ok" to false,
                        "reason" to "cancelled",
                        "message" to "Hotspot join was cancelled.",
                    )
                )
            }
            return
        }
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        try {
            cm?.bindProcessToNetwork(null)
        } catch (_: Exception) {}
    }
}
