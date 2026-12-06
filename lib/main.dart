import 'package:flutter/material.dart';

void main() => runApp(const AMModelCloudApp());

class AMModelCloudApp extends StatelessWidget {
  const AMModelCloudApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AM Model Cloud',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF48C7B5),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0A1018),
        useMaterial3: true,
      ),
      home: const DashboardPage(),
    );
  }
}

class ModelRecord {
  ModelRecord({required this.name, required this.format, required this.size});
  final String name;
  final String format;
  final String size;
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  int _tab = 0;
  final List<ModelRecord> _models = [
    ModelRecord(name: 'Add your first model', format: 'GGUF / ONNX / Safetensors', size: '—'),
  ];

  Future<void> _addModel() async {
    final nameController = TextEditingController();
    final formatController = TextEditingController(text: 'GGUF');
    final result = await showDialog<ModelRecord>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Register model'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameController, decoration: const InputDecoration(labelText: 'Model name')),
            TextField(controller: formatController, decoration: const InputDecoration(labelText: 'Format')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final name = nameController.text.trim();
              if (name.isEmpty) return;
              Navigator.pop(context, ModelRecord(name: name, format: formatController.text.trim().isEmpty ? 'Unknown' : formatController.text.trim(), size: 'Not uploaded'));
            },
            child: const Text('Add model'),
          ),
        ],
      ),
    );
    nameController.dispose();
    formatController.dispose();
    if (result != null) {
      setState(() {
        _models.removeWhere((m) => m.name == 'Add your first model');
        _models.add(result);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _overview(),
      _modelLibrary(),
      _workers(),
      _settings(),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [
          Icon(Icons.cloud_outlined, color: Color(0xFF48C7B5)),
          SizedBox(width: 10),
          Text('AM Model Cloud', style: TextStyle(fontWeight: FontWeight.w700)),
        ]),
        actions: [
          IconButton(tooltip: 'Notifications', onPressed: () {}, icon: const Icon(Icons.notifications_none)),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(child: pages[_tab]),
      floatingActionButton: _tab == 1
          ? FloatingActionButton.extended(onPressed: _addModel, icon: const Icon(Icons.add), label: const Text('Register model'))
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (value) => setState(() => _tab = value),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'Models'),
          NavigationDestination(icon: Icon(Icons.memory_outlined), selectedIcon: Icon(Icons.memory), label: 'Workers'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
    );
  }

  Widget _overview() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      const Text('Your AI workspace', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      Text('Manage model assets and connected compute.', style: TextStyle(color: Colors.white.withValues(alpha: .65))),
      const SizedBox(height: 20),
      Row(children: [
        Expanded(child: _metric('Models', '${_models.length == 1 && _models.first.name.startsWith('Add your') ? 0 : _models.length}', Icons.layers_outlined)),
        const SizedBox(width: 12),
        Expanded(child: _metric('GPU workers', '0', Icons.memory)),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: _metric('Storage used', '0 MB', Icons.storage)),
        const SizedBox(width: 12),
        Expanded(child: _metric('Running jobs', '0', Icons.bolt)),
      ]),
      const SizedBox(height: 22),
      _sectionCard(
        icon: Icons.info_outline,
        title: 'Workspace status',
        subtitle: 'App foundation is ready. Connect a backend and register a GPU worker to enable cloud operations.',
        trailing: const Chip(label: Text('Setup required')),
      ),
      const SizedBox(height: 14),
      _sectionCard(icon: Icons.shield_outlined, title: 'Private by design', subtitle: 'Never store API keys or private model files in the source repository.'),
      const SizedBox(height: 14),
      _sectionCard(icon: Icons.rocket_launch_outlined, title: 'Next step', subtitle: 'Add model metadata, then connect secure object storage for real uploads and downloads.'),
    ],
  );

  Widget _modelLibrary() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      const Text('Model library', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      Text('Keep track of your model assets.', style: TextStyle(color: Colors.white.withValues(alpha: .65))),
      const SizedBox(height: 18),
      if (_models.length == 1 && _models.first.name.startsWith('Add your'))
        _sectionCard(icon: Icons.folder_open_outlined, title: 'No models registered', subtitle: 'Tap Register model to add a model record. File upload and cloud storage will be connected in a later stage.')
      else
        ..._models.map((m) => Card(
          child: ListTile(
            leading: const CircleAvatar(child: Icon(Icons.model_training_outlined)),
            title: Text(m.name),
            subtitle: Text('${m.format} • ${m.size}'),
            trailing: const Icon(Icons.chevron_right),
          ),
        )),
    ],
  );

  Widget _workers() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      const Text('GPU workers', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      Text('Connect compute you own or provision separately.', style: TextStyle(color: Colors.white.withValues(alpha: .65))),
      const SizedBox(height: 18),
      _sectionCard(icon: Icons.memory, title: 'No workers connected', subtitle: 'Worker registration, heartbeat, job queue and inference routing are not connected yet. This app does not include a hosted GPU.'),
    ],
  );

  Widget _settings() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      const Text('Settings', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
      const SizedBox(height: 16),
      _sectionCard(icon: Icons.account_circle_outlined, title: 'Account', subtitle: 'Authentication will be configured with the backend.'),
      const SizedBox(height: 12),
      _sectionCard(icon: Icons.hub_outlined, title: 'Storage provider', subtitle: 'No storage provider connected.'),
      const SizedBox(height: 12),
      _sectionCard(icon: Icons.code, title: 'GitHub', subtitle: 'Optional repository integration is not connected.'),
      const SizedBox(height: 12),
      _sectionCard(icon: Icons.info_outline, title: 'About', subtitle: 'AM Model Cloud • Version 0.1.0'),
    ],
  );

  Widget _metric(String label, String value, IconData icon) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: const Color(0xFF48C7B5)),
        const SizedBox(height: 14),
        Text(value, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
        Text(label, style: TextStyle(color: Colors.white.withValues(alpha: .65))),
      ]),
    ),
  );

  Widget _sectionCard({required IconData icon, required String title, required String subtitle, Widget? trailing}) => Card(
    child: ListTile(
      contentPadding: const EdgeInsets.all(16),
      leading: Icon(icon, color: const Color(0xFF48C7B5), size: 28),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Padding(padding: const EdgeInsets.only(top: 6), child: Text(subtitle)),
      trailing: trailing,
    ),
  );
}
