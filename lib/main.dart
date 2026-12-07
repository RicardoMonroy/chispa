import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'store/fs.dart';
import 'store/vault.dart';
import 'theme.dart';
import 'ui/home.dart';

void main() {
  // Las fuentes van en assets/google_fonts: sin red y sin avisar a Google cada arranque.
  GoogleFonts.config.allowRuntimeFetching = false;
  runApp(const ChispaApp());
}

class ChispaApp extends StatefulWidget {
  const ChispaApp({super.key});

  @override
  State<ChispaApp> createState() => _ChispaAppState();
}

class _ChispaAppState extends State<ChispaApp> {
  static const _key = 'carpeta';
  String? _root;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) async {
      final saved = prefs.getString(_key);
      final ok =
          saved != null &&
          (Platform.isAndroid
              ? await SafFs.canAccess(saved)
              : Directory(saved).existsSync());
      setState(() {
        _root = ok ? saved : null;
        _loading = false;
      });
    });
  }

  /// Android: URI de árbol SAF (content://…). Escritorio: ruta normal.
  Fs _fs(String root) => Platform.isAndroid ? SafFs(root) : IoFs(root);

  Future<void> _pickFolder() async {
    final dir = Platform.isAndroid
        ? await SafFs.pickTree()
        // getDirectoryPath está deprecado por Android; en escritorio la ruta es lo que queremos.
        // ignore: deprecated_member_use
        : await FilePicker.getDirectoryPath(dialogTitle: 'Carpeta de Chispa');
    if (dir == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, dir);
    setState(() => _root = dir);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Chispa',
      debugShowCheckedModeBanner: false,
      theme: chispaTheme(),
      home: _loading
          ? const Scaffold()
          : _root == null
          ? _Welcome(onPick: _pickFolder)
          : Home(
              key: ValueKey(_root),
              vault: Vault(_fs(_root!)),
              onChangeFolder: _pickFolder,
            ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onPick});
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('CHISPA', style: anton(size: 72)),
                const SizedBox(height: 12),
                const Text(
                  'Elige la carpeta donde vivirán tus notas. Si está dentro de Drive, '
                  'Box o Syncthing, el sincronizador la lleva a tus otros dispositivos.',
                  style: TextStyle(fontSize: 16, height: 1.5),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: onPick,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Elegir carpeta'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
