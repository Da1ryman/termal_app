package com.example.thermal_app

import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Log
import com.flir.thermalsdk.androidsdk.ThermalSdkAndroid
import com.flir.thermalsdk.image.Rectangle
import com.flir.thermalsdk.image.TemperatureUnit
import com.flir.thermalsdk.live.Camera
import com.flir.thermalsdk.live.CommunicationInterface
import com.flir.thermalsdk.live.ConnectParameters
import com.flir.thermalsdk.live.Identity
import com.flir.thermalsdk.live.connectivity.ConnectionStatusListener
import com.flir.thermalsdk.live.discovery.DiscoveredCamera
import com.flir.thermalsdk.live.discovery.DiscoveryEventListener
import com.flir.thermalsdk.live.discovery.DiscoveryFactory
import com.flir.thermalsdk.live.streaming.ThermalImageStreamListener
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/// Мост к тепловизору FLIR Lepton.
///
/// Соединение с сенсором держится живым, пока кто-то смотрит поток: кадры
/// уходят в Dart через EventChannel (уменьшенные — для видоискателя), а
/// `getThermalSnapshot` отдаёт ближайший кадр в полном разрешении.
///
/// Вся работа с FLIR SDK вынесена на отдельный поток `flir-worker`.
/// Это принципиально: `DiscoveryFactory.stop()` и `Camera.connect()`,
/// вызванные прямо из колбэка `onCameraFound`, вешают SDK намертво —
/// поток поиска ждёт сам себя, и результат не приходит никогда.
class MainActivity : FlutterActivity() {

    private companion object {
        const val TAG = "ThermalDebug"
        const val CHANNEL = "com.example.thermal/channel"
        const val FRAME_CHANNEL = "com.example.thermal/frames"

        /// Сколько ждём одну попытку «поиск -> подключение -> первый кадр».
        /// Модуль поднимается медленно (штатное приложение тоже стартует
        /// долго), но зависшее подключение ждать бесконечно смысла нет.
        const val ATTEMPT_TIMEOUT_MS = 90_000L

        /// Системная служба Lepton иногда остаётся занятой от прошлой сессии
        /// и первое подключение виснет. Новый объект Camera обычно проходит,
        /// поэтому пробуем несколько раз, прежде чем сдаться.
        const val MAX_ATTEMPTS = 3
        const val RETRY_DELAY_MS = 3_000L

        /// Видоискателю хватает узкого кадра; так канал не захлёбывается.
        const val PREVIEW_MAX_WIDTH = 360
        const val PREVIEW_MIN_INTERVAL_MS = 90L

        /// Радиометрия полного кадра — сотни тысяч значений. Без запроса
        /// снимка её читаем лишь изредка, чтобы знать, жива ли она.
        const val RADIOMETRY_RECHECK_MS = 1_000L

        /// Интерфейсы, на которых реально бывает Lepton. Остальные на
        /// телефоне отвечают «not supported» и только шумят в логе.
        val INTERFACES = arrayOf(
            CommunicationInterface.INTEGRATED,
            CommunicationInterface.USB,
        )
    }

    private enum class SessionState { IDLE, STARTING, LIVE }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var workerThread: HandlerThread? = null
    private var worker: Handler? = null

    /// Всё ниже трогаем только с главного потока.
    private var sessionState = SessionState.IDLE
    private var frameSink: EventChannel.EventSink? = null
    private val pendingSnapshots = ArrayList<MethodChannel.Result>()

    /// Копия `pendingSnapshots.isNotEmpty()` для потока SDK: сам список
    /// трогаем только с главного потока.
    @Volatile private var snapshotWanted = false

    private fun updateSnapshotWanted() {
        snapshotWanted = pendingSnapshots.isNotEmpty()
    }
    private val pendingStarts = ArrayList<MethodChannel.Result>()
    private var lastPreviewAt = 0L

    /// Камерой владеет worker-поток.
    private var camera: Camera? = null
    @Volatile private var connecting = false

