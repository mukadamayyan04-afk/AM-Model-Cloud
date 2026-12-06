import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class CloudModel {
  const CloudModel({required this.key,required this.name,required this.format,required this.size,required this.sha256,required this.uploadedAt,required this.versionCount,required this.latestVersionId});
  final String key,name,format,sha256,uploadedAt,latestVersionId;
  final int size,versionCount;
  factory CloudModel.fromJson(Map<String,dynamic> j)=>CloudModel(
    key:j['id'] as String,name:j['name'] as String,format:j['format'] as String,
    size:(j['size'] as num).toInt(),sha256:j['sha256'] as String,
    uploadedAt:j['uploadedAt'] as String,versionCount:(j['versionCount'] as num).toInt(),
    latestVersionId:j['latestVersionId'] as String);
}
class CloudVersion {
  const CloudVersion({required this.id,required this.format,required this.size,required this.sha256,required this.createdAt});
  final String id,format,sha256,createdAt;
  final int size;
  factory CloudVersion.fromJson(Map<String,dynamic> j)=>CloudVersion(
    id:j['id'] as String,format:j['format'] as String,size:(j['size'] as num).toInt(),
    sha256:j['sha256'] as String,createdAt:j['createdAt'] as String);
}
class CloudStorageService {
  CloudStorageService({Dio? dio}):_dio=dio??Dio();
  static const _secure=FlutterSecureStorage();
  static const _urlKey='am_cloud_worker_url',_tokenKey='am_cloud_access_token';
  final Dio _dio;
  String? baseUrl,_token;
  bool get isConfigured=>(baseUrl??'').isNotEmpty&&(_token??'').isNotEmpty;
  Options get _auth=>Options(headers:{'Authorization':'Bearer $_token'});
  Uri _uri(String path)=>Uri.parse('$baseUrl$path');

  Future<void> loadConfig() async {
    baseUrl=(await _secure.read(key:_urlKey))?.trim().replaceFirst(RegExp(r'/+$'),'');
    _token=await _secure.read(key:_tokenKey);
  }
  Future<void> saveConfig({required String workerUrl,required String token}) async {
    final normalized=workerUrl.trim().replaceFirst(RegExp(r'/+$'),'');
    final uri=Uri.tryParse(normalized);
    final localHttp=uri!=null&&uri.scheme=='http'&&
      (uri.host=='127.0.0.1'||uri.host=='localhost'||uri.host.startsWith('192.168.')||uri.host.startsWith('10.')||uri.host.startsWith('172.'));
    if(uri==null||uri.host.isEmpty||!(uri.scheme=='https'||localHttp)) {
      throw Exception('Use HTTPS, or HTTP only for localhost/private LAN addresses.');
    }
    if(token.trim().length<32) throw Exception('Server token must be at least 32 characters.');
    await _secure.write(key:_urlKey,value:normalized);
    await _secure.write(key:_tokenKey,value:token.trim());
    baseUrl=normalized;_token=token.trim();
  }
  Future<void> clearConfig() async {
    await _secure.delete(key:_urlKey);await _secure.delete(key:_tokenKey);
    baseUrl=null;_token=null;
  }
  Future<void> testConnection() async {
    final r=await _dio.getUri(_uri('/health'));
    if(r.statusCode!=200||(r.data is! Map)||r.data['ok']!=true) throw Exception('Self-hosted server health check failed.');
    await listModels();
  }
  Future<Map<String,dynamic>> getSystemStatus() async {
    final r=await _dio.getUri(_uri('/api/system/status'),options:_auth);
    return Map<String,dynamic>.from(r.data as Map);
  }
  Future<Map<String,dynamic>> getComputeStatus() async {
    final r=await _dio.getUri(_uri('/api/compute/status'),options:_auth);
    return Map<String,dynamic>.from(r.data as Map);
  }
  Future<Map<String,dynamic>> startCompute(String modelName) async {
    final r=await _dio.postUri(_uri('/api/compute/start'),data:{'model':modelName},options:_auth);
    return Map<String,dynamic>.from(r.data as Map);
  }
  Future<void> stopCompute() async {
    await _dio.postUri(_uri('/api/compute/stop'),data:<String,dynamic>{},options:_auth);
  }
  Future<Map<String,dynamic>> runComputeInference(String prompt) async {
    final r=await _dio.postUri(_uri('/api/compute/infer'),data:{'prompt':prompt},
      options:Options(headers:{'Authorization':'Bearer $_token'},receiveTimeout:const Duration(seconds:130),sendTimeout:const Duration(seconds:15)));
    return Map<String,dynamic>.from(r.data as Map);
  }
  Future<List<CloudModel>> listModels() async {
    final r=await _dio.getUri(_uri('/api/models'),options:_auth);
    final rows=r.data['models'] as List<dynamic>? ?? [];
    return rows.map((e)=>CloudModel.fromJson(e as Map<String,dynamic>)).toList();
  }
  Future<void> uploadFile(File file,{required String name, void Function(int sent,int total)? onProgress}) async {
    final size=await file.length();
    final format=name.contains('.')?name.split('.').last.toLowerCase():'unknown';
    final response=await _dio.putUri(_uri('/api/models'),data:file.openRead(),
      options:Options(headers:{'Authorization':'Bearer $_token','Content-Type':'application/octet-stream',
        'Content-Length':size,'X-Model-Name':name,'X-Model-Format':format},
        contentType:'application/octet-stream',validateStatus:(s)=>s!=null&&s>=200&&s<300),
      onSendProgress:onProgress);
    if(response.statusCode!=201) throw Exception('Server upload failed (' + response.statusCode.toString() + ').');
  }
  Future<List<CloudVersion>> listVersions(String name) async {
    final uri=_uri('/api/models/' + Uri.encodeComponent(name) + '/versions');
    final r=await _dio.getUri(uri,options:_auth);
    final rows=r.data['versions'] as List<dynamic>? ?? [];
    return rows.map((e)=>CloudVersion.fromJson(e as Map<String,dynamic>)).toList();
  }
  Future<void> downloadFile(CloudModel model,String destinationPath) async {
    final uri=_uri('/api/models/' + Uri.encodeComponent(model.name) + '/download')
      .replace(queryParameters:{'version':model.latestVersionId});
    try {
      await _dio.downloadUri(uri,destinationPath,options:_auth);
      final digest=await sha256.bind(File(destinationPath).openRead()).first;
      if(digest.toString()!=model.sha256) throw Exception('Downloaded model failed SHA-256 verification.');
    } catch (_) {
      final file=File(destinationPath);
      if(await file.exists()) await file.delete();
      rethrow;
    }
  }
  Future<void> deleteVersion(String name,String versionId) async {
    final uri=_uri('/api/models/' + Uri.encodeComponent(name)).replace(queryParameters:{'version':versionId});
    await _dio.deleteUri(uri,options:_auth);
  }
  Future<void> deleteModel(String key) async {
    await _dio.deleteUri(_uri('/api/models/' + Uri.encodeComponent(key)),options:_auth);
  }
}
