import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'cloud_storage_service.dart';
import 'github_repository_service.dart';
import 'vulkan_diagnostics_service.dart';

void main() => runApp(const AMModelCloudApp());

class AMModelCloudApp extends StatelessWidget {
  const AMModelCloudApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'AM Model Cloud',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF48C7B5), brightness: Brightness.dark),
      scaffoldBackgroundColor: const Color(0xFF0A1018),
      useMaterial3: true,
    ),
    home: const DashboardPage(),
  );
}

class ModelRecord {
  const ModelRecord({required this.name, required this.format, required this.sizeBytes, required this.path, required this.sha256, required this.addedAt});
  final String name, format, path, sha256, addedAt;
  final int sizeBytes;
  Map<String, dynamic> toJson() => {'name': name, 'format': format, 'sizeBytes': sizeBytes, 'path': path, 'sha256': sha256, 'addedAt': addedAt};
  factory ModelRecord.fromJson(Map<String, dynamic> j) => ModelRecord(
    name: j['name'] as String, format: j['format'] as String, sizeBytes: j['sizeBytes'] as int,
    path: j['path'] as String, sha256: j['sha256'] as String, addedAt: j['addedAt'] as String,
  );
}

String formatBytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1048576) return '${(n / 1024).toStringAsFixed(1)} KB';
  if (n < 1073741824) return '${(n / 1048576).toStringAsFixed(1)} MB';
  return '${(n / 1073741824).toStringAsFixed(2)} GB';
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  static const _key = 'am_model_cloud_models_v2';
  static const _extensions = ['gguf','onnx','safetensors','bin','pt','pth','tflite','mlmodel','model','ckpt'];
  int _tab = 0;
  bool _loading = true, _busy = false;
  String? _error;
  List<ModelRecord> _models = [];
  int _localVisibleCount = 26;
  final CloudStorageService _cloud = CloudStorageService();
  final GitHubRepositoryService _github = GitHubRepositoryService();
  final TextEditingController _githubRepoController = TextEditingController(text: 'mukadamayyan04-afk/AM-Model-Cloud');
  final TextEditingController _githubTokenController = TextEditingController();
  List<GitHubContentItem> _githubItems = [];
  int _githubPageNumber = 1;
  bool _githubHasMore = false, _githubLoadingMore = false;
  bool _githubConnected = false, _githubBusy = false;
  String _githubPath = '', _githubStatus = 'Connect a GitHub repository to browse and import files.';
  Map<String,dynamic>? _serverSystemStatus;
  final VulkanDiagnosticsService _vulkan = VulkanDiagnosticsService();
  final TextEditingController _computePromptController = TextEditingController(text: 'Reply with a short hello and confirm local inference is working.');
  Map<String,dynamic>? _deviceVulkanInfo, _computeRuntimeInfo;
  String? _computeModelName;
  String _computeAnswer = '';
  bool _computeBusy = false;
  final TextEditingController _workerUrlController = TextEditingController();
  final TextEditingController _cloudTokenController = TextEditingController();
  List<CloudModel> _cloudModels = [];
  final Set<String> _pendingUploads = {}, _pendingDownloads = {}, _pendingImports = {};
  String? _cloudNextCursor;
  bool _cloudHasMore = false, _cloudLoadingMore = false;
  bool _cloudConfigured = false;
  bool _cloudLoading = false;
  bool _cloudBusy = false;
  bool _workerChecking = false;
  String _workerStatus = 'No compute worker is registered. This build provides model storage, not GPU inference.';
  String? _transferStatus;

  @override
  void initState() {
    super.initState();
    _loadModels();
    _loadCloudConfig();
    _loadGitHubConfig();
  }

  @override
  void dispose() {
    _workerUrlController.dispose();
    _cloudTokenController.dispose();
    _githubRepoController.dispose();
    _githubTokenController.dispose();
    _computePromptController.dispose();
    super.dispose();
  }

  Future<void> _loadGitHubConfig() async {
    try {
      await _github.loadConfig();
      if (!mounted) return;
      if (_github.repository != null) {
        _githubRepoController.text = _github.repository!;
        await _connectGitHub(loadSaved: true);
      }
    } catch (e) {
      if (mounted) setState(() => _githubStatus = 'Could not load GitHub settings: $e');
    }
  }

  Future<void> _connectGitHub({bool loadSaved = false}) async {
    if (_githubBusy) return;
    setState(() { _githubBusy = true; _githubStatus = 'Connecting to GitHub…'; });
    try {
      await _github.connect(repo: _githubRepoController.text,
        token: loadSaved ? null : _githubTokenController.text);
      _githubTokenController.clear();
      await _loadGitHubContents(path: '');
      if (mounted) setState(() {
        _githubConnected = true;
        _githubStatus = 'Connected to ${_github.repository}.';
      });
    } catch (e) {
      if (mounted) setState(() {
        _githubConnected = false;
        _githubStatus = 'GitHub connection failed: $e';
      });
    } finally {
      if (mounted) setState(() => _githubBusy = false);
    }
  }

  Future<void> _loadGitHubContents({required String path}) async {
    if (!_github.isConnected) return;
    setState(() => _githubBusy = true);
    try {
      final page = await _github.listContentsPage(path: path, page: 1, refresh: true);
      if (mounted) setState(() {
        _githubPath = path; _githubPageNumber = 1; _githubItems = page.items; _githubHasMore = page.hasMore;
        _githubConnected = true;
        _githubStatus = page.items.isEmpty ? 'This folder is empty.' : '${page.items.length} item(s) loaded.';
      });
    } catch (e) {
      if (mounted) setState(() => _githubStatus = 'Could not browse repository: $e');
    } finally {
      if (mounted) setState(() => _githubBusy = false);
    }
  }

  Future<void> _loadMoreGitHubContents() async {
    if (_githubLoadingMore || !_githubHasMore) return;
    setState(() => _githubLoadingMore = true);
    try {
      final next = _githubPageNumber + 1;
      final page = await _github.listContentsPage(path: _githubPath, page: next);
      if (mounted) setState(() {
        _githubPageNumber = next; _githubHasMore = page.hasMore;
        _githubItems = [..._githubItems, ...page.items]..sort((a,b) => a.type == b.type ? a.name.toLowerCase().compareTo(b.name.toLowerCase()) : (a.type == 'dir' ? -1 : 1));
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not load more GitHub files: $e'), action: SnackBarAction(label: 'Retry', onPressed: _loadMoreGitHubContents)));
    } finally { if (mounted) setState(() => _githubLoadingMore = false); }
  }

  Future<void> _importGitHubFile(GitHubContentItem item) async {
    if (_githubBusy || item.type != 'file') return;
    final ext = item.name.contains('.') ? item.name.split('.').last.toLowerCase() : '';
    if (!_extensions.contains(ext)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('This file type is not a supported model format.')));
      return;
    }
    setState(() { _githubBusy = true; _pendingImports.add(item.path); });
    try {
      final safeName = item.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final target = File('${(await _vault()).path}/github_${DateTime.now().microsecondsSinceEpoch}_$safeName');
      await _github.downloadFile(item, target.path);
      final digest = await sha256.bind(target.openRead()).first;
      final record = ModelRecord(name: item.name, format: ext.toUpperCase(),
        sizeBytes: await target.length(), path: target.path, sha256: digest.toString(),
        addedAt: DateTime.now().toUtc().toIso8601String());
      if (!mounted) return;
      setState(() { _models = [..._models, record]; _pendingImports.remove(item.path); });
      await _save();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Imported ${item.name} from GitHub into your model vault.')));
    } catch (e) {
      if (mounted) { setState(() => _pendingImports.remove(item.path)); ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('GitHub download failed: $e'), action: SnackBarAction(label: 'Retry', onPressed: () => _importGitHubFile(item)))); }
    } finally {
      if (mounted) setState(() { _pendingImports.remove(item.path); _githubBusy = false; });
    }
  }

  Future<void> _disconnectGitHub() async {
    await _github.disconnect();
    if (mounted) setState(() {
      _githubConnected = false; _githubItems = []; _githubPath = '';
      _githubStatus = 'GitHub disconnected.';
    });
  }

  Future<void> _loadCloudConfig() async {
    try {
      await _cloud.loadConfig();
      if (!mounted) return;
      _workerUrlController.text = _cloud.baseUrl ?? '';
      setState(() => _cloudConfigured = _cloud.isConfigured);
      if (_cloudConfigured) await _refreshCloud(showErrors: false);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not load secure server settings: $e');
    }
  }

  Future<void> _saveCloudConfig() async {
    setState(() => _cloudBusy = true);
    try {
      await _cloud.saveConfig(workerUrl: _workerUrlController.text, token: _cloudTokenController.text);
      await _cloud.testConnection();
      if (!mounted) return;
      setState(() => _cloudConfigured = true);
      _cloudTokenController.clear();
      await _refreshCloud(showErrors: false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Self-hosted server verified and saved securely.')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Self-hosted server failed: $e')));
    } finally {
      if (mounted) setState(() => _cloudBusy = false);
    }  }

  Future<void> _refreshCloud({bool showErrors = true}) async {
    if (!_cloud.isConfigured) return;
    setState(() => _cloudLoading = true);
    try {
      final page = await _cloud.listModelsPage();
      if (mounted) setState(() { _cloudModels = page.items; _cloudNextCursor = page.nextCursor; _cloudHasMore = page.hasMore; });
    } catch (e) {
      if (showErrors && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not load cloud models: $e')));
    } finally {
      if (mounted) setState(() => _cloudLoading = false);
    }
  }

  Future<void> _loadMoreCloud() async {
    if (_cloudLoadingMore || !_cloudHasMore || _cloudNextCursor == null) return;
    setState(() => _cloudLoadingMore = true);
    try {
      final page = await _cloud.listModelsPage(cursor: _cloudNextCursor);
      if (mounted) setState(() { _cloudModels = [..._cloudModels, ...page.items]; _cloudNextCursor = page.nextCursor; _cloudHasMore = page.hasMore; });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not load more cloud models: $e'), action: SnackBarAction(label: 'Retry', onPressed: _loadMoreCloud)));
    } finally { if (mounted) setState(() => _cloudLoadingMore = false); }
  }

  Future<void> _uploadModel(ModelRecord model) async {
    if (!_cloud.isConfigured || _cloudBusy) return;
    setState(() { _cloudBusy = true; _pendingUploads.add(model.path); });
    try {
      await _cloud.uploadFile(File(model.path), name: model.name, onProgress: (sent, total) {
        if (mounted && total > 0) setState(() => _transferStatus = 'Uploading ${model.name}: ${(sent * 100 / total).clamp(0,100).toStringAsFixed(0)}%');
      });
      if (mounted) setState(() => _pendingUploads.remove(model.path));
      await _refreshCloud(showErrors: false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Uploaded ${model.name} to your Redmi server.')));
    } catch (e) {
      if (mounted) { setState(() => _pendingUploads.remove(model.path)); ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cloud upload failed: $e'), action: SnackBarAction(label: 'Retry', onPressed: () => _uploadModel(model)))); }
    } finally {
      if (mounted) setState(() { _pendingUploads.remove(model.path); _cloudBusy = false; _transferStatus = null; });
    }
  }

  Future<void> _downloadCloudModel(CloudModel model) async {
    if (_cloudBusy) return;
    setState(() { _cloudBusy = true; _pendingDownloads.add(model.key); });
    try {
      final safeName = model.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final target = File('${(await _vault()).path}/cloud_${DateTime.now().microsecondsSinceEpoch}_$safeName');
      await _cloud.downloadFile(model, target.path);
      final digest = await sha256.bind(target.openRead()).first;
      final record = ModelRecord(
        name: model.name,
        format: model.name.contains('.') ? model.name.split('.').last.toUpperCase() : 'UNKNOWN',
        sizeBytes: await target.length(),
        path: target.path,
        sha256: digest.toString(),
        addedAt: DateTime.now().toUtc().toIso8601String(),
      );
      if (!mounted) return;
      setState(() { _models = [..._models, record]; _pendingDownloads.remove(model.key); });
      await _save();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Downloaded ${model.name} to this device.')));
    } catch (e) {
      if (mounted) { setState(() => _pendingDownloads.remove(model.key)); ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cloud download failed: $e'), action: SnackBarAction(label: 'Retry', onPressed: () => _downloadCloudModel(model)))); }
    } finally {
      if (mounted) setState(() { _pendingDownloads.remove(model.key); _cloudBusy = false; });
    }
  }

  Future<void> _showVersions(CloudModel model) async {
    final versions = <CloudVersion>[];
    String? cursor, error;
    bool hasMore = false, loading = false, started = false;
    Future<void> load(StateSetter update, {bool more = false}) async {
      if (loading) return;
      update(() { loading = true; error = null; });
      try {
        final page = await _cloud.listVersionsPage(model.name, cursor: more ? cursor : null);
        update(() { if (!more) versions.clear(); versions.addAll(page.items); cursor = page.nextCursor; hasMore = page.hasMore; });
      } catch (e) { update(() => error = e.toString()); }
      finally { update(() => loading = false); }
    }
    await showModalBottomSheet<void>(
      context: context, isScrollControlled: true, showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(builder: (context, setSheetState) {
        if (!started) { started = true; Future.microtask(() => load(setSheetState)); }
        return SafeArea(child: SizedBox(height: MediaQuery.of(context).size.height * .68,
          child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${model.name} • ${versions.length} versions', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            if (error != null) Row(children: [Expanded(child: Text('Could not load versions: $error')), TextButton(onPressed: loading ? null : () => load(setSheetState, more: versions.isNotEmpty), child: const Text('Retry'))]),
            if (loading && versions.isEmpty) const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (versions.isEmpty && error == null) const Expanded(child: Center(child: Text('No versions found.')))
            else Expanded(child: ListView.builder(itemCount: versions.length, itemBuilder: (context, index) {
              final version = versions[index];
              return Card(child: ListTile(
                title: Text(version.createdAt, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${formatBytes(version.size)} • SHA-256 ${version.sha256.substring(0, 12)}…'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(tooltip: 'Download and verify this version', icon: const Icon(Icons.download_outlined), onPressed: _cloudBusy ? null : () {
                    Navigator.pop(sheetContext);
                    _downloadCloudModel(CloudModel(key: model.key, name: model.name, format: version.format, size: version.size, sha256: version.sha256, uploadedAt: version.createdAt, versionCount: model.versionCount, latestVersionId: version.id));
                  }),
                  IconButton(tooltip: 'Delete this version', icon: const Icon(Icons.delete_outline), onPressed: () { Navigator.pop(sheetContext); _deleteCloudVersion(model, version); }),
                ]),
              ));
            })),
            if (hasMore || loading) Center(child: loading ? const Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator()) : OutlinedButton.icon(onPressed: () => load(setSheetState, more: true), icon: const Icon(Icons.expand_more), label: const Text('Load more'))),
          ]))));
      }),
    );
  }

  Future<void> _deleteCloudVersion(CloudModel model, CloudVersion version) async {
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Delete this version?'),
      content: Text('Delete only the selected version of ${model.name}? Other versions will remain.'),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete version'))],
    ));
    if (ok != true || !mounted) return;
    setState(() => _cloudBusy = true);
    try {
      await _cloud.deleteVersion(model.name, version.id);
      await _refreshCloud(showErrors: false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cloud version deleted.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Version delete failed: $e')));
    } finally { if (mounted) setState(() => _cloudBusy = false); }
  }

  Future<void> _deleteCloudModel(CloudModel model) async {
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Delete cloud model?'),
      content: Text('Permanently delete ${model.name} from your Redmi server?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
      ],
    ));
    if (ok != true || !mounted) return;
    setState(() => _cloudBusy = true);
    try {
      await _cloud.deleteModel(model.key);
      await _refreshCloud(showErrors: false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cloud model and its versions deleted.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cloud delete failed: $e')));
    } finally { if (mounted) setState(() => _cloudBusy = false); }
  }

  Future<Directory> _vault() async {
    final root = await getApplicationDocumentsDirectory();
    final dir = Directory('${root.path}/model_vault');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(_models.map((m) => m.toJson()).toList()));
  }

  Future<void> _loadModels() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      final rows = raw == null ? <dynamic>[] : jsonDecode(raw) as List<dynamic>;
      final valid = rows.map((e) => ModelRecord.fromJson(e as Map<String,dynamic>))
        .where((m) => File(m.path).existsSync()).toList();
      if (!mounted) return;
      setState(() { _models = valid; _loading = false; });
      if (valid.length != rows.length) await _save();
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = 'Could not load model library: $e'; });
    }
  }

  Future<void> _importModel() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: _extensions, withData: false,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.single;
      if (picked.path == null) throw Exception('Selected file is not accessible.');
      final source = File(picked.path!);
      if (!await source.exists()) throw Exception('Selected file no longer exists.');
      final safeName = picked.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final target = File('${(await _vault()).path}/${DateTime.now().microsecondsSinceEpoch}_$safeName');
      await source.copy(target.path);
      final digest = await sha256.bind(target.openRead()).first;
      final record = ModelRecord(
        name: picked.name, format: (picked.extension ?? 'unknown').toUpperCase(),
        sizeBytes: await target.length(), path: target.path, sha256: digest.toString(),
        addedAt: DateTime.now().toUtc().toIso8601String(),
      );
      if (!mounted) return;
      setState(() => _models = [..._models, record]);
      await _save();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Imported ${record.name} • ${formatBytes(record.sizeBytes)}')),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Import failed: $e');
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Import failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(ModelRecord model) async {
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Remove model?'),
      content: Text('Delete ${model.name} and its stored copy from this device?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
      ],
    ));
    if (ok != true) return;
    try {
      final file = File(model.path);
      if (await file.exists()) await file.delete();
      if (!mounted) return;
      setState(() => _models.removeWhere((m) => m.path == model.path));
      await _save();
    } catch (e) {      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Remove failed: $e')));
    }
  }

  void _details(ModelRecord m) => showModalBottomSheet<void>(
    context: context, isScrollControlled: true, showDragHandle: true,
    builder: (c) => SafeArea(child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(m.name, style: Theme.of(c).textTheme.titleLarge),
        const SizedBox(height: 12),
        _detail('Format', m.format), _detail('Size', formatBytes(m.sizeBytes)), _detail('Added', m.addedAt),
        const SizedBox(height: 8), const Text('SHA-256', style: TextStyle(fontWeight: FontWeight.bold)),
        SelectableText(m.sha256), const SizedBox(height: 8),
        const Text('Private app path', style: TextStyle(fontWeight: FontWeight.bold)),
        SelectableText(m.path), const SizedBox(height: 12),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          onPressed: () { Navigator.pop(c); _remove(m); },
          icon: const Icon(Icons.delete_outline), label: const Text('Remove stored copy'),
        )),
      ]),
    )),
  );

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 76, child: Text(label, style: TextStyle(color: Colors.white.withValues(alpha: .65)))),
      Expanded(child: Text(value)),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final pages = [_overview(), _library(), _cloudPage(), _githubPage(), _workers(), _settings()];
    const primaryTabs = [0, 1, 2, 3, 4];
    final selectedPrimaryIndex = primaryTabs.indexOf(_tab);
    return Scaffold(
      appBar: AppBar(
        leading: Semantics(
          button: true,
          label: 'Open navigation menu',
          child: PopupMenuButton<int>(
            tooltip: 'Open navigation menu',
            icon: const Icon(Icons.menu),
            onSelected: (destination) => setState(() => _tab = destination),
            itemBuilder: (context) => const [
              PopupMenuItem<int>(
                value: 3,
                child: Row(children: [
                  Icon(Icons.code_outlined),
                  SizedBox(width: 12),
                  Text('GitHub Connector'),
                ]),
              ),
              PopupMenuItem<int>(
                value: 5,
                child: Row(children: [
                  Icon(Icons.settings_outlined),
                  SizedBox(width: 12),
                  Text('Settings'),
                ]),
              ),
            ],
          ),
        ),
        title: const Row(children: [
          Icon(Icons.cloud_outlined, color: Color(0xFF48C7B5)), SizedBox(width: 10),
          Text('AM Model Cloud', style: TextStyle(fontWeight: FontWeight.w700)),
        ]),
      ),
      body: SafeArea(child: pages[_tab]),
      floatingActionButton: _tab == 1 ? FloatingActionButton.extended(
        onPressed: _busy ? null : _importModel,
        icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.file_upload_outlined),
        label: Text(_busy ? 'Importing…' : 'Import model file'),
      ) : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: selectedPrimaryIndex,
        onDestinationSelected: (index) => setState(() => _tab = primaryTabs[index]),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'Models'),
          NavigationDestination(icon: Icon(Icons.cloud_queue_outlined), selectedIcon: Icon(Icons.cloud), label: 'Cloud'),
          NavigationDestination(icon: Icon(Icons.code_outlined), selectedIcon: Icon(Icons.code), label: 'GitHub'),
          NavigationDestination(icon: Icon(Icons.memory_outlined), selectedIcon: Icon(Icons.memory), label: 'Workers'),
        ],
      ),
    );
  }

  Widget _overview() {
    final bytes = _models.fold<int>(0, (sum, m) => sum + m.sizeBytes);
    return ListView(padding: const EdgeInsets.all(18), children: [
      const Text('Your AI workspace', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
      const SizedBox(height: 6), Text('Manage model assets and connected compute.', style: TextStyle(color: Colors.white.withValues(alpha: .65))),
      const SizedBox(height: 20),
      Row(children: [
        Expanded(child: _metric('Models', '${_models.length}', Icons.layers_outlined)),
        const SizedBox(width: 12), Expanded(child: _metric('GPU workers', '0', Icons.memory)),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: _metric('On-device storage', formatBytes(bytes), Icons.storage)),
        const SizedBox(width: 12), Expanded(child: _metric('Running jobs', '0', Icons.bolt)),
      ]),
      const SizedBox(height: 22),
      _card(Icons.sd_storage_outlined, 'Local model vault', 'Imported files are copied into app-private storage. Metadata persists across restarts.', trailing: const Chip(label: Text('On device'))),
      const SizedBox(height: 12),
      _card(Icons.fingerprint, 'Integrity checks', 'SHA-256 checksum is calculated for every imported model file.'),
      const SizedBox(height: 12),
      _card(Icons.cloud_outlined, 'Self-hosted server', 'Connect your Redmi Termux server for model storage and version history. This does not provide GPU compute.'),
      if (_error != null) ...[const SizedBox(height: 12), _card(Icons.error_outline, 'Notice', _error!)],
    ]);
  }

  Widget _library() => ListView(padding: const EdgeInsets.all(18), children: [
    const Text('Model library', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
    const SizedBox(height: 6), Text('Import and manage model files stored on this device.', style: TextStyle(color: Colors.white.withValues(alpha: .65))),
    const SizedBox(height: 18),
    if (_loading) const Center(child: Padding(padding: EdgeInsets.all(28), child: CircularProgressIndicator()))
    else if (_models.isEmpty) _card(Icons.folder_open_outlined, 'No models stored yet', 'Tap Import model file to select a GGUF, ONNX, Safetensors, TFLite or supported model file.')
    else ..._models.map((m) => Card(child: ListTile(
      onTap: () => _details(m), leading: const CircleAvatar(child: Icon(Icons.model_training_outlined)),
      title: Text(m.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${m.format} • ${formatBytes(m.sizeBytes)}'),
      trailing: _pendingUploads.contains(m.path) ? const SizedBox(width: 24,height: 24,child: CircularProgressIndicator(strokeWidth: 2)) : IconButton(
        tooltip: _cloudConfigured ? 'Upload to Redmi server' : 'Configure your self-hosted server in Settings',
        onPressed: _cloudConfigured && !_cloudBusy ? () => _uploadModel(m) : null,
        icon: const Icon(Icons.cloud_upload_outlined),
      ),
    ))),
    if (_models.length > _localVisibleCount) Center(child: OutlinedButton.icon(onPressed: () => setState(() => _localVisibleCount += 26), icon: const Icon(Icons.expand_more), label: const Text('Load more'))),
    const SizedBox(height: 10),
    Text('Files are stored privately inside this app. Uninstalling the app or clearing its data can delete these copies. This is not cloud backup.',
      style: TextStyle(color: Colors.white.withValues(alpha: .58), fontSize: 12)),
  ]);


  Widget _cloudPage() => ListView(padding: const EdgeInsets.all(18), children: [
    const Text('Self-hosted storage', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
    const SizedBox(height: 6),
    Text('Model files stored on your own Redmi device through Termux.', style: TextStyle(color: Colors.white.withValues(alpha: .65))),
    const SizedBox(height: 16),
    _card(
      Icons.cloud_done_outlined,
      _cloudConfigured ? 'Redmi server configured' : 'Redmi server not configured',
      _cloudConfigured
        ? 'Your app is connected to your own Redmi Termux storage server.'
        : 'Start server.py in Termux, then add its URL and access token in Settings.',
      trailing: _cloudConfigured ? const Chip(label: Text('Connected')) : const Chip(label: Text('Setup needed')),
    ),
    const SizedBox(height: 12),
    if (_transferStatus != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_transferStatus!, style: const TextStyle(color: Color(0xFF48C7B5)))),
    if (_cloudLoading && _cloudModels.isNotEmpty) const LinearProgressIndicator(),
    Row(children: [
      Expanded(child: Text('${_cloudModels.length} models shown', style: const TextStyle(fontWeight: FontWeight.w600))),
      IconButton(onPressed: _cloudConfigured && !_cloudLoading ? _refreshCloud : null, icon: const Icon(Icons.refresh), tooltip: 'Refresh cloud list'),
    ]),
    if (!_cloudConfigured)
      _card(Icons.info_outline, 'Connect your storage', 'Open Settings → Self-hosted server to enter the Server URL and app access token.')
    else if (_cloudLoading && _cloudModels.isEmpty)
      const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
    else if (_cloudModels.isEmpty)
      _card(Icons.cloud_upload_outlined, 'No server models yet', 'Open Models and tap the server upload icon beside a locally stored model.')
    else
      ..._cloudModels.map((model) => Card(child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.cloud_outlined)),
        title: Text(model.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text('${formatBytes(model.size)} • ${model.versionCount} version(s) • ${model.uploadedAt}'),
        trailing: _pendingDownloads.contains(model.key) ? const SizedBox(width: 24,height: 24,child: CircularProgressIndicator(strokeWidth: 2)) : PopupMenuButton<String>(
          onSelected: (action) {
            if (action == 'download') _downloadCloudModel(model);
            if (action == 'versions') _showVersions(model);
            if (action == 'delete') _deleteCloudModel(model);
          },
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'download', child: Text('Download latest version')),
            PopupMenuItem(value: 'versions', child: Text('Version history')),
            PopupMenuItem(value: 'delete', child: Text('Delete all versions')),
          ],
        ),
      ))),
    if (_cloudHasMore || _cloudLoadingMore) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Center(child: _cloudLoadingMore ? const CircularProgressIndicator() : OutlinedButton.icon(onPressed: _loadMoreCloud, icon: const Icon(Icons.expand_more), label: const Text('Load more')))),
    const SizedBox(height: 14),
    Text('Storage is limited by the free space available on your Redmi. Keep backups of important models.',
      style: TextStyle(color: Colors.white.withValues(alpha: .58), fontSize: 12)),
  ]);

  Widget _githubPage() => ListView(padding: const EdgeInsets.all(18), children: [
    const Text('GitHub connector', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
    const SizedBox(height: 6),
    Text('Browse a repository and import supported model files into your local vault.',
      style: TextStyle(color: Colors.white.withValues(alpha: .65))),
    const SizedBox(height: 16),
    Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(controller: _githubRepoController, keyboardType: TextInputType.url,
          decoration: const InputDecoration(labelText: 'GitHub repository', hintText: 'owner/repository', border: OutlineInputBorder())),
        const SizedBox(height: 10),
        TextField(controller: _githubTokenController, obscureText: true,
          decoration: const InputDecoration(labelText: 'Fine-grained Personal Access Token (optional for public repos)',
            helperText: 'Use repository Contents: Read-only for private repository browsing.', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, child: FilledButton.icon(
          onPressed: _githubBusy ? null : () => _connectGitHub(),
          icon: _githubBusy ? const SizedBox(width: 16,height: 16,child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.link),
          label: Text(_githubBusy ? 'Connecting…' : 'Connect repository'))),
        const SizedBox(height: 8),
        Text(_githubStatus, style: TextStyle(color: Colors.white.withValues(alpha: .72))),
        if (_githubConnected) Align(alignment: Alignment.centerRight, child: TextButton(
          onPressed: _disconnectGitHub, child: const Text('Disconnect GitHub'))),
      ]))),
    if (_githubConnected) ...[
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: Text(_githubPath.isEmpty ? 'Repository root' : _githubPath,
          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
        IconButton(tooltip: 'Refresh repository', onPressed: _githubBusy ? null : () => _loadGitHubContents(path: _githubPath),
          icon: const Icon(Icons.refresh)),
        if (_githubPath.isNotEmpty) IconButton(tooltip: 'Parent folder',
          onPressed: _githubBusy ? null : () {
            final parts = _githubPath.split('/')..removeLast();
            _loadGitHubContents(path: parts.join('/'));
          }, icon: const Icon(Icons.arrow_upward)),
      ]),
      if (_githubBusy) const LinearProgressIndicator(),
      if (_githubItems.isEmpty && !_githubBusy)
        _card(Icons.folder_open, 'No files in this folder', 'Choose another folder or refresh the repository.'),
      ..._githubItems.map((item) => Card(child: ListTile(
        leading: Icon(item.type == 'dir' ? Icons.folder_outlined : Icons.insert_drive_file_outlined,
          color: const Color(0xFF48C7B5)),
        title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(item.type == 'dir' ? 'Folder' : '${formatBytes(item.size)} • ${item.name.contains('.') ? item.name.split('.').last.toUpperCase() : 'FILE'}'),
        onTap: item.type == 'dir' ? () => _loadGitHubContents(path: item.path) : null,
        trailing: item.type == 'file' ? (_pendingImports.contains(item.path) ? const SizedBox(width: 24,height: 24,child: CircularProgressIndicator(strokeWidth: 2)) : IconButton(
          tooltip: 'Import model into this device',
          onPressed: _githubBusy ? null : () => _importGitHubFile(item),
          icon: const Icon(Icons.download_for_offline_outlined))) : const Icon(Icons.chevron_right),
      ))),
      if (_githubHasMore || _githubLoadingMore) Center(child: _githubLoadingMore ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()) : OutlinedButton.icon(onPressed: _loadMoreGitHubContents, icon: const Icon(Icons.expand_more), label: const Text('Load more'))),
      const SizedBox(height: 10),
      Text("GitHub's Contents API returns up to 1,000 entries per folder without page parameters; this screen displays them 26 at a time. Files are limited to 100 MB. For larger directories or model weights, use a repository tree/release workflow or your Redmi self-hosted server.",
        style: TextStyle(color: Colors.white.withValues(alpha: .58), fontSize: 12)),
    ],
  ]);

  Widget _cloudSettings() => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.cloud_outlined, color: Color(0xFF48C7B5)),
          SizedBox(width: 10),
          Text('Self-hosted server', style: TextStyle(fontWeight: FontWeight.w700)),        ]),
        const SizedBox(height: 8),
        Text('Enter the URL of the Python server running in Termux and its private access token. The token is stored using Android secure storage.',
          style: TextStyle(color: Colors.white.withValues(alpha: .65), fontSize: 12)),
        const SizedBox(height: 12),
        TextField(
          controller: _workerUrlController,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(labelText: 'Server URL', hintText: 'http://127.0.0.1:8765', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _cloudTokenController,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'App access token', hintText: 'Token printed by server.py', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, child: FilledButton.icon(
          onPressed: _cloudBusy ? null : _saveCloudConfig,
          icon: _cloudBusy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.link),
          label: Text(_cloudBusy ? 'Connecting…' : 'Save and test connection'),
        )),
        if (_cloudConfigured)
          Align(alignment: Alignment.centerRight, child: TextButton(
            onPressed: () async {
              await _cloud.clearConfig();
              if (mounted) setState(() {
                _cloudConfigured = false;
                _cloudModels = [];
                _workerUrlController.clear();
                _cloudTokenController.clear();
              });
            },
            child: const Text('Disconnect server'),
          )),
      ]),
    ),
  );

  Future<void> _scanDeviceVulkan() async {
    setState(() { _workerChecking = true; _workerStatus = 'Inspecting Android Vulkan capabilities…'; });
    try {
      final info = await _vulkan.inspectDevice();
      if (mounted) setState(() {
        _deviceVulkanInfo = info;
        _workerStatus = info['interpretation']?.toString() ?? 'Device Vulkan scan completed.';
      });
    } catch (e) {
      if (mounted) setState(() => _workerStatus = 'Device Vulkan scan failed: $e');
    } finally { if (mounted) setState(() => _workerChecking = false); }
  }

  Future<void> _checkWorkerEndpoint() async {
    if (!_cloud.isConfigured || _workerChecking) {
      if (mounted) setState(() => _workerStatus = 'Configure the Redmi storage server in Settings before checking its connection.');
      return;
    }
    setState(() { _workerChecking = true; _workerStatus = 'Checking server and Vulkan runtime…'; });
    try {
      final deviceInfo = await _vulkan.inspectDevice();
      await _cloud.testConnection();
      final diagnostics = await _cloud.getSystemStatus();
      final runtime = await _cloud.getComputeStatus();
      if (mounted) setState(() {
        _deviceVulkanInfo = deviceInfo;
        _serverSystemStatus = diagnostics;
        _computeRuntimeInfo = runtime;
        _workerStatus = runtime['vulkanDeviceDetected'] == true
          ? 'Vulkan device detected by llama.cpp. Start a GGUF model and run the inference test to verify actual GPU inference.'
          : 'Server connected, but no Vulkan device is reported by the llama.cpp runtime. GPU inference is not verified.';
      });
    } catch (e) {
      if (mounted) setState(() => _workerStatus = 'Diagnostics failed: $e');
    } finally { if (mounted) setState(() => _workerChecking = false); }
  }

  Future<void> _startComputeWorker() async {
    if (!_cloud.isConfigured || _computeBusy || (_computeModelName ?? '').isEmpty) return;
    if (_computeRuntimeInfo?['vulkanDeviceDetected'] != true) {
      if (mounted) setState(() => _workerStatus = 'Refresh hardware + server diagnostics first. Start is enabled only when llama.cpp reports a Vulkan device.');
      return;
    }
    setState(() { _computeBusy = true; _computeAnswer = ''; _workerStatus = 'Starting Vulkan model worker…'; });
    try {
      final result = await _cloud.startCompute(_computeModelName!, onStatus: (status) { if (mounted) setState(() => _workerStatus = 'Background job: $status…'); });
      final status = await _cloud.getComputeStatus();
      if (status['processRunning'] != true) {
        throw Exception('The start job completed, but the server does not report a running model process.');
      }
      if (mounted) setState(() {
        _computeRuntimeInfo = status;
        _workerStatus = 'Model server started on ${result['device']}. Run inference to verify generation; GPU offload must be confirmed separately.';
      });
    } catch (e) {
      if (mounted) setState(() => _workerStatus = 'Could not start Vulkan worker: $e');
      try {
        final status = await _cloud.getComputeStatus();
        if (mounted) setState(() => _computeRuntimeInfo = status);
      } catch (_) {}
    } finally { if (mounted) setState(() => _computeBusy = false); }
  }

  Future<void> _retryComputeJob() async {
    if (_computeBusy || _cloud.lastFailedJobId == null) return;
    setState(() { _computeBusy = true; _workerStatus = 'Retrying the failed background job…'; });
    try {
      final result = await _cloud.retryLastFailedJob();
      final status = await _cloud.getComputeStatus();
      if (mounted) setState(() { _computeRuntimeInfo = status; if (result['answer'] != null) _computeAnswer = result['answer'].toString(); _workerStatus = 'Background job completed successfully.'; });
    } catch (e) { if (mounted) setState(() => _workerStatus = 'Retry failed: $e'); }
    finally { if (mounted) setState(() => _computeBusy = false); }
  }

  Future<void> _stopComputeWorker() async {
    if (!_cloud.isConfigured || _computeBusy || _computeRuntimeInfo?['processRunning'] != true) return;
    setState(() => _computeBusy = true);
    try {
      await _cloud.stopCompute();
      final status = await _cloud.getComputeStatus();
      if (mounted) setState(() { _computeRuntimeInfo = status; _workerStatus = 'Local compute worker stopped.'; });
    } catch (e) {
      if (mounted) setState(() => _workerStatus = 'Could not stop worker: $e');
    } finally { if (mounted) setState(() => _computeBusy = false); }
  }

  Future<void> _testGpuInference() async {
    if (!_cloud.isConfigured || _computeBusy || _computeRuntimeInfo?['processRunning'] != true) {
      if (mounted) setState(() => _workerStatus = 'Start a confirmed running model worker before testing inference.');
      return;
    }
    setState(() { _computeBusy = true; _computeAnswer = ''; _workerStatus = 'Running a real local inference request…'; });
    try {
      final result = await _cloud.runComputeInference(_computePromptController.text, onStatus: (status) { if (mounted) setState(() => _workerStatus = 'Inference job: $status…'); });
      final status = await _cloud.getComputeStatus();
      if (mounted) setState(() {
        _computeAnswer = result['answer']?.toString() ?? '';
        _computeRuntimeInfo = status;
        _workerStatus = 'Inference completed through ${result['device']}. The server recorded a successful generation request.';
      });
    } catch (e) {
      if (mounted) setState(() => _workerStatus = 'Inference test failed: $e');
    } finally { if (mounted) setState(() => _computeBusy = false); }
  }

  Widget _workers() {
    final ggufModels = _cloudModels.where((m) => m.name.toLowerCase().endsWith('.gguf') || m.format.toLowerCase() == 'gguf').toList();
    final device = _deviceVulkanInfo;
    final runtime = _computeRuntimeInfo;
    final backendReady = runtime?['vulkanDeviceDetected'] == true;
    final workerRunning = runtime?['processRunning'] == true;
    return ListView(padding: const EdgeInsets.all(18), children: [
      const Text('Compute workers', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      Text('Hardware capability, Vulkan backend and successful model inference are reported separately.',
        style: TextStyle(color: Colors.white.withValues(alpha: .65))),
      const SizedBox(height: 16),
      Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Android Vulkan hardware diagnostics', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text(device == null ? 'Scan this phone to read Android Vulkan hardware-level and compute declarations.'
          : '${device['manufacturer']} ${device['model']} • Vulkan ${device['vulkanVersion']} • Compute support: ${device['vulkanComputeSupported']}'),
        if (device != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(device['interpretation']?.toString() ?? '',
          style: TextStyle(color: Colors.white.withValues(alpha: .7), fontSize: 12))),
        const SizedBox(height: 10),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          onPressed: _workerChecking ? null : _scanDeviceVulkan,
          icon: const Icon(Icons.memory), label: const Text('Scan device Vulkan support'))),
      ]))),
      if (device != null && device['vulkanVersion']?.toString().startsWith('1.1') == true)
        _card(Icons.warning_amber_rounded, 'Vulkan compatibility warning',
          'This phone reports Vulkan 1.1. Current llama.cpp Termux Vulkan guidance specifies Vulkan 1.2 as the minimum. The official Vulkan worker may not run on this device; do not treat a CPU run as GPU acceleration.'),
      if (runtime != null) _card(Icons.developer_board, 'llama.cpp Vulkan backend',
        'Binary: ${runtime['binaryFound']} • Vulkan device: ${runtime['vulkanDeviceDetected']} • Running: ${runtime['processRunning']} • Inference verified: ${runtime['inferenceVerified']}'),
      if (runtime != null && (runtime['devices']?.toString().isNotEmpty ?? false))
        _card(Icons.memory, 'Detected compute devices', runtime['devices'].toString()),
      if (_serverSystemStatus != null) _card(Icons.storage, 'Redmi server storage',
        'Free: ${formatBytes(((_serverSystemStatus!['storage'] as Map<String,dynamic>)['freeBytes'] as num).toInt())} • Total: ${formatBytes(((_serverSystemStatus!['storage'] as Map<String,dynamic>)['totalBytes'] as num).toInt())}'),
      Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Self-hosted compute controls', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8), Text(_workerStatus),
        if (_cloud.lastFailedJobId != null) Padding(padding: const EdgeInsets.only(top: 8), child: SizedBox(width: double.infinity, child: OutlinedButton.icon(onPressed: _computeBusy ? null : _retryComputeJob, icon: const Icon(Icons.refresh), label: const Text('Retry failed background job')))),
        const SizedBox(height: 10),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          onPressed: _workerChecking ? null : _checkWorkerEndpoint,
          icon: const Icon(Icons.network_check), label: const Text('Refresh hardware + server diagnostics'))),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: ggufModels.any((m) => m.name == _computeModelName) ? _computeModelName : null,
          decoration: const InputDecoration(labelText: 'GGUF model stored on your Redmi server', border: OutlineInputBorder()),
          items: ggufModels.map((m) => DropdownMenuItem(value: m.name, child: Text(m.name, overflow: TextOverflow.ellipsis))).toList(),
          onChanged: _computeBusy ? null : (v) => setState(() => _computeModelName = v),
        ),
        if (ggufModels.isEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
          'Upload a .gguf model to your self-hosted server first. Only GGUF models are supported by this llama.cpp worker.',
          style: TextStyle(color: Colors.white.withValues(alpha: .65), fontSize: 12))),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: FilledButton.icon(
            onPressed: _computeBusy || _workerChecking || ggufModels.isEmpty || !backendReady || workerRunning ? null : _startComputeWorker,
            icon: const Icon(Icons.play_arrow), label: const Text('Start Vulkan worker'))),
          const SizedBox(width: 8),
          Expanded(child: OutlinedButton.icon(
            onPressed: _computeBusy || _workerChecking || !workerRunning ? null : _stopComputeWorker,
            icon: const Icon(Icons.stop), label: const Text('Stop worker'))),
        ]),
        const Divider(height: 24),
        const Text('Real inference verification', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        TextField(controller: _computePromptController, minLines: 2, maxLines: 4,
          decoration: const InputDecoration(labelText: 'Test prompt', border: OutlineInputBorder())),
        const SizedBox(height: 10),
        SizedBox(width: double.infinity, child: FilledButton.icon(
          onPressed: _computeBusy || _workerChecking || !workerRunning ? null : _testGpuInference,
          icon: _computeBusy ? const SizedBox(width: 16,height: 16,child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.bolt),
          label: Text(_computeBusy ? 'Working…' : 'Run actual inference test'))),
        if (_computeAnswer.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Container(
          width: double.infinity, padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFF142A2A), borderRadius: BorderRadius.circular(12)),
          child: Text(_computeAnswer))),
      ]))),
      _card(Icons.info_outline, 'Runtime requirement',
        'The Redmi Termux server must have a llama-server binary compiled with GGML_VULKAN enabled and a Vulkan device listed by that binary. Android reporting Vulkan support alone does not prove LLM inference is GPU accelerated.'),
    ]);
  }

  Widget _settings() => ListView(padding: const EdgeInsets.all(18), children: [
    const Text('Settings', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
    const SizedBox(height: 16),
    _card(Icons.phone_android, 'Storage location', 'App-private model_vault directory on this device. Android file picker grants access only to the files you select; broad all-files access is not required.'),
    _card(Icons.verified_user_outlined, 'App permissions',
      'Internet access is required for GitHub and your self-hosted server. Model import uses the Android system file picker. Notifications and microphone access are not requested unless a feature that needs them is added.'),
    _cloudSettings(),
    const SizedBox(height: 12),
    Card(child: ListTile(leading: const Icon(Icons.code, color: Color(0xFF48C7B5)), title: const Text('GitHub repository'),
      subtitle: const Text('Open the AM Model Cloud source repository.'), trailing: const Icon(Icons.open_in_new),
      onTap: () async {
        final uri = Uri.parse('https://github.com/mukadamayyan04-afk/AM-Model-Cloud');
        if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open GitHub.')));
        }
      })),
    const SizedBox(height: 12), _card(Icons.info_outline, 'About', 'AM Model Cloud • Version 0.3.3'),
  ]);

  Widget _metric(String label, String value, IconData icon) => Card(child: Padding(
    padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, color: const Color(0xFF48C7B5)), const SizedBox(height: 14),
      Text(value, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
      Text(label, style: TextStyle(color: Colors.white.withValues(alpha: .65))),
    ]),
  ));

  Widget _card(IconData icon, String title, String subtitle, {Widget? trailing}) => Card(child: ListTile(
    contentPadding: const EdgeInsets.all(16), leading: Icon(icon, color: const Color(0xFF48C7B5), size: 28),
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
    subtitle: Padding(padding: const EdgeInsets.only(top: 6), child: Text(subtitle)), trailing: trailing,
  ));
}