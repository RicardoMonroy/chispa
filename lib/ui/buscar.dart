import 'package:material_ui/material_ui.dart';

import '../store/note.dart';
import '../store/vault.dart';
import '../theme.dart';

/// Búsqueda en todas las libretas. Devuelve (libreta, nota) elegida, o null.
class BuscarPage extends StatefulWidget {
  const BuscarPage({super.key, required this.vault});
  final Vault vault;

  @override
  State<BuscarPage> createState() => _BuscarPageState();
}

class _BuscarPageState extends State<BuscarPage> {
  List<(Notebook, Note)>? _todas;
  String _q = '';

  @override
  void initState() {
    super.initState();
    widget.vault.allNotes().then((t) {
      if (mounted) setState(() => _todas = t);
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = Vault.plain(_q.trim());
    final hits = q.isEmpty || _todas == null
        ? const <(Notebook, Note)>[]
        : [
            for (final r in _todas!)
              if (Vault.plain(r.$2.searchText).contains(q)) r,
          ];
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          autofocus: true,
          onChanged: (v) => setState(() => _q = v),
          decoration: const InputDecoration(
            hintText: 'Buscar en todas las libretas',
            border: InputBorder.none,
          ),
        ),
      ),
      body: _todas == null
          ? const Center(child: CircularProgressIndicator())
          : q.isEmpty
          ? const SizedBox.shrink()
          : hits.isEmpty
          ? Center(child: Text('Sin resultados', style: elite(size: 15)))
          : ListView.separated(
              itemCount: hits.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final (b, n) = hits[i];
                return ListTile(
                  title: Text(
                    n.title.isEmpty ? 'Sin título' : n.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${b.name.toUpperCase()} · ${_fragmento(n.body, q)}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: elite(),
                  ),
                  onTap: () => Navigator.pop(context, hits[i]),
                );
              },
            ),
    );
  }

  /// El texto alrededor de la coincidencia. `plain` cambia letra por letra, así que los índices coinciden.
  static String _fragmento(String body, String q) {
    final i = Vault.plain(body).indexOf(q);
    if (i < 0 || body.length != Vault.plain(body).length) return '';
    final ini = (i - 30).clamp(0, body.length);
    final fin = (i + q.length + 60).clamp(0, body.length);
    return '${ini > 0 ? '…' : ''}${body.substring(ini, fin).replaceAll('\n', ' ').trim()}';
  }
}
