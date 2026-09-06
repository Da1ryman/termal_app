package com.example.thermal_app

import android.os.Bundle
import com.flir.thermalsdk.androidsdk.ThermalSdkAndroid
import com.flir.thermalsdk.live.Camera
import com.flir.thermalsdk.live.CommunicationInterface
import com.flir.thermalsdk.live.discovery.DiscoveryEventListener
import com.flir.thermalsdk.live.discovery.DiscoveryFactory
import com.flir.thermalsdk.live.remote.Battery
import com.flir.thermalsdk.image.ThermalImage
import com.flir.thermalsdk.image.ThermalValue
import com.flir.thermalsdk.live.streaming.ThermalImageStreamListener
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.example.thermal/channel"
    private var camera: Camera? = null

    override fun getRenderMode(): RenderMode {
        return RenderMode.texture
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Содержимое хранилища не должно попадать в скриншоты и в превью
        // списка недавних приложений.
        window.setFlags(
            android.view.WindowManager.LayoutParams.FLAG_SECURE,
            android.view.WindowManager.LayoutParams.FLAG_SECURE
        )
        // Инициализация FLIR SDK в контексте приложения
        ThermalSdkAndroid.init(applicationContext)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getThermalSnapshot" -> {
                    captureThermalData(result)
                }
                "keystoreInfo" -> result.success(keystoreInfo())
                "secureWrap" -> secureTransform(call, result, encrypt = true)
                "secureUnwrap" -> secureTransform(call, result, encrypt = false)
                else -> result.notImplemented()
            }
        }
    }

    // --- Аппаратная защита ключа хранилища ---
    //
    // Ключ шифрования данных заворачивается в ключ AndroidKeyStore: сам он
    // из хранилища не извлекается, а с setUnlockedDeviceRequired(true) не
    // работает, пока экран устройства заблокирован. Копия файлов приложения
    // на другом устройстве бесполезна.

    private val KEY_ALIAS = "thermal_vault_dek_wrapper"
    private val GCM_IV_LENGTH = 12
    private val GCM_TAG_BITS = 128

    private fun getOrCreateKey(): javax.crypto.SecretKey {
        val keyStore = java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getKey(KEY_ALIAS, null) as? javax.crypto.SecretKey)?.let { return it }

        val generator = javax.crypto.KeyGenerator.getInstance(
            android.security.keystore.KeyProperties.KEY_ALGORITHM_AES,
            "AndroidKeyStore"
        )
        val spec = android.security.keystore.KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            android.security.keystore.KeyProperties.PURPOSE_ENCRYPT or
                android.security.keystore.KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(android.security.keystore.KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(android.security.keystore.KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUnlockedDeviceRequired(true)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    /// Сообщает Flutter-слою, доступен ли KeyStore и лежит ли ключ в железе.
    private fun keystoreInfo(): Map<String, Any> {
        return try {
            val key = getOrCreateKey()
            val factory = javax.crypto.SecretKeyFactory.getInstance(
                key.algorithm, "AndroidKeyStore"
            )
            val info = factory.getKeySpec(
                key, android.security.keystore.KeyInfo::class.java
            ) as android.security.keystore.KeyInfo
            val level = info.securityLevel
            mapOf(
                "available" to true,
                "hardwareBacked" to (level != android.security.keystore.KeyProperties.SECURITY_LEVEL_SOFTWARE),
                "securityLevel" to level
            )
        } catch (e: Exception) {
            android.util.Log.e("ThermalDebug", "KeyStore недоступен", e)
            mapOf("available" to false, "hardwareBacked" to false, "securityLevel" to -1)
        }
    }

    private fun secureTransform(
        call: io.flutter.plugin.common.MethodCall,
        result: MethodChannel.Result,
        encrypt: Boolean
    ) {
        val input = call.arguments as? ByteArray
        if (input == null) {
            result.error("BAD_ARGUMENT", "Ожидался массив байт", null)
            return
        }
        try {
            val key = getOrCreateKey()
            val cipher = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
            if (encrypt) {
                cipher.init(javax.crypto.Cipher.ENCRYPT_MODE, key)
                val body = cipher.doFinal(input)
                result.success(cipher.iv + body)
            } else {
                if (input.size <= GCM_IV_LENGTH) {
                    result.error("BAD_ARGUMENT", "Контейнер короче IV", null)
                    return
                }
                val iv = input.copyOfRange(0, GCM_IV_LENGTH)
                val body = input.copyOfRange(GCM_IV_LENGTH, input.size)
                cipher.init(
                    javax.crypto.Cipher.DECRYPT_MODE,
                    key,
                    javax.crypto.spec.GCMParameterSpec(GCM_TAG_BITS, iv)
                )
                result.success(cipher.doFinal(body))
            }
        } catch (e: Exception) {
            android.util.Log.e("ThermalDebug", "Ошибка KeyStore", e)
            result.error("KEYSTORE_ERROR", e.localizedMessage, null)
        }
    }

    private fun captureThermalData(result: MethodChannel.Result) {
        if (androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.CAMERA) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            androidx.core.app.ActivityCompat.requestPermissions(activity, arrayOf(android.Manifest.permission.CAMERA), 100)
            result.error("PERMISSION_DENIED", "Запрошено разрешение на камеру. Разрешите и нажмите еще раз.", null)
            return
        }

        val discovery = DiscoveryFactory.getInstance()
        var isCameraFound = false
        var isResultSent = false

        android.util.Log.d("ThermalDebug", "Начало сканирования")

        // Остановка предыдущего сканирования
        for (iface in CommunicationInterface.values()) {
            if (iface.name == "EMULATOR") continue
            try {
                if (discovery.isDiscovering(iface)) {
                    android.util.Log.d("ThermalDebug", "Остановка предыдущего сканирования: ${iface.name}")
                    discovery.stop(iface)
                }
            } catch (e: Exception) {
                android.util.Log.e("ThermalDebug", "Ошибка при остановке сканирования ${iface.name}", e)
            }
        }

        val handler = android.os.Handler(android.os.Looper.getMainLooper())
        val timeoutRunnable = Runnable {
            if (!isResultSent) {
                isResultSent = true
                android.util.Log.w("ThermalDebug", "Таймаут сканирования 8 секунд, камера не найдена")
                for (iface in CommunicationInterface.values()) {
                    if (iface.name == "EMULATOR") continue
                    discovery.stop(iface)
                }
                result.error("TIMEOUT", "Камера не обнаружена за 8 секунд", null)
            }
        }
        
        handler.postDelayed(timeoutRunnable, 8000)

        val listener = object : DiscoveryEventListener {
            override fun onCameraFound(discoveredCamera: com.flir.thermalsdk.live.discovery.DiscoveredCamera) {
                if (isCameraFound) return
                isCameraFound = true
                handler.removeCallbacks(timeoutRunnable)

                android.util.Log.d("ThermalDebug", "Камера найдена. Identity: ${discoveredCamera.identity}")
                for (iface in CommunicationInterface.values()) {
                    if (iface.name == "EMULATOR") continue
                    discovery.stop(iface)
                }
                val identity = discoveredCamera.identity
                
                try {
                    camera = Camera()
                    val connectionListener = com.flir.thermalsdk.live.connectivity.ConnectionStatusListener { errorCode ->
                        android.util.Log.d("ThermalDebug", "Статус соединения: $errorCode")
                        if (errorCode != null && errorCode.code != 0) {
                            activity.runOnUiThread {
                                if (!isResultSent) {
                                    isResultSent = true
                                    try { result.error("DISCONNECT_ERROR", "Disconnected: $errorCode", null) } catch (e: Exception) {}
                                }
                            }
                        }
                    }
                    camera?.connect(identity, connectionListener, com.flir.thermalsdk.live.ConnectParameters())

                    val streamListener = object : ThermalImageStreamListener {
                        var isImageProcessed = false
                        override fun onImageReceived() {
                            if (isImageProcessed) return
                            isImageProcessed = true
                            android.util.Log.d("ThermalDebug", "Кадр получен")
                            
                            var successTemperatures: ArrayList<Double>? = null
                            var errorOccurred: Exception? = null

                            camera?.withImage { thermalImage ->
                                try {
                                    val width = thermalImage.width
                                    val height = thermalImage.height
                                    
                                    thermalImage.temperatureUnit = com.flir.thermalsdk.image.TemperatureUnit.CELSIUS
                                    val rect = com.flir.thermalsdk.image.Rectangle(0, 0, width, height)
                                    val rawValues = thermalImage.getValues(rect)
    
                                    val temperatures = ArrayList<Double>(width * height)
                                    for (v in rawValues) {
                                        temperatures.add(v)
                                    }
                                    
                                    android.util.Log.d("ThermalDebug", "Размер массива температур: ${temperatures.size}")
                                    successTemperatures = temperatures
                                } catch (e: Exception) {
                                    android.util.Log.e("ThermalDebug", "Ошибка обработки кадра", e)
                                    errorOccurred = e
                                }
                            }
                            
                            // Асинхронное отключение камеры на Main Thread, чтобы избежать Deadlock C++ рантайма
                            android.os.Handler(android.os.Looper.getMainLooper()).post {
                                try {
                                    camera?.unsubscribeAllStreams()
                                    camera?.disconnect()
                                } catch (e: Exception) {
                                    android.util.Log.e("ThermalDebug", "Ошибка при отключении камеры", e)
                                }
                                
                                if (!isResultSent) {
                                    isResultSent = true
                                    if (successTemperatures != null) {
                                        result.success(successTemperatures)
                                    } else if (errorOccurred != null) {
                                        try { result.error("PROCESS_ERROR", errorOccurred!!.localizedMessage, errorOccurred!!.stackTraceToString()) } catch (err: Exception) {}
                                    }
                                }
                            }
                        }
                    }
                    
                    camera?.subscribeStream(streamListener)
                } catch (e: Exception) {
                    android.util.Log.e("ThermalDebug", "Ошибка подключения", e)
                    activity.runOnUiThread {
                        if (!isResultSent) {
                            isResultSent = true
                            result.error("CONNECT_ERROR", e.localizedMessage, e.stackTraceToString())
                        }
                    }
                }
            }

            override fun onCameraFound(identity: com.flir.thermalsdk.live.Identity) {
                // Not used
            }

            override fun onDiscoveryError(communicationInterface: CommunicationInterface, errorCode: com.flir.thermalsdk.ErrorCode) {
                android.util.Log.e("ThermalDebug", "Ошибка поиска на ${communicationInterface.name}: $errorCode")
                // Не прерываем процесс поиска, ждем успешного нахождения на другом интерфейсе или таймаута
            }
        }

        android.util.Log.d("ThermalDebug", "Запуск сканирования (исключая EMULATOR)")
        for (iface in CommunicationInterface.values()) {
            if (iface.name == "EMULATOR") continue
            android.util.Log.d("ThermalDebug", "Сканирование интерфейса: ${iface.name}")
            try {
                discovery.scan(listener, iface)
            } catch (e: Exception) {
                android.util.Log.e("ThermalDebug", "Ошибка запуска сканирования на ${iface.name}", e)
            }
        }
    }
}