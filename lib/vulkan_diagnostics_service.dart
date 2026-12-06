import 'package:flutter/services.dart';

class VulkanDiagnosticsService {
  static const MethodChannel _channel = MethodChannel('am_model_cloud/vulkan');

  Future<Map<String,dynamic>> inspectDevice() async {
    final result = await _channel.invokeMapMethod<String,dynamic>('getDeviceVulkanInfo');
    if (result == null) throw StateError('Android Vulkan probe returned no data.');
    return result;
  }
}
