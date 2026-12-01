package com.example.thermal_app

import android.util.Log
import androidx.camera.camera2.Camera2Config
import androidx.camera.core.CameraXConfig
import io.flutter.app.FlutterApplication

/**
 * Кастомный Application для подавления отладочного спама CameraX (DEBUG/INFO).
 * Устанавливает минимальный уровень логирования CameraX на Log.ERROR.
 */
class MainApplication : FlutterApplication(), CameraXConfig.Provider {
    override fun getCameraXConfig(): CameraXConfig {
        return CameraXConfig.Builder.fromConfig(Camera2Config.defaultConfig())
            .setMinimumLoggingLevel(Log.ERROR)
            .build()
    }
}
