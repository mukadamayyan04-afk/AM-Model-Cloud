import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class GitHubContentItem {
  const GitHubContentItem({required this.name,required this.path,required this.type,required this.size,required this.downloadUrl,required this.htmlUrl});
  final String name,path,type,downloadUrl,htmlUrl;
  final int size;
  factory GitHubContentItem.fromJson(Map<String,dynamic> j)=>GitHubContentItem(
    name:j['name'] as String,path:j['path'] as String,type:j['type'] as String,
    size:(j['size'] as num? ?? 0).toInt(),downloadUrl:(j['download_url'] as String?)??'',
    htmlUrl:(j['html_url'] as String?)??'');
}

class GitHubContentPage {
  const GitHubContentPage({required this.items, required this.hasMore});
  final List<GitHubContentItem> items;
  final bool hasMore;
}

class GitHubRepositoryService {
  GitHubRepositoryService({Dio? dio}):_dio=dio??Dio(BaseOptions(
    baseUrl:'https://api.github.com',
    headers:{'Accept':'application/vnd.github+json','X-GitHub-Api-Version':'2022-11-28'},
    connectTimeout:const Duration(seconds:15),receiveTimeout:const Duration(seconds:45)));
  static const _secure=FlutterSecureStorage();
  static const _tokenKey='am_github_pat',_repoKey='am_github_repo';
  final Dio _dio;
  String? _token,repository;
  bool get isConnected=>(repository??'').isNotEmpty;
  Options get _auth=>Options(headers: _token==null||_token!.isEmpty?{}:{'Authorization':'Bearer $_token'});
  Future<void> loadConfig() async {
    _token=await _secure.read(key:_tokenKey);
    repository=await _secure.read(key:_repoKey);
  }
  Future<void> connect({required String repo, String? token}) async {
    final clean=repo.trim().replaceAll(RegExp(r'^https?://github\.com/'),'').replaceAll(RegExp(r'\.git$'),'').replaceAll(RegExp(r'/+$'),'');
    if(!RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(clean)) {
      throw Exception('Enter repository as owner/name.');
    }
    if(token!=null&&token.trim().isNotEmpty) {
      _token=token.trim();
      await _secure.write(key:_tokenKey,value:_token);
    }
    final response=await _dio.get('/repos/$clean',options:_auth);
    if(response.statusCode!=200) throw Exception('GitHub repository could not be accessed.');
    repository=clean;
    await _secure.write(key:_repoKey,value:clean);
  }
  Future<void> disconnect() async {
    await _secure.delete(key:_tokenKey);await _secure.delete(key:_repoKey);
    _token=null;repository=null;
  }
  Future<GitHubContentPage> listContentsPage({String path='', int page=1}) async {
    final repo=repository;
    if(repo==null) throw Exception('Connect a GitHub repository first.');
    final parts=repo.split('/');
    final encoded=path.trim().isEmpty?'': '/'+path.split('/').map(Uri.encodeComponent).join('/');
    final response=await _dio.get('/repos/${parts[0]}/${parts[1]}/contents$encoded',
      queryParameters:{'per_page':100,'page':page},options:_auth);
    final data=response.data;
    final rows=data is List?data:(data is Map?[data]:[]);
    final items=rows.map((e)=>GitHubContentItem.fromJson(Map<String,dynamic>.from(e as Map))).toList()
      ..sort((a,b)=>a.type==b.type?(a.name.toLowerCase().compareTo(b.name.toLowerCase())):(a.type=='dir'?-1:1));
    return GitHubContentPage(items:items,hasMore:items.length==100);
  }
  Future<List<GitHubContentItem>> listContents({String path=''}) async => (await listContentsPage(path:path)).items;
  Future<void> downloadFile(GitHubContentItem item,String destination) async {
    if(item.type!='file'||item.downloadUrl.isEmpty) throw Exception('This item is not a downloadable file.');
    if(item.size>100*1024*1024) throw Exception('GitHub repository files over 100 MB are not supported. Use a GitHub Release asset or Git LFS.');
    await _dio.download(item.downloadUrl,destination,options:_auth);
  }
}
