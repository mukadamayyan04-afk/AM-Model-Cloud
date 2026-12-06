import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class CloudModel {
  const CloudModel({required this.key, required this.name, required this.size, required this.uploadedAt});
  final String key;
  final String name;
  final int size;
  final String uploadedAt;

  factory CloudModel.fromJson(Map<String, dynamic> json) => CloudModel(
    key: json['key'] as String,
    name: json['name'] as String,
    size: (json['size'] as num).toInt(),
    uploadedAt: json['uploadedAt'] as String,
  );
}

class CloudStorageService {
  CloudStorageService({Dio? dio}) : _dio = dio ?? Dio();

  static const _secure = FlutterSecureStorage();
  static const _urlKey = 'am_cloud_worker_url';
  static const _tokenKey = 'am_cloud_access_token';
  final Dio _dio;

  String? baseUrl;
  String? _token;

  bool get isConfigured => (baseUrl ?? '').isNotEmpty && (_token ?? '').isNotEmpty;

  Future<void> loadConfig() async {
    baseUrl = (await _secure.read(key: _urlKey))?.trim().replaceFirst(RegExp(r'/+$'), '');
    _token = await _secure.read(key: _tokenKey);
  }

  Future<void> saveConfig({required String workerUrl, required String token}) async {
    final normalized = workerUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw Exception('Worker URL must be a valid HTTPS URL.');
    }
    if (token.trim().length < 24) {
      throw Exception('Access token looks too short. Use a long random token.');
    }
    await _secure.write(key: _urlKey, value: normalized);
    await _secure.write(key: _tokenKey, value: token.trim());
    baseUrl = normalized;
    _token = token.trim();
  }

  Future<void> clearConfig() async {
    await _secure.delete(key: _urlKey);
    await _secure.delete(key: _tokenKey);
    baseUrl = null;
    _token = null;
  }

  Map<String, String> get _headers => {
    'Authorization': 'Bearer $_token',
    'Content-Type': 'application/json',
  };

  Uri _uri(String path, [Map<String, String>? query]) {
    if (!isConfigured) throw Exception('Cloud storage is not configured.');
    return Uri.parse('$baseUrl$path').replace(queryParameters: query);
  }

  Future<Map<String, dynamic>> _get(String path, [Map<String, String>? query]) async {
    final response = await http.get(_uri(path, query), headers: _headers).timeout(const Duration(seconds: 30));
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(body['error'] ?? 'Cloud request failed (${response.statusCode}).');
    }
    return body;
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> data) async {
    final response = await http.post(_uri(path), headers: _headers, body: jsonEncode(data))
      .timeout(const Duration(seconds: 30));
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(body['error'] ?? 'Cloud request failed (${response.statusCode}).');
    }
    return body;
  }

  Future<void> testConnection() async {
    final response = await http.get(_uri('/health')).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw Exception('Worker health check failed (${response.statusCode}).');
    await listModels();
  }

  Future<List<CloudModel>> listModels() async {
    final body = await _get('/api/models');
    final rows = body['models'] as List<dynamic>? ?? [];
    return rows.map((item) => CloudModel.fromJson(item as Map<String, dynamic>)).toList();
  }

  Future<void> uploadFile(File file, {required String name}) async {
    final size = await file.length();
    final extension = name.contains('.') ? name.split('.').last.toLowerCase() : 'bin';
    final contentType = switch (extension) {
      'gguf' => 'application/octet-stream',
      'onnx' => 'application/octet-stream',
      'safetensors' => 'application/octet-stream',
      'tflite' => 'application/octet-stream',
      _ => 'application/octet-stream',
    };
    final init = await _post('/api/upload-url', {
      'name': name,
      'contentType': contentType,
      'size': size,
    });
    final uploadUrl = init['uploadUrl'] as String;
    final response = await _dio.put<void>(
      uploadUrl,
      data: file.openRead(),
      options: Options(
        headers: {
          Headers.contentTypeHeader: contentType,
          Headers.contentLengthHeader: size,
        },
        responseType: ResponseType.plain,
        validateStatus: (status) => status != null && status >= 200 && status < 300,
      ),
      onSendProgress: (sent, total) {},
    );
    if (response.statusCode == null || response.statusCode! < 200 || response.statusCode! >= 300) {
      throw Exception('Cloud upload failed (${response.statusCode}).');
    }
  }

  Future<void> downloadFile(CloudModel model, String destinationPath) async {
    final body = await _get('/api/download-url', {'key': model.key});
    final downloadUrl = body['downloadUrl'] as String;
    await _dio.download(
      downloadUrl,
      destinationPath,
      options: Options(
        followRedirects: true,
        validateStatus: (status) => status != null && status >= 200 && status < 300,
      ),
    );
  }

  Future<void> deleteModel(String key) async {
    await _post('/api/delete', {'key': key});
  }
}