    /// Номер текущей попытки. Подключение, которое зависло и было брошено
    /// по таймауту, увидит чужой номер и тихо отключится, не трогая UI.
    @Volatile private var sessionId = 0

    /// Что показывать пользователю в индикаторе подключения.
    private var linkStage = "idle"
    private var linkDevice: String? = null

    /// Событие статуса уходит тем же каналом, что и кадры.
    private fun emitStatus(stage: String, message: String? = null, device: String? = null) {
        val post = Runnable {
            linkStage = stage
            if (device != null) linkDevice = device
            if (stage == "idle" || stage == "error") linkDevice = null
            Log.d(TAG, "Статус связи: $stage${if (message != null) " ($message)" else ""}")
            runCatching {
                frameSink?.success(
                    mapOf(
                        "event" to "status",
                        "stage" to stage,
                        "message" to message,
                        "device" to linkDevice,
                    )
                )
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) post.run() else mainHandler.post(post)
    }

    override fun getRenderMode(): RenderMode = RenderMode.texture

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Содержимое хранилища не должно попадать в скриншоты и в превью
        // списка недавних приложений.
        window.setFlags(
            android.view.WindowManager.LayoutParams.FLAG_SECURE,
            android.view.WindowManager.LayoutParams.FLAG_SECURE
        )
        ThermalSdkAndroid.init(applicationContext)
        workerThread = HandlerThread("flir-worker").also {
            it.start()
            worker = Handler(it.looper)
        }
    }

    /// Сенсор отпускаем на каждом уходе с экрана. Системный сервис
    /// `flir.lepton_camera_service` держит модуль монопольно: если процесс
    /// умрёт с открытой сессией, служба остаётся в состоянии «already open»
    /// и следующее подключение — хоть наше, хоть MyFLIR Pro — виснет
    /// до перезагрузки телефона.
    override fun onStop() {
        closeSession()
        super.onStop()
    }

    override fun onDestroy() {
        closeSession()
        worker?.post { workerThread?.quitSafely() }
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getThermalSnapshot" -> requestSnapshot(result)
                    "startThermalStream" -> requestStream(result)
                    "stopThermalStream" -> {
                        closeSession()
                        result.success(null)
                    }
                    "keystoreInfo" -> result.success(keystoreInfo())
                    "secureWrap" -> secureTransform(call, result, encrypt = true)
                    "secureUnwrap" -> secureTransform(call, result, encrypt = false)
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, FRAME_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    frameSink = events
                    emitStatus(linkStage)
                    if (!ensureCameraPermission(null)) {
                        events?.error(
                            "PERMISSION_DENIED",
                            "Запрошено разрешение на камеру. Разрешите и повторите.",
                            null
                        )
                        return
                    }
                    openSession()
                }

