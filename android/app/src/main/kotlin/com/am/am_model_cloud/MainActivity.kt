package com.am.am_model_cloud

import android.os.Build
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "am_model_cloud/vulkan"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceVulkanInfo" -> {
                        try {
                            result.success(readVulkanInfo())
                        } catch (error: Exception) {
                            result.error("VULKAN_PROBE_FAILED", error.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun readVulkanInfo(): Map<String, Any> {
        val pm = applicationContext.packageManager
        val features = pm.systemAvailableFeatures
        val level = features.firstOrNull { it.name == PackageManager.FEATURE_VULKAN_HARDWARE_LEVEL }?.version ?: 0
        val compute = features.firstOrNull { it.name == PackageManager.FEATURE_VULKAN_HARDWARE_COMPUTE }?.version ?: 0
        val version = features.firstOrNull { it.name == PackageManager.FEATURE_VULKAN_HARDWARE_VERSION }?.version ?: 0
        val deqp = features.firstOrNull { it.name == "android.software.vulkan.deqp.level" }?.version ?: 0
        fun versionString(value: Int): String {
            if (value == 0) return "not reported"
            val major = value shr 22
            val minor = (value shr 12) and 0x3ff
            val patch = value and 0xfff
            return "$major.$minor.$patch"
        }
        return mapOf(
            "manufacturer" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "hardware" to Build.HARDWARE,
            "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
            "vulkanHardwareLevelSupported" to pm.hasSystemFeature(PackageManager.FEATURE_VULKAN_HARDWARE_LEVEL),
            "vulkanComputeSupported" to pm.hasSystemFeature(PackageManager.FEATURE_VULKAN_HARDWARE_COMPUTE),
            "vulkanHardwareLevel" to level,
            "vulkanComputeLevel" to compute,
            "vulkanVersionCode" to version,
            "vulkanVersion" to versionString(version),
            "vulkanDeqpLevel" to deqp,
            "interpretation" to if (pm.hasSystemFeature(PackageManager.FEATURE_VULKAN_HARDWARE_COMPUTE))
                "Android reports hardware-accelerated Vulkan compute support. llama.cpp backend compatibility and real inference still require a runtime test."
            else if (pm.hasSystemFeature(PackageManager.FEATURE_VULKAN_HARDWARE_LEVEL))
                "Android reports Vulkan graphics support, but the optional Vulkan compute feature is not declared."
            else
                "Android does not declare Vulkan hardware support for this device."
        )
    }
}
