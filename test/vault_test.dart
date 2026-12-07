import 'dart:convert';
import 'dart:io';

import 'package:chispa/ink/ink_editor.dart';
import 'package:chispa/ink/stroke.dart';
import 'package:chispa/store/fs.dart';
import 'package:chispa/store/note.dart';
import 'package:chispa/store/vault.dart';
import 'package:chispa/ui/home.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('frontmatter: ida y vuelta conserva metadatos y cuerpo', () {
    final n = Note.create(
      '/x/a.md',
      tipo: 'dictado',
      body: '# Closures\n\nvar vs let',
    );
    n.meta['nota'] = 'tiene: dos puntos y "comillas"';
    final back = Note.parse('/x/a.md', n.serialize());
    expect(back.meta, n.meta);
    expect(back.body, n.body);
    expect(back.title, 'Closures');
    expect(back.tipo, 'dictado');
  });

  test('transcripción nunca borra texto escrito', () {
    expect(Note.mergeTranscript('', 'hola'), 'hola');
    expect(Note.mergeTranscript('# ', 'hola'), 'hola');
    expect(Note.mergeTranscript('mi nota', 'hola'), 'mi nota\n\nhola');
    expect(Note.mergeTranscript('mi nota\n\nhola', 'hola'), 'mi nota\n\nhola');
    expect(Note.mergeTranscript('mi nota', ''), 'mi nota');
  });

  test('archivo sin frontmatter se lee como cuerpo', () {
    final n = Note.parse('/x/idea suelta.md', '\n\nprimera línea\nsegunda');
    expect(n.meta, isEmpty);
    expect(n.title, 'primera línea');
  });

  test('bóveda: libretas, notas, guardado y papelera', () async {
    final root = await Directory.systemTemp.createTemp('chispa');
    addTearDown(() => root.delete(recursive: true));
    final v = Vault(IoFs(root.path));

    var books = await v.notebooks();
    expect(books.single.isInbox, isTrue);

    final tildea = await v.createNotebook('Tildea');
    books = await v.notebooks();
    expect(books.map((b) => b.name), ['Bandeja', 'Tildea']);

    final a = await v.createNote(tildea);
    final b = await v.createNote(tildea);
    expect(a.path, isNot(b.path));

    a.body = '# Hola';
    await v.save(a);
    final notes = await v.notes(tildea);
    expect(notes.map((n) => n.title), contains('Hola'));

    await v.trashNote(a);
    expect((await v.notes(tildea)).length, 1);
    expect(
      File('${root.path}/_papelera/${a.path.split('/').last}').existsSync(),
      isTrue,
    );
    expect((await v.notebooks()).any((x) => x.name == '_papelera'), isFalse);
  });

  test('nota a mano: SVG válido y la papelera se lleva sus archivos', () async {
    final root = await Directory.systemTemp.createTemp('chispa');
    addTearDown(() => root.delete(recursive: true));
    final v = Vault(IoFs(root.path));
    final inbox = await v.inboxBook();
    final n = await v.createNote(inbox, tipo: 'mano');
    final f = inkFiles(n);
    final s =
        Stroke(
            color: const Color(0xFFFF4A3D),
            size: 4,
            kind: StrokeKind.pen,
            hasPressure: false,
          )
          ..add(const Offset(10, 10), 0.5)
          ..add(const Offset(60, 40), 0.5)
          ..finish();
    final svg = toSvg([s]);
    expect(svg, startsWith('<svg'));
    expect(svg, contains('fill="#ff4a3d"'));
    await v.fs.write(f.ink, '{"v":1,"trazos":[]}');
    await v.fs.write(f.svg, svg);
    n.body = '![trazo](x.svg)';
    expect(n.title, isNot(contains('![')));
    await v.trashNote(n);
    for (final name in [n.path, f.ink, f.svg]) {
      expect(
        File('${root.path}/_papelera/${name.split('/').last}').existsSync(),
        isTrue,
        reason: name,
      );
    }
  });

  test('copias en conflicto: se reconocen por nombre', () {
    for (final copy in [
      'Ideas/2026-12-06-1432.sync-conflict-20261206-143200-ABCDEFG.md',
      'Ideas/2026-12-06-1432 (1).md',
      "Ideas/2026-12-06-1432 (Ricardo's conflicted copy 2026-12-06).md",
      'Ideas/2026-12-06-1432 (copia en conflicto de Pixel 2026-12-06).md',
      'Ideas/2026-12-06-1432.conflict1.md',
    ]) {
      expect(Vault.conflictOf(copy), 'Ideas/2026-12-06-1432.md', reason: copy);
    }
    expect(Vault.conflictOf('Ideas/2026-12-06-1432.md'), isNull);
    expect(Vault.conflictOf('Ideas/2026-12-06-1432-2.md'), isNull);
  });

  test('conflicto: descartar la copia no se lleva el audio; conservarla reemplaza la original', () async {
    final root = await Directory.systemTemp.createTemp('chispa');
    addTearDown(() => root.delete(recursive: true));
    final v = Vault(IoFs(root.path));
    final inbox = await v.inboxBook();
    final n = await v.createNote(
      inbox,
      tipo: 'dictado',
      base: 'a',
      meta: {'audio': 'a.m4a'},
    );
    await v.fs.write('_bandeja/a.m4a', 'audio');
    final copyText = n.serialize().replaceFirst(
      RegExp(r'\n---\n.*$', dotAll: true),
      '\n---\nversión del teléfono',
    );
    await v.fs.write('_bandeja/a (1).md', copyText);
    await v.fs.write(
      '_bandeja/a.sync-conflict-20261206-143200-ABCDEFG.md',
      copyText,
    );

    final notes = await v.notes(inbox);
    await v.trashNote(notes.firstWhere((x) => x.path.contains('(1)')));
    expect(File('${root.path}/_bandeja/a.m4a').existsSync(), isTrue);

    await v.keepConflict(
      notes.firstWhere((x) => x.path.contains('sync-conflict')),
    );
    expect(await v.fs.read('_bandeja/a.md'), contains('versión del teléfono'));
    expect(File('${root.path}/_papelera/a.md').existsSync(), isTrue);
    expect((await v.notes(inbox)).map((x) => x.path), ['_bandeja/a.md']);
  });

  test('conflicto en trazos: aparece como nota y se puede conservar', () async {
    final root = await Directory.systemTemp.createTemp('chispa');
    addTearDown(() => root.delete(recursive: true));
    final v = Vault(IoFs(root.path));
    final inbox = await v.inboxBook();
    final n = await v.createNote(inbox, tipo: 'mano', base: 'a');
    n.body = '![trazo](a.svg)\n';
    await v.save(n);
    final s =
        Stroke(
            color: const Color(0xFFFFFFFF),
            size: 4,
            kind: StrokeKind.pen,
            hasPressure: false,
          )
          ..add(const Offset(1, 1), 0.5)
          ..add(const Offset(20, 20), 0.5)
          ..finish();
    await v.fs.write('_bandeja/a.ink.json', '{"trazos":[]}');
    await v.fs.write('_bandeja/a.svg', 'vieja');
    await v.fs.write(
      '_bandeja/a.ink (conflict 2026-12-06-19-08-31).json',
      '{"trazos":[${jsonEncode(s.toJson())}]}',
    );

    expect(Vault.inkConflictOf('a.ink.json'), isNull);
    expect(Vault.inkConflictOf('a.ink.json.conflict1'), (
      'a.ink.json',
      '.conflict1',
    ));
    final notes = await v.notes(inbox);
    final copy = notes.firstWhere((x) => x.path.contains('conflict'));
    expect(copy.path, '_bandeja/a (conflict 2026-12-06-19-08-31).md');
    expect(copy.body, contains('(<a (conflict 2026-12-06-19-08-31).svg>)'));
    expect((await v.notes(inbox)).length, 2, reason: 'no se duplica');

    await v.keepConflict(copy);
    expect(await v.fs.read('_bandeja/a.ink.json'), contains('"pts"'));
    expect(await v.fs.read('_bandeja/a.svg'), contains('<path'));
    expect(await v.fs.read('_bandeja/a.md'), contains('](a.svg)'));
    expect(File('${root.path}/_papelera/a.ink.json').existsSync(), isTrue);
    expect((await v.notes(inbox)).map((x) => x.path), ['_bandeja/a.md']);
  });

  test('imagen de una nota: archivo local, o null si aún no llega', () async {
    final root = await Directory.systemTemp.createTemp('chispa');
    addTearDown(() => root.delete(recursive: true));
    final v = Vault(IoFs(root.path));
    await v.inboxBook();
    await v.fs.write('_bandeja/foto.jpg', 'jpg');
    expect(
      await (await v.localFile('_bandeja/foto.jpg'))!.readAsString(),
      'jpg',
    );
    expect(await v.localFile('_bandeja/falta.jpg'), isNull);
  });

  test(
    'imagen insertada: viaja con la nota al moverla y a la papelera',
    () async {
      final root = await Directory.systemTemp.createTemp('chispa');
      addTearDown(() => root.delete(recursive: true));
      final v = Vault(IoFs(root.path));
      final inbox = await v.inboxBook();
      final ideas = await v.createNotebook('Ideas');
      final n = await v.createNote(inbox, base: 'a');
      final enlace = await v.addImage(n, [1, 2, 3]);
      expect(enlace, matches(RegExp(r'^!\[\]\(a-img-\d+\.jpg\)$')));
      n.body = 'foto\n$enlace\n';
      await v.save(n);
      await v.fs.write('_bandeja/ab-img-1.jpg', 'de otra nota');

      final moved = await v.moveNote(n, ideas.dir);
      final img = enlace.substring(4, enlace.length - 1);
      expect(File('${root.path}/${ideas.dir}/$img').readAsBytesSync(), [
        1,
        2,
        3,
      ]);
      expect(File('${root.path}/_bandeja/ab-img-1.jpg').existsSync(), isTrue);
      await v.trashNote(moved);
      expect(File('${root.path}/_papelera/$img').existsSync(), isTrue);
    },
  );

  test(
    'subcarpetas: listar, crear notas dentro, mover, renombrar y papelera',
    () async {
      final root = await Directory.systemTemp.createTemp('chispa');
      addTearDown(() => root.delete(recursive: true));
      final v = Vault(IoFs(root.path));
      final b = await v.createNotebook('Proyecto');
      final sub = await v.createSubfolder(b, 'Diseño: v2');
      expect(sub, '${b.dir}/Diseño- v2');
      await v.fs.mkdir('${b.dir}/_privada');
      expect(await v.subfolders(b), [sub]);
      expect(() => v.createSubfolder(b, '_x'), throwsStateError);

      final enSub = await v.createNote(b, base: 'a', dir: sub);
      final raiz = await v.createNote(b, base: 'r');
      expect((await v.notes(b)).map((n) => n.path).toSet(), {
        enSub.path,
        raiz.path,
      });

      final movida = await v.moveNote(raiz, sub);
      expect(movida.path, '$sub/r.md');

      final nuevo = await v.renameSubfolder(sub, 'Final');
      expect((await v.notes(b)).map((n) => n.path).toSet(), {
        '$nuevo/a.md',
        '$nuevo/r.md',
      });
      await v.trashSubfolder(nuevo);
      expect(await v.notes(b), isEmpty);
      expect(File('${root.path}/_papelera/Final/a.md').existsSync(), isTrue);
    },
  );

  test(
    'orden: Bandeja primero y notas de la más nueva a la más vieja',
    () async {
      final root = await Directory.systemTemp.createTemp('chispa');
      addTearDown(() => root.delete(recursive: true));
      final v = Vault(IoFs(root.path));
      await v.createNotebook('Alfa');
      final inbox = await v.inboxBook();
      expect((await v.notebooks()).first.isInbox, isTrue);
      await v.fs.write(
        '_bandeja/vieja.md',
        '---\ncreada: 2026-01-01T10:00:00-06:00\n---\nx',
      );
      await v.fs.write(
        '_bandeja/nueva.md',
        '---\neditada: 2026-12-01T10:00:00-06:00\n---\ny',
      );
      await v.fs.write(
        '_bandeja/media.md',
        '---\neditada: 2026-06-01T10:00:00-06:00\n---\nz',
      );
      expect((await v.notes(inbox)).map((n) => n.path), [
        '_bandeja/nueva.md',
        '_bandeja/media.md',
        '_bandeja/vieja.md',
      ]);
    },
  );

  test('fechaCorta: hoy, ayer, este año y otros', () {
    final ahora = DateTime(2026, 12, 6, 20);
    expect(fechaCorta(DateTime(2026, 12, 6, 9, 5), ahora), 'hoy 9:05');
    expect(fechaCorta(DateTime(2026, 12, 5, 23), ahora), 'ayer');
    expect(fechaCorta(DateTime(2026, 3, 1), ahora), '1 mar');
    expect(fechaCorta(DateTime(2025, 12, 6), ahora), '6 dic 2025');
  });

  test('mover nota: se lleva su audio y evita choques de nombre', () async {
    final root = await Directory.systemTemp.createTemp('chispa');
    addTearDown(() => root.delete(recursive: true));
    final v = Vault(IoFs(root.path));
    final inbox = await v.inboxBook();
    final ideas = await v.createNotebook('Ideas');
    final n = await v.createNote(
      inbox,
      tipo: 'dictado',
      base: 'a',
      meta: {'audio': 'a.m4a'},
    );
    await v.fs.write('_bandeja/a.m4a', 'audio');
    await v.fs.write('Ideas/a.md', 'ya existe');

    final m = await v.moveNote(n, ideas.dir);
    expect(m.path, 'Ideas/a-2.md');
    expect(m.meta['audio'], 'a-2.m4a');
    expect(await v.fs.read('Ideas/a-2.m4a'), 'audio');
    expect(await v.fs.read('Ideas/a.md'), 'ya existe');
    expect(
      Note.parse(m.path, await v.fs.read(m.path)).meta['audio'],
      'a-2.m4a',
    );
    expect(await v.fs.exists('_bandeja/a.md'), isFalse);
  });

  test('búsqueda: todas las libretas, sin acentos ni mayúsculas', () async {
    final root = await Directory.systemTemp.createTemp('chispa');
    addTearDown(() => root.delete(recursive: true));
    final v = Vault(IoFs(root.path));
    final ideas = await v.createNotebook('Ideas');
    final n = await v.createNote(ideas);
    n.body = 'Una CANCIÓN para el blog';
    await v.save(n);
    final r = await v.search('cancion');
    expect(r.map((x) => (x.$1.dir, x.$2.path)), [('Ideas', n.path)]);
    expect(await v.search('nada'), isEmpty);
  });

  test('libreta: cambiar nombre y color, y mandarla a la papelera', () async {
    final root = await Directory.systemTemp.createTemp('chispa');
    addTearDown(() => root.delete(recursive: true));
    final v = Vault(IoFs(root.path));
    final b = await v.createNotebook('Ideas');
    await v.updateNotebook(b, name: 'Ideas de clase', color: 'sangre');
    final again = (await v.notebooks()).firstWhere((x) => x.dir == 'Ideas');
    expect((again.name, again.color), ('Ideas de clase', 'sangre'));
    await v.trashNotebook(again);
    expect(await v.fs.exists('_papelera/Ideas/_libreta.json'), isTrue);
    expect((await v.notebooks()).map((x) => x.dir), ['_bandeja']);
    final inbox = await v.inboxBook();
    expect(() => v.trashNotebook(inbox), throwsStateError);
  });

  test('título: el del frontmatter manda; si no, el automático', () {
    final n = Note.create('Ideas/a.md', tipo: 'mano')..body = '![trazo](a.svg)';
    expect(n.title, 'a');
    n.meta['titulo'] = 'Mapa: eventos # 2';
    final back = Note.parse(n.path, n.serialize());
    expect(back.title, 'Mapa: eventos # 2');
    expect(back.autoTitle, 'a');
    expect(Vault.plain(back.searchText), contains('mapa'));
  });

  test(
    'portada: se guarda en la libreta, se cambia y la vieja va a la papelera',
    () async {
      final root = await Directory.systemTemp.createTemp('chispa');
      addTearDown(() => root.delete(recursive: true));
      final v = Vault(IoFs(root.path));
      var b = await v.createNotebook('Ideas', color: 'sangre');
      b = await v.setCover(b, [1, 2, 3]);
      final primera = b.cover!;
      expect(await (await v.coverFile(b))!.readAsBytes(), [1, 2, 3]);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      b = await v.setCover(b, [4, 5]);
      expect(b.cover, isNot(primera));
      expect(File('${root.path}/_papelera/$primera').existsSync(), isTrue);
      b = await v.setCover(b, null);
      final again = (await v.notebooks()).firstWhere((x) => x.dir == 'Ideas');
      expect((again.cover, again.color, again.name), (null, 'sangre', 'Ideas'));
    },
  );

  test('borrador parcial: parte el trazo y deja los extremos', () {
    final s = Stroke(
      color: const Color(0xFFFFFFFF),
      size: 4,
      kind: StrokeKind.pen,
      hasPressure: false,
    );
    for (var x = 0.0; x <= 100; x += 5) {
      s.add(Offset(x, 0), 0.5);
    }
    s.finish();
    expect(s.erase(const Offset(50, 40), 5), isNull); // no lo toca
    final rest = s.erase(const Offset(50, 0), 8)!;
    expect(rest, hasLength(2));
    expect(rest.first.points.last.dx, lessThan(45));
    expect(rest.last.points.first.dx, greaterThan(55));
    // Un segmento largo que cruza el borrador sin puntos dentro también se corta.
    final largo =
        Stroke(
            color: const Color(0xFFFFFFFF),
            size: 4,
            kind: StrokeKind.pen,
            hasPressure: false,
          )
          ..add(Offset.zero, 0.5)
          ..add(const Offset(100, 0), 0.5)
          ..add(const Offset(200, 0), 0.5);
    expect(largo.erase(const Offset(50, 0), 5)!, hasLength(1));
  });
}
