import 'dart:math';

/// Una nota: un archivo .md con frontmatter YAML plano.
class Note {
  Note({required this.path, required this.meta, required this.body});

  /// Ruta del archivo .md relativa a la carpeta de Chispa, con `/`.
  final String path;

  /// Frontmatter: id, creada, editada, tipo, audio, transcripcion…
  final Map<String, String> meta;
  String body;

  String get id => meta['id'] ?? path;
  String get tipo => meta['tipo'] ?? 'texto';

  /// Lo que se busca: título y cuerpo.
  String get searchText => '${meta['titulo'] ?? ''}\n$body';

  /// En hora local: el texto trae zona (-06:00) y tryParse lo convertiría a UTC (después de las 18:00 sería mañana).
  /// Última edición; si falta (nota escrita con otra app), la de creación.
  DateTime? get editada =>
      DateTime.tryParse(meta['editada'] ?? meta['creada'] ?? '')?.toLocal();

  /// Título: `titulo:` del frontmatter si el usuario lo escribió; si no, el primer `# encabezado`,
  /// la primera línea o el nombre del archivo.
  String get title {
    final t = meta['titulo']?.trim() ?? '';
    return t.isNotEmpty ? t : autoTitle;
  }

  /// El título que tendría sin `titulo:` (se muestra como sugerencia en el campo).
  String get autoTitle {
    for (final line in body.split('\n')) {
      final t = line.trim();
      // Se saltan las imágenes (la vista de una nota a mano).
      if (t.isEmpty || t.startsWith('![')) {
        continue;
      }
      return t.startsWith('#') ? t.replaceFirst(RegExp(r'^#+\s*'), '') : t;
    }
    return path.split(RegExp(r'[/\\]')).last.replaceAll('.md', '');
  }

  /// Une una transcripción nueva con lo que ya hay: nunca borra texto escrito a mano.
  static String mergeTranscript(String body, String text) {
    final b = body.trim(), t = text.trim();
    if (b.isEmpty || b == '#') return t;
    if (t.isEmpty || b.contains(t)) return body;
    return '${body.trimRight()}\n\n$t';
  }

  static Note create(String path, {String tipo = 'texto', String body = ''}) {
    final now = isoNow();
    return Note(
      path: path,
      meta: {'id': newId(), 'creada': now, 'editada': now, 'tipo': tipo},
      body: body,
    );
  }

  static Note parse(String path, String text) {
    final meta = <String, String>{};
    var body = text;
    final m = RegExp(r'^---\r?\n([\s\S]*?)\r?\n---\r?\n?').firstMatch(text);
    if (m != null) {
      // shortcut: solo YAML plano `clave: valor`; usar package:yaml si el frontmatter crece (listas, etiquetas).
      for (final line in m.group(1)!.split('\n')) {
        final i = line.indexOf(':');
        if (i <= 0) continue;
        var v = line.substring(i + 1).trim();
        if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
          v = v.substring(1, v.length - 1).replaceAll(r'\"', '"');
        }
        meta[line.substring(0, i).trim()] = v;
      }
      body = text.substring(m.end);
    }
    return Note(path: path, meta: meta, body: body);
  }

  String serialize() {
    final b = StringBuffer('---\n');
    meta.forEach((k, v) {
      // Comillas solo donde YAML las exige: ': ', ' #', o al inicio caracteres especiales.
      final needsQuotes =
          v.contains(': ') ||
          v.contains(' #') ||
          v.endsWith(':') ||
          v.startsWith(RegExp(r'''[#"'&*!|>%@`{}\[\],-]''')) ||
          v != v.trim();
      b.writeln('$k: ${needsQuotes ? '"${v.replaceAll('"', r'\"')}"' : v}');
    });
    b.write('---\n');
    b.write(body);
    return b.toString();
  }
}

/// Fecha local en ISO 8601 con zona horaria, p. ej. 2026-12-06T14:32:00-06:00.
String isoNow([DateTime? t]) {
  final d = t ?? DateTime.now();
  final off = d.timeZoneOffset;
  final sign = off.isNegative ? '-' : '+';
  final h = off.inHours.abs().toString().padLeft(2, '0');
  final m = (off.inMinutes.abs() % 60).toString().padLeft(2, '0');
  return '${d.toIso8601String().substring(0, 19)}$sign$h:$m';
}

/// Id ordenable por tiempo: milisegundos en base 36 + aleatorio.
String newId() {
  final r = Random.secure();
  final rand = List.generate(8, (_) => r.nextInt(36).toRadixString(36)).join();
  return '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}$rand';
}
