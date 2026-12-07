import 'dart:convert';

import 'package:path/path.dart' as p;

import 'fs.dart';
import 'note.dart';

final _posix = p.posix;

/// Una libreta: una carpeta dentro de la bóveda, con `_libreta.json` opcional.
class Notebook {
  Notebook(this.dir, this.name, this.color);

  /// Ruta relativa a la raíz.
  final String dir;
  final String name;

  /// Color de portada: 'fotocopia' | 'sangre' | 'negro'.
  final String color;

  bool get isInbox => dir == Vault.inbox;
}

/// La carpeta elegida por el usuario. El sincronizador externo (Drive, Syncthing…) la mantiene al día.
class Vault {
  Vault(this.fs);
  final Fs fs;

  static const inbox = '_bandeja';
  static const trash = '_papelera';

  Future<List<Notebook>> notebooks() async {
    if (!await fs.exists(inbox)) await fs.mkdir(inbox);
    final books = <Notebook>[];
    for (final e in await fs.list('')) {
      if (e.isDir && !_hidden(e.name)) books.add(await _readNotebook(e.name));
    }
    books.sort((a, b) {
      if (a.isInbox != b.isInbox) return a.isInbox ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return books;
  }

  Future<Notebook> inboxBook() async {
    if (!await fs.exists(inbox)) await fs.mkdir(inbox);
    return _readNotebook(inbox);
  }

  Future<Notebook> createNotebook(
    String name, {
    String color = 'fotocopia',
  }) async {
    final dir = _safeName(name);
    if (dir.isEmpty || await fs.exists(dir)) {
      throw StateError('La libreta "$name" ya existe');
    }
    await fs.mkdir(dir);
    await fs.write(
      _posix.join(dir, '_libreta.json'),
      jsonEncode({'nombre': name, 'color': color}),
    );
    return Notebook(dir, name, color);
  }

  Future<List<Note>> notes(Notebook book) async {
    final texts = await fs.readTexts(book.dir, '.md');
    final notes = [
      for (final e in texts.entries)
        Note.parse(_posix.join(book.dir, e.key), e.value),
    ];
    notes.sort(
      (a, b) => (b.editada ?? DateTime(0)).compareTo(a.editada ?? DateTime(0)),
    );
    return notes;
  }

  /// Nombre base libre en `dir` con la fecha y hora actuales: `2026-12-06-1432`, `…-2`, …
  Future<String> freeStamp(String dir) async {
    final now = DateTime.now();
    final stamp =
        '${now.year}-${_pad(now.month)}-${_pad(now.day)}-${_pad(now.hour)}${_pad(now.minute)}';
    var base = stamp;
    for (var i = 2; await fs.exists(_posix.join(dir, '$base.md')); i++) {
      base = '$stamp-$i';
    }
    return base;
  }

  Future<Note> createNote(
    Notebook book, {
    String tipo = 'texto',
    String? base,
    Map<String, String> meta = const {},
  }) async {
    base ??= await freeStamp(book.dir);
    final note = Note.create(_posix.join(book.dir, '$base.md'), tipo: tipo)
      ..meta.addAll(meta);
    await fs.write(note.path, note.serialize());
    return note;
  }

  Future<void> save(Note note) async {
    note.meta['editada'] = isoNow();
    await fs.write(note.path, note.serialize());
  }

  /// Nunca borra: mueve la nota (y su audio, si tiene) a `_papelera/`.
  /// Una copia en conflicto se va sola: su audio y sus trazos son los de la nota original.
  Future<void> trashNote(Note note) async {
    final dir = _posix.dirname(note.path);
    final base = _posix.basenameWithoutExtension(note.path);
    final original = conflictOf(note.path);
    final isCopy = original != null && await fs.exists(original);
    await _toTrash(dir, [
      _posix.basename(note.path),
      if (!isCopy) ...[
        ?note.meta['audio'],
        if (note.tipo == 'mano') ...['$base.ink.json', '$base.svg'],
      ],
    ]);
  }

  /// Copias que crea el sincronizador cuando dos dispositivos editan la misma nota:
  /// Syncthing (`x.sync-conflict-20261206-143200-ABCDEFG`), Drive/OneDrive (`x (1)`),
  /// Dropbox/Nextcloud (`x (conflicted copy …)`, `x (copia en conflicto …)`), rclone bisync (`x.conflict1`).
  static final _conflicto = RegExp(
    r'^(.+?)(?:\.sync-conflict-\d{8}-\d{6}-\w+| \(\d+\)| \([^)]*conflict[^)]*\)|\.conflict\d+)$',
    caseSensitive: false,
  );

  /// Si `path` tiene nombre de copia en conflicto, la ruta de la nota original; si no, null.
  static String? conflictOf(String path) {
    final m = _conflicto.firstMatch(_posix.basenameWithoutExtension(path));
    return m == null ? null : _posix.join(_posix.dirname(path), '${m[1]}.md');
  }

  /// Resuelve un conflicto quedándose con la copia: la original va a la papelera y la copia toma su nombre.
  Future<void> keepConflict(Note copy) async {
    final original = conflictOf(copy.path)!;
    await _toTrash(_posix.dirname(original), [_posix.basename(original)]);
    await fs.move(copy.path, original);
  }

  Future<void> _toTrash(String dir, List<String> files) async {
    if (!await fs.exists(trash)) await fs.mkdir(trash);
    for (final name in files) {
      final from = _posix.join(dir, name);
      if (!await fs.exists(from)) continue;
      var dest = _posix.join(trash, name);
      for (var i = 2; await fs.exists(dest); i++) {
        dest = _posix.join(
          trash,
          '${_posix.basenameWithoutExtension(name)}-$i${_posix.extension(name)}',
        );
      }
      await fs.move(from, dest);
    }
  }

  Future<Notebook> _readNotebook(String dir) async {
    var name = dir == inbox ? 'Bandeja' : dir;
    var color = dir == inbox ? 'sangre' : 'fotocopia';
    final meta = _posix.join(dir, '_libreta.json');
    if (await fs.exists(meta)) {
      try {
        final j = jsonDecode(await fs.read(meta)) as Map<String, dynamic>;
        name = (j['nombre'] as String?) ?? name;
        color = (j['color'] as String?) ?? color;
      } on FormatException {
        // JSON dañado (p. ej. a medio sincronizar): se usan los valores por defecto.
      }
    }
    return Notebook(dir, name, color);
  }

  static bool _hidden(String name) => name.startsWith('.') || name == trash;
  static String _safeName(String s) =>
      s.trim().replaceAll(RegExp(r'[/\\:*?"<>|]'), '-');
  static String _pad(int n) => n.toString().padLeft(2, '0');
}
