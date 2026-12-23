import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../ink/stroke.dart';

import 'fs.dart';
import 'note.dart';

final _posix = p.posix;

/// Una libreta: una carpeta dentro de la bóveda, con `_libreta.json` opcional.
class Notebook {
  Notebook(this.dir, this.name, this.color, [this.cover]);

  /// Ruta relativa a la raíz.
  final String dir;
  final String name;

  /// Estilo de portada (ver `portadas` en lib/ui/portadas.dart): 'fotocopia', 'sangre', 'cromo'…
  final String color;

  /// Imagen de portada dentro de la carpeta (`portada-….jpg`), o null.
  final String? cover;

  bool get isInbox => dir == Vault.inbox;
}

/// La carpeta elegida por el usuario. El sincronizador externo (Drive, Syncthing…) la mantiene al día.
class Vault {
  Vault(this.fs);
  final Fs fs;

  static const inbox = '_bandeja';
  static const trash = '_papelera';

  /// Archivos que aparecen en la carpeta pero no se pudieron leer en la última pasada. Pasa cuando
  /// están solo en la nube y el sincronizador no los entrega.
  final ilegibles = <String>{};

  static bool _esMeta(String path) => _posix.basename(path) == '_libreta.json';

  /// `previas`: si `_libreta.json` no se puede leer, se conserva lo que ya se sabía de esa libreta.
  Future<List<Notebook>> notebooks({List<Notebook> previas = const []}) async {
    ilegibles.removeWhere(_esMeta);
    if (!await fs.exists(inbox)) await fs.mkdir(inbox);
    final books = <Notebook>[];
    for (final e in await fs.list('')) {
      if (!e.isDir || _hidden(e.name)) continue;
      final b = await _readNotebook(e.name);
      books.add(
        ilegibles.contains(_meta(b))
            ? previas.firstWhere((x) => x.dir == b.dir, orElse: () => b)
            : b,
      );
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

  /// Notas de la libreta y de sus subcarpetas (un nivel), de la más reciente a la más vieja.
  /// `previas`: una nota que ahora no se puede leer conserva la versión que ya se tenía.
  Future<List<Note>> notes(
    Notebook book, {
    List<Note> previas = const [],
  }) async {
    ilegibles.removeWhere((x) => !_esMeta(x) && _posix.isWithin(book.dir, x));
    final notes = [
      for (final dir in [book.dir, ...await subfolders(book)])
        ...await _notesIn(dir),
    ];
    notes.addAll(
      previas.where(
        (n) => _posix.isWithin(book.dir, n.path) && ilegibles.contains(n.path),
      ),
    );
    notes.sort(
      (a, b) => (b.editada ?? DateTime(0)).compareTo(a.editada ?? DateTime(0)),
    );
    return notes;
  }

  Future<List<Note>> _notesIn(String dir) async {
    await _inkConflicts(dir);
    final texts = await fs.readTexts(
      dir,
      '.md',
      ilegible: (name) => ilegibles.add(_posix.join(dir, name)),
    );
    return [
      for (final e in texts.entries)
        Note.parse(_posix.join(dir, e.key), e.value),
    ];
  }

  /// Subcarpetas (subproyectos) de una libreta, un solo nivel. Las que empiezan con `_` o `.` no cuentan.
  Future<List<String>> subfolders(Notebook book) async {
    final dirs = [
      for (final e in await fs.list(book.dir))
        if (e.isDir && !e.name.startsWith('.') && !e.name.startsWith('_'))
          _posix.join(book.dir, e.name),
    ];
    return dirs..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// Crea una subcarpeta con el nombre tal cual (sin caracteres prohibidos): se lee bien desde otras apps.
  Future<String> createSubfolder(Notebook book, String name) async {
    final n = _safeName(name);
    final dir = _posix.join(book.dir, n);
    if (n.isEmpty || n.startsWith('_') || n.startsWith('.')) {
      throw StateError('Nombre no válido: "$name"');
    }
    if (await fs.exists(dir)) throw StateError('La subcarpeta "$n" ya existe');
    await fs.mkdir(dir);
    return dir;
  }

  /// Renombra una subcarpeta; devuelve la ruta nueva.
  Future<String> renameSubfolder(String dir, String name) async {
    final n = _safeName(name);
    final to = _posix.join(_posix.dirname(dir), n);
    if (to == dir) return dir;
    if (n.isEmpty || n.startsWith('_') || n.startsWith('.')) {
      throw StateError('Nombre no válido: "$name"');
    }
    if (await fs.exists(to)) throw StateError('La subcarpeta "$n" ya existe');
    await fs.move(dir, to);
    return to;
  }

  /// La subcarpeta y sus notas se van juntas a `_papelera/`.
  Future<void> trashSubfolder(String dir) =>
      _toTrash(_posix.dirname(dir), [_posix.basename(dir)]);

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

  /// Nota nueva en la libreta, o en `dir` si es una de sus subcarpetas.
  Future<Note> createNote(
    Notebook book, {
    String tipo = 'texto',
    String? base,
    String? dir,
    Map<String, String> meta = const {},
  }) async {
    dir ??= book.dir;
    base ??= await freeStamp(dir);
    final note = Note.create(_posix.join(dir, '$base.md'), tipo: tipo)
      ..meta.addAll(meta);
    await fs.write(note.path, note.serialize());
    return note;
  }

  Future<void> save(Note note) async {
    note.meta['editada'] = isoNow();
    await fs.write(note.path, note.serialize());
  }

  /// Nunca borra: mueve la nota (y su audio, si tiene) a `_papelera/`.
  /// Una copia en conflicto se lleva solo lo suyo: el audio es el de la nota original.
  Future<void> trashNote(Note note) async {
    final dir = _posix.dirname(note.path);
    final base = _posix.basenameWithoutExtension(note.path);
    final original = conflictOf(note.path);
    final isCopy = original != null && await fs.exists(original);
    await _toTrash(dir, [
      _posix.basename(note.path),
      if (!isCopy) ?note.meta['audio'],
      // Los de la copia llevan su propio nombre: si no tiene trazos propios, no existen y se omiten.
      if (note.tipo == 'mano') ...['$base.ink.json', '$base.svg'],
      ...await _images(dir, base),
    ]);
  }

  /// Copias que crea el sincronizador cuando dos dispositivos editan la misma nota:
  /// Syncthing (`x.sync-conflict-20261206-143200-ABCDEFG`), Drive/OneDrive (`x (1)`),
  /// Dropbox/Nextcloud (`x (conflicted copy …)`, `x (copia en conflicto …)`), rclone bisync (`x.conflict1`).
  static const _marca =
      r'(?:\.sync-conflict-\d{8}-\d{6}-\w+| \(\d+\)| \([^)]*conflict[^)]*\)|\.conflict\d+)';
  static final _conflicto = RegExp('^(.+?)$_marca\$', caseSensitive: false);
  static final _marcaEnTrazos = RegExp(_marca, caseSensitive: false);

  /// Si `name` es una copia en conflicto de unos trazos (`x.ink (conflict …).json`, `x.ink.json.conflict1`…),
  /// el nombre del `.ink.json` original y la marca de conflicto; si no, null.
  static (String, String)? inkConflictOf(String name) {
    final m = _marcaEnTrazos.firstMatch(name);
    if (m == null) return null;
    final original = name.replaceRange(m.start, m.end, '');
    return original.endsWith('.ink.json') ? (original, m[0]!) : null;
  }

  /// El sincronizador solo duplica el archivo que chocó: si fueron los trazos, no hay `.md` que mostrar.
  /// Cada copia de trazos se vuelve una nota en conflicto (`x (conflict …).md` + `.ink.json` + `.svg`)
  /// para que la lista la ofrezca como cualquier otro conflicto.
  Future<void> _inkConflicts(String dir) async {
    for (final e in await fs.list(dir)) {
      if (e.isDir) continue;
      final c = inkConflictOf(e.name);
      if (c == null) continue;
      final base = c.$1.substring(0, c.$1.length - '.ink.json'.length);
      final copia = '$base${c.$2}';
      final md = _posix.join(dir, '$copia.md'), original = '$base.md';
      final ink = _posix.join(dir, '$copia.ink.json');
      if (!await fs.exists(_posix.join(dir, original))) continue;
      if (e.name != '$copia.ink.json') {
        await fs.move(_posix.join(dir, e.name), ink);
      }
      if (await fs.exists(md)) continue;
      try {
        final j = jsonDecode(await fs.read(ink)) as Map<String, dynamic>;
        final trazos = (j['trazos'] as List).cast<Map<String, dynamic>>();
        await fs.write(
          _posix.join(dir, '$copia.svg'),
          toSvg(trazos.map(Stroke.fromJson).toList()),
        );
      } on FormatException {
        // Copia a medio sincronizar: la nota aparece igual y el SVG se rehace al editarla.
      } on FileSystemException {
        continue; // La nube no la entrega: se intenta en la próxima lectura.
      }
      final Note nota;
      try {
        nota = Note.parse(md, await fs.read(_posix.join(dir, original)));
      } on FileSystemException {
        continue;
      }
      nota.body = nota.body.replaceAll('($base.svg)', '(<$copia.svg>)');
      await fs.write(md, nota.serialize());
    }
  }

  /// Si `path` tiene nombre de copia en conflicto, la ruta de la nota original; si no, null.
  static String? conflictOf(String path) {
    final m = _conflicto.firstMatch(_posix.basenameWithoutExtension(path));
    return m == null ? null : _posix.join(_posix.dirname(path), '${m[1]}.md');
  }

  /// Resuelve un conflicto quedándose con la copia: la original va a la papelera y la copia toma su nombre.
  Future<void> keepConflict(Note copy) async {
    final original = conflictOf(copy.path)!;
    final de = copy.path.substring(0, copy.path.length - 3);
    final a = original.substring(0, original.length - 3);
    // Si la copia trae sus propios trazos, reemplazan a los de la original.
    final trazos = await fs.exists('$de.ink.json');
    await _toTrash(_posix.dirname(original), [
      _posix.basename(original),
      if (trazos) ...[
        '${_posix.basename(a)}.ink.json',
        '${_posix.basename(a)}.svg',
      ],
    ]);
    await fs.move(copy.path, original);
    if (!trazos) return;
    await fs.move('$de.ink.json', '$a.ink.json');
    if (await fs.exists('$de.svg')) await fs.move('$de.svg', '$a.svg');
    final svg = '(<${_posix.basename(de)}.svg>)';
    if (copy.body.contains(svg)) {
      copy.body = copy.body.replaceAll(svg, '(${_posix.basename(a)}.svg)');
      await fs.write(original, copy.serialize());
    }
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

  /// Cambia nombre y color de una libreta. La carpeta conserva su nombre: renombrarla obligaría al
  /// sincronizador a mover todos sus archivos.
  Future<Notebook> updateNotebook(
    Notebook book, {
    required String name,
    required String color,
  }) async {
    _exigirLegible(book);
    await _writeMeta(book, {'nombre': name, 'color': color});
    return Notebook(book.dir, name, color, book.cover);
  }

  /// Pone (jpg) o quita (null) la imagen de portada. La anterior va a la papelera.
  /// Nombre nuevo en cada cambio: así ningún visor ni caché muestra la vieja.
  Future<Notebook> setCover(Notebook book, List<int>? jpg) async {
    _exigirLegible(book);
    if (book.cover != null) await _toTrash(book.dir, [book.cover!]);
    String? name;
    if (jpg != null) {
      name = 'portada-${DateTime.now().millisecondsSinceEpoch}.jpg';
      await _writeBytes(_posix.join(book.dir, name), jpg);
    }
    await _writeMeta(book, {'portada': name});
    return Notebook(book.dir, book.name, book.color, name);
  }

  /// `fs` solo escribe texto: los binarios pasan por un archivo temporal.
  Future<void> _writeBytes(String path, List<int> bytes) async {
    final tmp = File(
      _posix.join(Directory.systemTemp.path, _posix.basename(path)),
    );
    await tmp.writeAsBytes(bytes);
    try {
      await fs.importFile(tmp.path, path);
    } finally {
      tmp.delete().ignore();
    }
  }

  /// Guarda una imagen junto a la nota como `<nota>-img-<ms>.jpg` y devuelve el enlace markdown.
  /// El prefijo la ata a la nota: viaja con ella al moverla y a la papelera.
  Future<String> addImage(Note note, List<int> jpg) async {
    final base = _posix.basenameWithoutExtension(note.path);
    final name = '$base-img-${DateTime.now().millisecondsSinceEpoch}.jpg';
    await _writeBytes(_posix.join(_posix.dirname(note.path), name), jpg);
    return '![](${name.contains(' ') ? '<$name>' : name})';
  }

  /// Imágenes insertadas en la nota `base` dentro de `dir`.
  Future<List<String>> _images(String dir, String base) async => [
    for (final e in await fs.list(dir))
      if (!e.isDir && e.name.startsWith('$base-img-')) e.name,
  ];

  /// Archivo local de la portada para mostrarla: directo en escritorio; en Android, copia en caché.
  Future<File?> coverFile(Notebook book) async {
    if (book.cover == null) return null;
    final path = _posix.join(book.dir, book.cover!);
    final local = fs.localPath(path);
    if (local != null) return File(local).existsSync() ? File(local) : null;
    final f = File(
      _posix.join(
        Directory.systemTemp.path,
        'chispa-portadas',
        '${book.dir}-${book.cover}',
      ),
    );
    if (!f.existsSync()) {
      // Aún no llega por sincronización.
      if (!await fs.exists(path)) return null;
      await f.parent.create(recursive: true);
      await fs.exportFile(path, f.path);
    }
    return f;
  }

  /// Archivo local para mostrar `path` (p. ej. una imagen de una nota): directo en escritorio;
  /// en Android, copia nueva en caché, porque el archivo pudo cambiar con el mismo nombre. null si no existe.
  Future<File?> localFile(String path) async {
    final local = fs.localPath(path);
    if (local != null) return File(local).existsSync() ? File(local) : null;
    if (!await fs.exists(path)) return null;
    final f = File(
      _posix.join(
        Directory.systemTemp.path,
        'chispa-imagenes',
        path.replaceAll('/', '_'),
      ),
    );
    await f.parent.create(recursive: true);
    await fs.exportFile(path, f.path);
    return f;
  }

  /// Lo que se muestra de una libreta ilegible puede no ser lo que dice su archivo: guardarla
  /// pisaría el nombre, el color o la portada reales.
  void _exigirLegible(Notebook book) {
    if (ilegibles.contains(_meta(book))) {
      throw StateError('sus datos aún no se pueden leer; intenta más tarde');
    }
  }

  static String _meta(Notebook book) => _posix.join(book.dir, '_libreta.json');

  /// Mezcla claves en `_libreta.json` (null quita la clave) sin perder las demás.
  Future<void> _writeMeta(Notebook book, Map<String, String?> changes) async {
    final path = _posix.join(book.dir, '_libreta.json');
    var j = <String, dynamic>{};
    if (await fs.exists(path)) {
      try {
        j = jsonDecode(await fs.read(path)) as Map<String, dynamic>;
      } on FormatException {
        // Dañado: se reescribe.
      }
    }
    changes.forEach((k, v) => v == null ? j.remove(k) : j[k] = v);
    await fs.write(path, jsonEncode(j));
  }

  /// Manda la libreta completa a `_papelera/`. La Bandeja no se puede.
  Future<void> trashNotebook(Notebook book) async {
    if (book.isInbox) {
      throw StateError('La Bandeja no se puede mandar a la papelera');
    }
    await _toTrash('', [book.dir]);
  }

  /// Mueve la nota y sus archivos (audio, trazos, imágenes) a otra carpeta (libreta o subcarpeta).
  /// Si el nombre está ocupado, usa `-2`, `-3`…
  Future<Note> moveNote(Note note, String toDir) async {
    final dir = _posix.dirname(note.path);
    final base = _posix.basenameWithoutExtension(note.path);
    final original = conflictOf(note.path);
    if (original != null && await fs.exists(original)) {
      throw StateError('Resuelve el conflicto antes de mover esta nota');
    }
    final audio = note.meta['audio'];
    final images = await _images(dir, base);
    Map<String, String> plan(String nb) => {
      for (final i in images) i: '$nb${i.substring(base.length)}',
      '$base.md': '$nb.md',
      // ignore: use_null_aware_elements (el valor también usa `audio`)
      if (audio != null) audio: '$nb${_posix.extension(audio)}',
      if (note.tipo == 'mano') ...{
        '$base.ink.json': '$nb.ink.json',
        '$base.svg': '$nb.svg',
      },
    };
    var nb = base;
    for (var i = 2; ; i++) {
      var libre = true;
      for (final t in plan(nb).values) {
        if (await fs.exists(_posix.join(toDir, t))) libre = false;
      }
      if (libre) break;
      nb = '$base-$i';
    }
    for (final e in plan(nb).entries) {
      final from = _posix.join(dir, e.key);
      if (await fs.exists(from)) {
        await fs.move(from, _posix.join(toDir, e.value));
      }
    }
    final moved = Note(
      path: _posix.join(toDir, '$nb.md'),
      meta: {...note.meta, if (audio != null) 'audio': plan(nb)[audio]!},
      body: note.body
          .replaceAll('$base.svg', '$nb.svg')
          .replaceAll('$base-img-', '$nb-img-'),
    );
    // Cambió el enlace al audio, al SVG o a las imágenes.
    if (nb != base) await save(moved);
    return moved;
  }

  /// Todas las notas de todas las libretas (para buscar: se leen una vez y se filtra en memoria).
  Future<List<(Notebook, Note)>> allNotes() async => [
    for (final b in await notebooks())
      for (final n in await notes(b)) (b, n),
  ];

  /// Notas cuyo texto contiene `query`, sin distinguir mayúsculas ni acentos.
  Future<List<(Notebook, Note)>> search(String query) async {
    final q = plain(query.trim());
    if (q.isEmpty) return [];
    return [
      for (final r in await allNotes())
        if (plain(r.$2.searchText).contains(q)) r,
    ];
  }

  /// Minúsculas y sin acentos, para buscar "cancion" y encontrar "Canción".
  static String plain(String s) {
    const from = 'áéíóúüàèìòùâêîôûäëïöñç';
    const to = 'aeiouuaeiouaeiouaeionc';
    final b = StringBuffer();
    for (final c in s.toLowerCase().split('')) {
      final i = from.indexOf(c);
      b.write(i < 0 ? c : to[i]);
    }
    return b.toString();
  }

  Future<Notebook> _readNotebook(String dir) async {
    var name = dir == inbox ? 'Bandeja' : dir;
    var color = dir == inbox ? 'sangre' : 'fotocopia';
    String? cover;
    final meta = _posix.join(dir, '_libreta.json');
    if (await fs.exists(meta)) {
      try {
        final j = jsonDecode(await fs.read(meta)) as Map<String, dynamic>;
        name = (j['nombre'] as String?) ?? name;
        color = (j['color'] as String?) ?? color;
        cover = j['portada'] as String?;
      } on FormatException {
        // JSON dañado (p. ej. a medio sincronizar): se usan los valores por defecto.
      } on Exception {
        // La nube no lo entrega (escritorio) o falló SAF (Android): igual, pero se avisa.
        ilegibles.add(meta);
      }
    }
    return Notebook(dir, name, color, cover);
  }

  static bool _hidden(String name) => name.startsWith('.') || name == trash;

  static String _safeName(String s) =>
      s.trim().replaceAll(RegExp(r'[/\\:*?"<>|]'), '-');
  static String _pad(int n) => n.toString().padLeft(2, '0');
}
