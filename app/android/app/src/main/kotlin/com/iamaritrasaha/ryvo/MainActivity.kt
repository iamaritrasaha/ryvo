package com.iamaritrasaha.ryvo

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.speech.RecognizerIntent
import android.speech.tts.TextToSpeech
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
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
import java.util.concurrent.atomic.AtomicLong
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Hosts the native Android NSD (mDNS) discovery channel for finding Ryvo boards.
 * Browses `_esphomelib._tcp.` (for TXT metadata: friendly_name, project_name,
 * project_version, mac, board) and `_http._tcp.` (for the web server port).
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val DISCOVERY_CHANNEL = "com.iamaritrasaha.ryvo/discovery"
        private const val TTS_CHANNEL = "com.iamaritrasaha.ryvo/tts"
        private const val STT_CHANNEL = "com.iamaritrasaha.ryvo/stt"
        private const val FILE_PICKER_CHANNEL = "com.iamaritrasaha.ryvo/file_picker"
        private const val CRYPTO_CHANNEL = "com.iamaritrasaha.ryvo/crypto"
        private const val AUDIO_CHANNEL = "com.iamaritrasaha.ryvo/audio"
        private const val WIFI_AP_CHANNEL = "com.iamaritrasaha.ryvo/wifi_ap"
        private const val REQ_STT = 9012
        private const val REQ_PICK_BIN = 9013
        private const val REQ_CAMERA = 9014
        private const val RYVO_SERVICE_TYPE = "_ryvo._tcp."
        private const val ESPHOME_SERVICE_TYPE = "_esphomelib._tcp."
        private const val HTTP_SERVICE_TYPE = "_http._tcp."
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val resolveExecutor = Executors.newSingleThreadExecutor()
    private var discoveryChannel: MethodChannel? = null
    private var nsdManager: NsdManager? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var tts: TextToSpeech? = null
    @Volatile
    private var ttsReady = false
    private var mediaPlayer: MediaPlayer? = null
    private var pendingSttResult: MethodChannel.Result? = null
    private var pendingFileResult: MethodChannel.Result? = null
    private var pendingCameraResult: MethodChannel.Result? = null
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

        tts = TextToSpeech(applicationContext) { status ->
            ttsReady = status == TextToSpeech.SUCCESS
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, TTS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getVoices" -> {
                        val engine = tts
                        if (!ttsReady || engine == null) {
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
                    "speak" -> {
                        val engine = tts
                        val text = call.argument<String>("text") ?: ""
                        if (!ttsReady || engine == null || text.isBlank()) {
                            result.success(false)
                        } else {
                            val localeTag = call.argument<String>("locale") ?: "en-IN"
                            val voiceId = call.argument<String>("voiceId") ?: ""
                            val rate = (call.argument<Double>("rate") ?: 0.98).toFloat().coerceIn(0.6f, 1.6f)
                            val pitch = (call.argument<Double>("pitch") ?: 1.02).toFloat().coerceIn(0.7f, 1.4f)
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
                    "stop" -> {
                        try {
                            tts?.stop()
                        } catch (_: Exception) {}
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STT_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> {
                        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                        result.success(intent.resolveActivity(packageManager) != null)
                    }
                    "listen" -> {
                        if (pendingSttResult != null) {
                            result.error("busy", "Speech recognition is already active.", null)
                            return@setMethodCallHandler
                        }
                        val locale = call.argument<String>("locale") ?: "en-IN"
                        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                            putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                            putExtra(RecognizerIntent.EXTRA_PROMPT, "Talk to June")
                        }
                        if (intent.resolveActivity(packageManager) == null) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        pendingSttResult = result
                        try {
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, REQ_STT)
                        } catch (_: Exception) {
                            pendingSttResult = null
                            result.success(null)
                        }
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
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_STT) {
            val cb = pendingSttResult
            pendingSttResult = null
            if (cb != null) {
                val spoken = if (resultCode == Activity.RESULT_OK) {
                    data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
                } else {
                    null
                }
                cb.success(spoken)
            }
            return
        }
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

    override fun onDestroy() {
        disconnectSoftAp()
        stopDiscovery()
        stopAudio()
        try {
            tts?.stop()
            tts?.shutdown()
        } catch (_: Exception) {}
        tts = null
        pendingSttResult?.success(null)
        pendingSttResult = null
        pendingFileResult?.success(null)
        pendingFileResult = null
        pendingCameraResult?.success(false)
        pendingCameraResult = null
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
        startBrowse(manager, ESPHOME_SERVICE_TYPE, gen)
        startBrowse(manager, HTTP_SERVICE_TYPE, gen)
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
            val typeLower = serviceInfo.serviceType.lowercase(Locale.US)
            if (typeLower.contains("_http._tcp") &&
                !serviceInfo.serviceName.contains("ryvo", ignoreCase = true)
            ) {
                return
            }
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
