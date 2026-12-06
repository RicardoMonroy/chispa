import 'dart:io';

import 'package:chispa/ink/ink_editor.dart';
import 'package:chispa/ink/stroke.dart';
import 'package:chispa/store/fs.dart';
import 'package:chispa/store/note.dart';
import 'package:chispa/store/vault.dart';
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
}
