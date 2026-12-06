import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class HostedModel {
  const HostedModel({required this.id,required this.name,required this.format,required this.size,required this.sha256,required this.uploadedAt,required this.versionCount,required this.latestVersionId});
  final String id,name,format,sha256,uploadedAt,latestVersionId;
  final int size,versionCount;
  factory HostedModel.fromJson(Map<String,dynamic> j)=>HostedModel(
    id:j['id'] as String,name:j['name'] as String,format:j['format'] as String,
    size:(j['size'] as num).toInt(),sha256:j['sha256'] as String,
    uploadedAt:j['uploadedAt'] as String,versionCount:(j['versionCount'] as num).toInt(),
    latestVersionId:j['latestVersionId'] as String);
}
class HostedVersion {
  const HostedVersion({required this.id,required this.name,required this.format,required this.size,required this.sha256,required this.createdAt});
  final String id,name,format,sha256,createdAt;
  final int size;
  factory HostedVersion.fromJson(Map<String,dynamic> j)=>HostedVersion(
    id:j['id'] as String,name:j['name'] as String,format:j['format'] as String,
    size:(j['size'] as num).toInt(),sha256:j['sha256'] as String,createdAt:j['createdAt'] as String);
}
class SelfHostedStorageService {
  SelfHostedStorageService({Dio? dio}):_dio=dio??Dio();
  static const _secure=FlutterSecureStorage();
  static const _urlKey='am_selfhosted_url',_tokenKey='am_selfhosted_token';
  final Dio _dio;
  String? baseUrl,_token;
  bool get isConfigured=>(baseUrl??'').isNotEmpty&&(_token??'').isNotEmpty;
  Options get _options=>Options(headers:{'Authorization':'Bearer $_token'});
  Uri _uri(String path)=>Uri.parse('$baseUrl$path');
  Future<void> loadConfig() async {
    baseUrl=(await _secure.read(key:_urlKey))?.trim().replaceFirst(RegExp(r'/+$'),'');
    _token=await _secure.read(key:_tokenKey);
  }
  Future<void> saveConfig({required String url,required String token}) async {
    final normalized=url.trim().replaceFirst(RegExp(r'/+$'),'');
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
    final r=await _dio.getUri(_uri('/health'),options:Options(responseType:ResponseType.json));
    if(r.statusCode!=200||(r.data is! Map)||r.data['ok']!=true) throw Exception('Server health check failed.');
    await listModels();
  }
  Future<List<HostedModel>> listModels() async {
    final r=await _dio.getUri(_uri('/api/models'),options:_options);
    final rows=(r.data['models'] as List<dynamic>? ?? []);
    return rows.map((e)=>HostedModel.fromJson(e as Map<String,dynamic>)).toList();
  }
  Future<List<HostedVersion>> listVersions(String name) async {
    final r=await _dio.getUri(_uri('/api/models/\${Uri.encodeComponent(name)}/versions'),options:_options);
    return (r.data['versions'] as List<dynamic>).map((e)=>HostedVersion.fromJson(e as Map<String,dynamic>)).toList();
  }
  Future<String> uploadFile(File file,{required String name}) async {
    final size=await file.length();
    final format=name.contains('.')?name.split('.').last.toLowerCase():'unknown';
    final r=await _dio.putUri(_uri('/api/models'),data:file.openRead(),
      options:Options(headers:{'Authorization':'Bearer $_token','Content-Type':'application/octet-stream',
        'Content-Length':size,'X-Model-Name':name,'X-Model-Format':format},
        contentType:'application/octet-stream',validateStatus:(s)=>s!=null&&s>=200&&s<300),
      onSendProgress:(sent,total){});
    if(r.statusCode!=201) throw Exception('Upload failed (\${r.statusCode}).');
    return r.data['versionId'] as String;
  }
  Future<void> downloadVersion(String name,String versionId,String destination) async {
    final uri=_uri('/api/models/\${Uri.encodeComponent(name)}/download').replace(queryParameters:{'version':versionId});
    await _dio.downloadUri(uri,destination,options:_options);
    final digest=await sha256.bind(File(destination).openRead()).first;
    if(digest.toString().isEmpty) throw Exception('Downloaded file checksum could not be calculated.');
  }
  Future<void> deleteVersion(String name,String versionId) async {
    final uri=_uri('/api/models/\${Uri.encodeComponent(name)}').replace(queryParameters:{'version':versionId});
    await _dio.deleteUri(uri,options:_options);
  }
  Future<void> deleteModel(String name) async {
    await _dio.deleteUri(_uri('/api/models/\${Uri.encodeComponent(name)}'),options:_options);
  }
}
