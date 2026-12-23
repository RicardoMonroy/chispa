import 'dart:io';

import 'package:chispa/store/fs.dart';
import 'package:chispa/store/vault.dart';
import 'package:chispa/ui/home.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Un archivo sin permiso de lectura se comporta como uno que la nube no entrega: se lista, pero
/// leerlo lanza FileSystemException.
void _permiso(String path, String modo) =>
    expect(Process.runSync('chmod', [modo, path]).exitCode, 0);

Future<(Directory, Vault)> _boveda() async {
  final root = await Directory.systemTemp.createTemp('chispa');
  final v = Vault(IoFs(root.path));
  await v.notebooks();
  final ideas = await v.createNotebook('Ideas', color: 'sangre');
  await v.createNotebook('Trabajo');
  await v.fs.write('Ideas/a.md', 'nota a');
  await v.fs.write('Ideas/b.md', 'nota b');
  expect(ideas.dir, 'Ideas');
  return (root, v);
}

void main() {
  final sinChmod = Platform.isWindows ? 'usa chmod' : false;

  test('libreta ilegible: no tira las demás ni pierde sus datos', () async {
    final (root, v) = await _boveda();
    addTearDown(() => root.delete(recursive: true));
    final antes = await v.notebooks();
    final meta = '${root.path}/Ideas/_libreta.json';
    final original = File(meta).readAsStringSync();
    _permiso(meta, '000');

    final books = await v.notebooks();
    expect(books.map((b) => b.dir), ['_bandeja', 'Ideas', 'Trabajo']);
    expect(books[1].color, 'fotocopia', reason: 'valor por defecto');
    expect(v.ilegibles, {'Ideas/_libreta.json'});

    // Al releer se conserva lo que ya se sabía de la libreta.
    expect((await v.notebooks(previas: antes))[1].color, 'sangre');

    // Editarla escribiría los valores por defecto sobre los reales.
    await expectLater(
      v.updateNotebook(books[1], name: 'Otra', color: 'toner'),
      throwsStateError,
    );
    await expectLater(v.setCover(books[1], [1, 2, 3]), throwsStateError);
    expect(
      Directory('${root.path}/Ideas').listSync().length,
      3,
      reason: 'setCover no deja una imagen suelta',
    );

    _permiso(meta, '644');
    expect(File(meta).readAsStringSync(), original);
    expect((await v.notebooks())[1].color, 'sangre');
    expect(v.ilegibles, isEmpty);
  }, skip: sinChmod);

  test('nota ilegible: se omite, o se conserva la ya leída', () async {
    final (root, v) = await _boveda();
    addTearDown(() => root.delete(recursive: true));
    final ideas = (await v.notebooks())[1];
    final antes = await v.notes(ideas);
    _permiso('${root.path}/Ideas/a.md', '000');

    expect((await v.notes(ideas)).map((n) => n.path), ['Ideas/b.md']);
    expect(v.ilegibles, {'Ideas/a.md'});

    final otra = await v.notes(ideas, previas: antes);
    expect(otra.map((n) => n.path).toSet(), {'Ideas/a.md', 'Ideas/b.md'});
    expect(
      otra.firstWhere((n) => n.path == 'Ideas/a.md'),
      same(antes.firstWhere((n) => n.path == 'Ideas/a.md')),
    );

    // Si el archivo desaparece, deja de contar como ilegible.
    File('${root.path}/Ideas/a.md').deleteSync();
    expect((await v.notes(ideas, previas: antes)).length, 1);
    expect(v.ilegibles, isEmpty);
  }, skip: sinChmod);

  test(
    'trazos en conflicto ilegibles: no bloquean ni crean la copia',
    () async {
      final (root, v) = await _boveda();
      addTearDown(() => root.delete(recursive: true));
      await v.fs.write('Ideas/a.ink (1).json', '{}');
      _permiso('${root.path}/Ideas/a.ink (1).json', '000');
      final ideas = (await v.notebooks())[1];
      expect((await v.notes(ideas)).length, 2);
      expect(await v.fs.exists('Ideas/a (1).md'), isFalse);
    },
    skip: sinChmod,
  );

  /// Deja correr la E/S real (una lectura por vuelta) hasta que se cumpla `listo`.
  Future<void> esperar(WidgetTester t, bool Function() listo) async {
    for (var i = 0; i < 300 && !listo(); i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
    expect(listo(), isTrue, reason: 'no apareció a tiempo');
  }

  /// Quita la app y deja terminar lo que lanzó al abrir (la detección de Whisper).
  Future<void> cerrar(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 1));
    }
  }

  bool hay(String texto) => find.textContaining(texto).evaluate().isNotEmpty;

  Future<void> abrir(WidgetTester t, Vault v) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1200, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Home(vault: v, onChangeFolder: () {}),
      ),
    );
  }

  testWidgets('aviso con Reintentar cuando faltan archivos', (t) async {
    final (root, v) = (await t.runAsync(_boveda))!;
    addTearDown(() => root.deleteSync(recursive: true));
    final meta = '${root.path}/Ideas/_libreta.json';
    _permiso(meta, '000');
    await abrir(t, v);
    await esperar(t, () => hay('TRABAJO') && hay('1 archivo'));
    expect(find.text('No se pudo leer la carpeta'), findsNothing);

    _permiso(meta, '644');
    await t.tap(find.text('Reintentar'));
    await esperar(t, () => !hay('1 archivo'));
    expect(find.textContaining('IDEAS'), findsWidgets);
    await cerrar(t);
  }, skip: Platform.isWindows);

  testWidgets('carpeta ilegible: mensaje claro y Reintentar', (t) async {
    final (root, v) = (await t.runAsync(_boveda))!;
    addTearDown(() => root.deleteSync(recursive: true));
    _permiso(root.path, '000');
    addTearDown(() => _permiso(root.path, '755'));
    await abrir(t, v);
    await esperar(t, () => hay('No se pudo leer la carpeta'));
    expect(find.text('Elegir otra carpeta'), findsOneWidget);

    _permiso(root.path, '755');
    await t.tap(find.text('Reintentar'));
    await esperar(t, () => hay('IDEAS'));
    expect(find.text('No se pudo leer la carpeta'), findsNothing);
    await cerrar(t);
  }, skip: Platform.isWindows);
}