                override fun onCancel(arguments: Any?) {
                    frameSink = null
                    // Снимок ещё могут ждать — тогда соединение нужно держать.
                    if (pendingSnapshots.isEmpty() && pendingStarts.isEmpty()) closeSession()
                }
            })
    }

    // --- Публичные операции ---

    private fun requestSnapshot(result: MethodChannel.Result) {
        if (!ensureCameraPermission(result)) return
        pendingSnapshots.add(result)
        updateSnapshotWanted()
        // Сторож на каждый запрос: даже при живом соединении сенсор может
        // замолчать, и Dart не должен висеть на этом вечно.
        mainHandler.postDelayed({
            if (pendingSnapshots.remove(result)) {
                updateSnapshotWanted()
                Log.w(TAG, "Снимок не дождался кадра")
                runCatching {
                    result.error("TIMEOUT", "Сенсор не отдал кадр вовремя", null)
                }
                if (sessionState != SessionState.LIVE) closeSession()
            }
        }, ATTEMPT_TIMEOUT_MS * MAX_ATTEMPTS)
        openSession()
    }

    private fun requestStream(result: MethodChannel.Result) {
        if (!ensureCameraPermission(result)) return
        if (sessionState == SessionState.LIVE) {
            result.success(true)
            return
        }
        pendingStarts.add(result)
        openSession()
    }

    private fun ensureCameraPermission(result: MethodChannel.Result?): Boolean {
        val granted = androidx.core.content.ContextCompat.checkSelfPermission(
            context, android.Manifest.permission.CAMERA
        ) == android.content.pm.PackageManager.PERMISSION_GRANTED
        if (granted) return true
        androidx.core.app.ActivityCompat.requestPermissions(
            activity, arrayOf(android.Manifest.permission.CAMERA), 100
        )
        result?.error(
            "PERMISSION_DENIED",
            "Запрошено разрешение на камеру. Разрешите и нажмите ещё раз.",
            null
        )
        return false
    }

    // --- Жизненный цикл сессии ---

    private var attempt = 0

    private val watchdog = Runnable {
        if (sessionState == SessionState.LIVE) return@Runnable
        if (attempt < MAX_ATTEMPTS) {
            Log.w(TAG, "Попытка $attempt не дала кадра, пробуем заново")
            emitStatus("retrying", "Модуль не ответил, попытка ${attempt + 1} из $MAX_ATTEMPTS")
            // Бросаем зависшую попытку: у неё свой номер сессии, её поздние
            // колбэки будут проигнорированы.
            sessionId++
            worker?.post { tearDownCamera() }
            mainHandler.postDelayed({
                if (sessionState == SessionState.STARTING) beginAttempt()
            }, RETRY_DELAY_MS)
            return@Runnable
        }
        failSession(
            "TIMEOUT",
            "Тепловизор не ответил за $MAX_ATTEMPTS попытки. Обычно модуль держит " +
                "незакрытая сессия: закройте MyFLIR Pro и откройте приложение заново, " +
                "иначе поможет перезагрузка телефона.",
            null
        )
    }

    /// Поднимает соединение, если оно ещё не поднято. Идемпотентна.
    private fun openSession() {
        if (sessionState != SessionState.IDLE) return
        sessionState = SessionState.STARTING
        attempt = 0
        emitStatus("searching")
        beginAttempt()
    }

    private fun beginAttempt() {
        attempt++
        sessionId++
        connecting = false
        mainHandler.removeCallbacks(watchdog)
        mainHandler.postDelayed(watchdog, ATTEMPT_TIMEOUT_MS)
        val id = sessionId
        worker?.post { startDiscovery(id) }
    }

    private fun closeSession() {
        mainHandler.removeCallbacks(watchdog)
        sessionState = SessionState.IDLE
        attempt = 0
        sessionId++
        emitStatus("idle")
        worker?.post { tearDownCamera() }
    }

    private fun failSession(code: String, message: String, details: Any?) {
        Log.w(TAG, "Сессия прервана [$code]: $message")
        mainHandler.removeCallbacks(watchdog)
        sessionState = SessionState.IDLE
        attempt = 0
        sessionId++
        val snapshots = ArrayList(pendingSnapshots).also { pendingSnapshots.clear() }
        updateSnapshotWanted()
        val starts = ArrayList(pendingStarts).also { pendingStarts.clear() }
        emitStatus("error", message)
        worker?.post { tearDownCamera() }
        for (r in snapshots) runCatching { r.error(code, message, details) }
        for (r in starts) runCatching { r.error(code, message, details) }
        frameSink?.let { runCatching { it.error(code, message, details) } }
    }

    // --- Работа с SDK (только worker-поток) ---

    private fun startDiscovery(id: Int) {
        framesSeen = 0
        reportedRadiometry = false
        valuesLogged = 0
        radiometryValid = false
        lastRadiometryCheckAt = 0L
        pendingIdentityFor = id
        val discovery = DiscoveryFactory.getInstance()
        Log.d(TAG, "Поиск камеры на ${INTERFACES.joinToString { it.name }}")
        for (iface in INTERFACES) {
            runCatching { if (discovery.isDiscovering(iface)) discovery.stop(iface) }
        }
        try {
            discovery.scan(discoveryListener, *INTERFACES)
        } catch (e: Exception) {
            Log.e(TAG, "Не удалось запустить поиск", e)
            mainHandler.post { failSession("SCAN_ERROR", e.localizedMessage ?: "$e", null) }
        }
    }

    private val discoveryListener = object : DiscoveryEventListener {
        override fun onCameraFound(discoveredCamera: DiscoveredCamera) {
            handleFound(discoveredCamera.identity)
        }

        override fun onCameraFound(identity: Identity) {
            handleFound(identity)
        }

        override fun onDiscoveryError(
            communicationInterface: CommunicationInterface,
            errorCode: com.flir.thermalsdk.ErrorCode
        ) {
            // Не фатально: камера может найтись на другом интерфейсе.
            Log.d(TAG, "Поиск на ${communicationInterface.name}: $errorCode")
        }

        /// Колбэк приходит с потока поиска. Останавливать поиск и подключаться
        /// прямо здесь нельзя — SDK уходит в дедлок. Уводим на worker.
        private fun handleFound(identity: Identity) {
            if (connecting) return
            connecting = true
            Log.d(TAG, "Камера найдена: $identity")
            emitStatus("found", device = identity.deviceId)
            connectTo(identity, pendingIdentityFor)
        }
    }

    /// Подключение живёт на собственном потоке: `Camera.connect()` умеет
    /// зависнуть намертво (системная служба Lepton не отпустила прошлую
    /// сессию), и такой поток нельзя ни разблокировать, ни переиспользовать.
    /// Отдельный поток даёт бросить зависшую попытку и начать новую.
    private fun connectTo(identity: Identity, id: Int) {
        Thread({
            Log.d(TAG, "Останавливаю поиск перед подключением")
            runCatching { DiscoveryFactory.getInstance().stop(*INTERFACES) }
                .onFailure { Log.e(TAG, "Ошибка остановки поиска", it) }
            Log.d(TAG, "Поиск остановлен")
            var cam: Camera? = null
            try {
                emitStatus("connecting", device = identity.deviceId)
                cam = Camera()
                Log.d(TAG, "Camera.connect...")
                cam.connect(identity, connectionListener, ConnectParameters())
                if (id != sessionId) {
                    Log.w(TAG, "Подключение опоздало (сессия $id, текущая $sessionId)")
                    runCatching { cam.disconnect() }
                    runCatching { cam.close() }
                    return@Thread
                }
                camera = cam
                Log.d(TAG, "Подключено, подписываемся на поток")
                emitStatus("subscribing", device = identity.deviceId)
                cam.subscribeStream(streamListener)
                Log.d(TAG, "Подписка оформлена, ждём кадры")
                describeStreams(cam)
                runShutterCalibration(cam)
            } catch (e: Exception) {
                Log.e(TAG, "Ошибка подключения", e)
                runCatching { cam?.close() }
                if (id != sessionId) return@Thread
                mainHandler.post {
                    failSession("CONNECT_ERROR", e.localizedMessage ?: "$e", e.stackTraceToString())
                }
            }
        }, "flir-connect-$id").apply { isDaemon = true }.start()
    }

    private val connectionListener = ConnectionStatusListener { errorCode ->
        Log.d(TAG, "Статус соединения: $errorCode")
        if (errorCode != null && errorCode.code != 0) {
            mainHandler.post { failSession("DISCONNECT_ERROR", "Соединение потеряно: $errorCode", null) }
        }
    }

    private var framesSeen = 0
    private var reportedRadiometry = false

    private var lastValuesLogAt = 0L
    private var valuesLogged = 0

    /// Итог последней проверки радиометрии (поток SDK).
    @Volatile private var radiometryValid = false
    private var lastRadiometryCheckAt = 0L

    /// Буферы видоискателя переиспользуются от кадра к кадру: при ~10 к/с
    /// новые Bitmap на каждый кадр заметно нагружают сборщик мусора.
    private class PreviewEncoder {
        private var previewFull: android.graphics.Bitmap? = null
        private var previewSmall: android.graphics.Bitmap? = null
        private var previewCanvas: android.graphics.Canvas? = null
        private val previewPaint = android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG)
        private val previewRect = android.graphics.Rect()
        private val previewJpeg = java.io.ByteArrayOutputStream(32 * 1024)
        private var colors = IntArray(0)

        private fun copyPixels(buf: com.flir.thermalsdk.image.JavaImageBuffer, target: android.graphics.Bitmap) {
            val rgba = buf.format == com.flir.thermalsdk.image.ImageBuffer.Format.RGBA_8888
            val channels = if (rgba) 4 else 3
            val stride = maxOf(buf.stride, buf.width * channels)
            val bytes = buf.pixelBuffer
            if (rgba && stride == target.rowBytes) {
                target.copyPixelsFromBuffer(java.nio.ByteBuffer.wrap(bytes))
                return
            }
            // Оптический модуль также может вернуть BGR с выравниванием строк.
            val size = buf.width * buf.height
            if (colors.size != size) colors = IntArray(size)
            var dst = 0
            for (y in 0 until buf.height) {
                var src = y * stride
                repeat(buf.width) {
                    val first = bytes[src].toInt() and 255
                    val green = bytes[src + 1].toInt() and 255
                    val third = bytes[src + 2].toInt() and 255
                    colors[dst++] = if (rgba) android.graphics.Color.rgb(first, green, third)
                        else android.graphics.Color.rgb(third, green, first)
                    src += channels
                }
            }
            target.setPixels(colors, 0, buf.width, 0, 0, buf.width, buf.height)
        }

        fun encode(buf: com.flir.thermalsdk.image.JavaImageBuffer): EncodedPreview? {
            return runCatching {
                if (buf.width <= 0 || buf.height <= 0) return null
                var full = previewFull
                if (full == null || full.width != buf.width || full.height != buf.height) {
                    full?.recycle()
                    full = android.graphics.Bitmap.createBitmap(buf.width, buf.height, android.graphics.Bitmap.Config.ARGB_8888)
                    previewFull = full
                }
                copyPixels(buf, full!!)
                val outW = minOf(buf.width, PREVIEW_MAX_WIDTH)
                val outH = maxOf(1, (buf.height.toLong() * outW / buf.width).toInt())
                var output = full
                if (outW != buf.width) {
                    var small = previewSmall
                    if (small == null || small.width != outW || small.height != outH) {
                        small?.recycle()
                        small = android.graphics.Bitmap.createBitmap(outW, outH, android.graphics.Bitmap.Config.ARGB_8888)
                        previewSmall = small
                        previewCanvas = android.graphics.Canvas(small)
                    }
                    previewRect.set(0, 0, outW, outH)
                    previewCanvas!!.drawBitmap(full, null, previewRect, previewPaint)
                    output = small!!
                }
                previewJpeg.reset()
                if (!output.compress(android.graphics.Bitmap.CompressFormat.JPEG, 80, previewJpeg)) return null
                EncodedPreview(previewJpeg.toByteArray(), outW, outH)
            }.getOrNull()
        }
    }
    private val thermalEncoder = PreviewEncoder()
    private val visualEncoder = PreviewEncoder()

    /// Первые секунды после подключения раз в секунду показываем разброс
    /// температур: по нему видно, ожила ли радиометрия после затвора.
    /// Дальше молчим, чтобы не забивать лог на 9 к/с.
    private fun logValuesPeriodically(mn: Double, mx: Double) {
        if (valuesLogged >= 5) return
        val now = android.os.SystemClock.uptimeMillis()
        if (now - lastValuesLogAt < 1000L) return
        lastValuesLogAt = now
        valuesLogged++
        Log.d(TAG, "температуры кадра: %.2f .. %.2f °C".format(mn, mx))
    }

    /// Диапазон сенсора — от -40 °C; всё, что ниже, SDK отдаёт как underflow
    /// (ровно -50 °C по всему кадру). Такой кадр приходит, пока не отработал
    /// затвор, и рисуется однотонным пятном. Разброс для лога считается
    /// тем же проходом по кадру.
    private fun checkRadiometry(values: DoubleArray): Boolean {
        if (values.isEmpty()) return false
        var mn = values[0]
        var mx = values[0]
        for (v in values) {
            if (v < mn) mn = v
            if (v > mx) mx = v
        }
        logValuesPeriodically(mn, mx)
        return mn > -45.0 && mx - mn > 0.01
    }

    /// Температуры уходят в Dart как float32: точности сенсора хватает
    /// с запасом, а кадр по каналу вдвое легче.
    private fun toFloats(values: DoubleArray): FloatArray {
        val out = FloatArray(values.size)
        for (i in values.indices) out[i] = values[i].toFloat()
        return out
    }

    /// Номер сессии, для которой сейчас идёт поиск.
    @Volatile private var pendingIdentityFor = 0

    /// Колбэк потока SDK. Кадр читаем здесь (это разрешено), а отключаться
    /// отсюда нельзя — только через worker.
    ///
    /// Видоискатель строится на готовой картинке `ThermalImage.getImage()`:
    /// радиометрия на этом модуле часто приходит пустой (весь кадр в
    /// underflow), а изображение — нет.
    private val streamListener = ThermalImageStreamListener {
        var values: FloatArray? = null
        var picture: ByteArray? = null
        var visual: EncodedPreview? = null
        var pictureW = 0
        var pictureH = 0
        var width = 0
        var height = 0
        var failure: Exception? = null

        // Кодировать картинку на каждом кадре незачем: видоискателю хватает
        // темпа PREVIEW_MIN_INTERVAL_MS.
        val now = android.os.SystemClock.uptimeMillis()
        val wantPicture = frameSink != null && now - lastPreviewAt >= PREVIEW_MIN_INTERVAL_MS
        // Полный кадр температур нужен только снимку; без него — раз в
        // RADIOMETRY_RECHECK_MS, чтобы видоискатель знал, жива ли радиометрия.
        val wantValues = snapshotWanted || now - lastRadiometryCheckAt >= RADIOMETRY_RECHECK_MS
        if (!wantPicture && !wantValues) return@ThermalImageStreamListener

        runCatching {
            camera?.withImage { thermalImage ->
                try {
                    thermalImage.temperatureUnit = TemperatureUnit.CELSIUS
                    // MSX подмешивает картинку обычной камеры; нам нужен
                    // чистый тепловой кадр.
                    runCatching {
                        val fusion = thermalImage.fusion
                        if (fusion != null &&
                            fusion.currentFusionMode !=
                            com.flir.thermalsdk.image.fusion.FusionMode.THERMAL_ONLY
                        ) {
                            fusion.setFusionMode(
                                com.flir.thermalsdk.image.fusion.FusionMode.THERMAL_ONLY
                            )
                        }
                    }
                    width = thermalImage.width
                    height = thermalImage.height

                    if (wantPicture) {
                        val encoded = thermalImage.image?.let(thermalEncoder::encode)
                        if (encoded != null) {
                            picture = encoded.bytes
                            pictureW = encoded.width
                            pictureH = encoded.height
                            visual = runCatching { thermalImage.photo?.let(visualEncoder::encode) }.getOrNull()
                        }
                    }

                    if (wantValues) {
                        lastRadiometryCheckAt = now
                        val raw = thermalImage.getValues(Rectangle(0, 0, width, height))
                        radiometryValid = checkRadiometry(raw)
                        if (radiometryValid) {
                            if (snapshotWanted) values = toFloats(raw)
                            if (!reportedRadiometry) {
                                reportedRadiometry = true
                                dumpRadiometry(thermalImage, raw)
                            }
                        } else if (framesSeen++ < 3) {
                            Log.d(TAG, "Кадр без радиометрии, показываем только картинку")
                        }
                    }
                } catch (e: Exception) {
                    failure = e
                }
            }
        }.onFailure { failure = it as? Exception ?: RuntimeException(it) }

        val temps = values
        val pic = picture
        val pw = pictureW
        val ph = pictureH
        val error = failure
        val hasTemperatures = radiometryValid
        if (pic == null && temps == null && error == null) return@ThermalImageStreamListener
        mainHandler.post {
            if (pic != null || temps != null) {
                deliverFrame(temps, hasTemperatures, width, height, pic, pw, ph, visual)
            } else if (error != null) {
                failSession(
                    "PROCESS_ERROR", error.localizedMessage ?: "$error", error.stackTraceToString()
                )
            }
        }
    }

    private class EncodedPreview(val bytes: ByteArray, val width: Int, val height: Int)


    /// Без калибровки затвором (NUC) Lepton отдаёт кадр, у которого все
    /// пиксели ниже диапазона — статистика показывает underflow, а картинка
    /// выходит однотонной. Прогоняем NUC сразу после подписки.
    private fun runShutterCalibration(cam: Camera) {
        runCatching {
            val calibration = cam.remoteControl?.calibration
            if (calibration == null) {
                Log.d(TAG, "Калибровка недоступна: нет remoteControl")
                return
            }
            val nuc = calibration.nuc()
            if (!nuc.isAvailable) {
                Log.d(TAG, "Команда NUC недоступна на этом модуле")
                return
            }
            Log.d(TAG, "Запускаю NUC (калибровка затвором)...")
            nuc.executeSync()
            Log.d(TAG, "NUC выполнен, состояние затвора: ${
                runCatching { calibration.shutterState().sync }.getOrNull()
            }")
        }.onFailure { Log.e(TAG, "Не удалось выполнить NUC", it) }
    }

    /// Что за потоки отдаёт камера и запущены ли они.
    private fun describeStreams(cam: Camera) {
        runCatching {
            val streams = cam.streams
            if (streams.isEmpty()) {
                Log.w(TAG, "Камера не сообщила ни одного потока")
                return
            }
            for (stream in streams) {
                Log.d(
                    TAG,
                    "поток: thermal=${stream.isThermal} streaming=${stream.isStreaming} " +
                        "fps=${runCatching { stream.frameRate }.getOrNull()}"
                )
                if (stream.isThermal && !stream.isStreaming) {
                    Log.d(TAG, "Тепловой поток не запущен — запускаю")
                    runCatching { stream.start({}, { err -> Log.e(TAG, "start: $err") }) }
                        .onFailure { Log.e(TAG, "Не удалось запустить поток", it) }
                }
            }
        }.onFailure { Log.e(TAG, "Не удалось прочитать список потоков", it) }
    }

    /// Разовая диагностика радиометрии: помогает понять, почему кадр
    /// приходит вырожденным (например, все значения -50 °C).
    private fun dumpRadiometry(image: com.flir.thermalsdk.image.ThermalImage, values: DoubleArray?) {
        runCatching {
            val stats = image.statistics
            Log.d(TAG, "statistics: min=${stats?.min} max=${stats?.max} avg=${stats?.average}")
        }.onFailure { Log.e(TAG, "statistics недоступна", it) }
        runCatching {
            val c = com.flir.thermalsdk.image.Point(image.width / 2, image.height / 2)
            Log.d(TAG, "valueAt(center)=${image.getValueAt(c)}")
        }.onFailure { Log.e(TAG, "getValueAt недоступен", it) }
        runCatching {
            val sc = image.scale
            Log.d(TAG, "scale: ${sc?.rangeMin} .. ${sc?.rangeMax} auto=${sc?.isAutoAdjustEnabled}")
        }.onFailure { Log.e(TAG, "scale недоступна", it) }
        runCatching {
            val buf = image.image
            if (buf == null) {
                Log.w(TAG, "getImage() вернул null")
            } else {
                val px = buf.pixelBuffer
                var mn = 255; var mx = 0
                for (b in px) { val v = b.toInt() and 0xFF; if (v < mn) mn = v; if (v > mx) mx = v }
                Log.d(
                    TAG,
                    "getImage: ${buf.width}x${buf.height} fmt=${buf.format} stride=${buf.stride} " +
                        "bytes=${px.size} pixMin=$mn pixMax=$mx"
                )
            }
        }.onFailure { Log.e(TAG, "getImage недоступен", it) }
        runCatching { Log.d(TAG, "thermalParameters=${image.thermalParameters}") }
            .onFailure { Log.e(TAG, "thermalParameters недоступны", it) }
        runCatching { Log.d(TAG, "fusion=${image.fusion?.currentFusionMode}") }
            .onFailure { Log.e(TAG, "fusion недоступен", it) }
        runCatching { Log.d(TAG, "cameraInformation=${image.cameraInformation}") }
            .onFailure { Log.e(TAG, "cameraInformation недоступна", it) }
        if (values != null && values.isNotEmpty()) {
            var mn = values[0]; var mx = values[0]; var sum = 0.0
            for (v in values) { if (v < mn) mn = v; if (v > mx) mx = v; sum += v }
            Log.d(
                TAG,
                "values: n=${values.size} min=$mn max=$mx avg=${sum / values.size} " +
                    "sample=${values.take(6).joinToString()}"
            )
        }
    }

    /// Отключение тоже уводим с worker-потока: `disconnect()` берёт тот же
    /// замок, что и зависший `connect()`, и заблокировал бы очередь.
    private fun tearDownCamera() {
        connecting = false
        val cam = camera
        camera = null
        Thread({
            runCatching { DiscoveryFactory.getInstance().stop(*INTERFACES) }
            if (cam != null) {
                runCatching { cam.unsubscribeAllStreams() }
                runCatching { cam.disconnect() }
                runCatching { cam.close() }
                Log.d(TAG, "Камера отключена")
            }
        }, "flir-teardown").apply { isDaemon = true }.start()
    }

    // --- Раздача кадров ---

    private fun deliverFrame(
        values: FloatArray?,
        hasTemperatures: Boolean,
        width: Int,
        height: Int,
        picture: ByteArray?,
        pictureW: Int,
        pictureH: Int,
        visual: EncodedPreview?
    ) {
        if (sessionState != SessionState.LIVE) {
            sessionState = SessionState.LIVE
            mainHandler.removeCallbacks(watchdog)
            Log.d(
                TAG,
                "Первый кадр: ${width}x$height, температуры=${values != null}, " +
                    "картинка=${picture?.size ?: 0} байт"
            )
            emitStatus("live")
            val starts = ArrayList(pendingStarts).also { pendingStarts.clear() }
            for (r in starts) runCatching { r.success(true) }
        }

        // Снимок отдаём только с настоящими температурами: по ним строится
        // профиль лица, картинка для этого не годится.
        if (values != null && pendingSnapshots.isNotEmpty()) {
            val snapshots = ArrayList(pendingSnapshots).also { pendingSnapshots.clear() }
            updateSnapshotWanted()
            val payload = mapOf("width" to width, "height" to height, "data" to values)
            for (r in snapshots) runCatching { r.success(payload) }
            // Никто не смотрит поток — сенсор держать незачем.
            if (frameSink == null) closeSession()
        }

        val sink = frameSink ?: return
        if (picture == null) return
        lastPreviewAt = android.os.SystemClock.uptimeMillis()
        runCatching {
            sink.success(
                mapOf(
                    "event" to "frame",
                    "format" to "jpeg",
                    "width" to pictureW,
                    "height" to pictureH,
                    "bytes" to picture,
                    "visualBytes" to visual?.bytes,
                    "hasTemperatures" to hasTemperatures
                )
            )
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
            Log.e(TAG, "KeyStore недоступен", e)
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
            Log.e(TAG, "Ошибка KeyStore", e)
            result.error("KEYSTORE_ERROR", e.localizedMessage, null)
        }
    }
}
