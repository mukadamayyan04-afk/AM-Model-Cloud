import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  @override
  void initState() { super.initState(); _loadModels(); }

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
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Remove failed: $e')));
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
    final pages = [_overview(), _library(), _workers(), _settings()];
    return Scaffold(
      appBar: AppBar(title: const Row(children: [
        Icon(Icons.cloud_outlined, color: Color(0xFF48C7B5)), SizedBox(width: 10),
        Text('AM Model Cloud', style: TextStyle(fontWeight: FontWeight.w700)),
      ])),
      body: SafeArea(child: pages[_tab]),
      floatingActionButton: _tab == 1 ? FloatingActionButton.extended(
        onPressed: _busy ? null : _importModel,
        icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.file_upload_outlined),
        label: Text(_busy ? 'Importing…' : 'Import model file'),
      ) : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab, onDestinationSelected: (v) => setState(() => _tab = v),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'Models'),
          NavigationDestination(icon: Icon(Icons.memory_outlined), selectedIcon: Icon(Icons.memory), label: 'Workers'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Settings'),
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
      _card(Icons.cloud_outlined, 'Cloud and GPU status', 'Cloud sync and hosted GPU compute are not connected. Files remain on this device.'),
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
      subtitle: Text('${m.format} • ${formatBytes(m.sizeBytes)}'), trailing: const Icon(Icons.chevron_right),
    ))),
    const SizedBox(height: 10),
    Text('Files are stored privately inside this app. Uninstalling the app or clearing its data can delete these copies. This is not cloud backup.',
      style: TextStyle(color: Colors.white.withValues(alpha: .58), fontSize: 12)),
  ]);

  Widget _workers() => ListView(padding: const EdgeInsets.all(18), children: [
    const Text('GPU workers', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
    const SizedBox(height: 6), Text('Connect compute you own or provision separately.', style: TextStyle(color: Colors.white.withValues(alpha: .65))),
    const SizedBox(height: 18),
    _card(Icons.memory, 'No workers connected', 'Worker registration, heartbeat, job queue and inference routing are not connected. This app does not include a hosted GPU.'),
  ]);

  Widget _settings() => ListView(padding: const EdgeInsets.all(18), children: [
    const Text('Settings', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
    const SizedBox(height: 16),
    _card(Icons.phone_android, 'Storage location', 'App-private model_vault directory on this device.'),
    const SizedBox(height: 12), _card(Icons.hub_outlined, 'Cloud storage', 'Not connected. A storage backend and account are required for cloud sync.'),
    const SizedBox(height: 12), _card(Icons.code, 'GitHub', 'Repository integration is not connected.'),
    const SizedBox(height: 12), _card(Icons.info_outline, 'About', 'AM Model Cloud • Version 0.2.0'),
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
