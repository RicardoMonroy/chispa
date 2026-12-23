import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

class FsEntry {
  const FsEntry(this.name, this.isDir);
  final String name;
  final bool isDir;
}

/// Acceso a la carpeta de Chispa. Las rutas son relativas a la raíz, con `/`; `''` es la raíz.
abstract class Fs {
  /// Texto para mostrar al usuario (ruta o nombre de la carpeta).
  String get label;
  Future<List<FsEntry>> list(String dir);

  /// Lee de una vez todos los archivos de `dir` que terminan en `suffix`: nombre → contenido.
  /// En escritorio, un archivo que no se puede leer se omite y se avisa con `ilegible`.
  Future<Map<String, String>> readTexts(
    String dir,
    String suffix, {
    void Function(String name)? ilegible,
  });
  Future<String> read(String path);
  Future<void> write(String path, String text);
  Future<void> mkdir(String path);
  Future<bool> exists(String path);
  Future<void> move(String from, String to);

  /// Copia un archivo local (p. ej. el audio recién grabado) dentro de la carpeta.
  Future<void> importFile(String localPath, String to);

  /// Ruta del sistema de archivos si existe (escritorio); null en SAF.
  String? localPath(String path);

  /// Copia un archivo de la carpeta a una ruta local (p. ej. para reintentar una transcripción).
  Future<void> exportFile(String path, String localPath);
}

/// Escritorio (y pruebas): dart:io sobre una ruta normal.
class IoFs implements Fs {
  IoFs(this.root);
  final String root;

  String _abs(String rel) =>
      rel.isEmpty ? root : p.joinAll([root, ...rel.split('/')]);

  @override
  String get label => root;

  @override
  String? localPath(String path) => _abs(path);

  @override
  Future<List<FsEntry>> list(String dir) async => [
    await for (final e in Directory(_abs(dir)).list())
      FsEntry(p.basename(e.path), e is Directory),
  ];

  @override
  Future<Map<String, String>> readTexts(
    String dir,
    String suffix, {
    void Function(String name)? ilegible,
  }) async {
    final out = <String, String>{};
    await for (final e in Directory(_abs(dir)).list()) {
      if (e is File && e.path.endsWith(suffix)) {
        final name = p.basename(e.path);
        try {
          out[name] = await e.readAsString();
        } on FileSystemException {
          if (ilegible == null) rethrow;
          ilegible(name);
        }
      }
    }
    return out;
  }

  @override
  Future<String> read(String path) => File(_abs(path)).readAsString();

  /// Archivo temporal + rename: si la app se cierra a medias, la nota anterior queda intacta.
  @override
  Future<void> write(String path, String text) async {
    final tmp = File('${_abs(path)}.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(_abs(path));
  }

  @override
  Future<void> mkdir(String path) =>
      Directory(_abs(path)).create(recursive: true);

  @override
  Future<bool> exists(String path) =>
      FileSystemEntity.type(_abs(path))
          .then((t) => t != FileSystemEntityType.notFound);

  @override
  Future<void> move(String from, String to) async =>
      await FileSystemEntity.isDirectory(_abs(from))
      ? Directory(_abs(from)).rename(_abs(to))
      : File(_abs(from)).rename(_abs(to));

  @override
  Future<void> importFile(String localPath, String to) =>
      File(localPath).copy(_abs(to));

  @override
  Future<void> exportFile(String path, String localPath) =>
      File(_abs(path)).copy(localPath);
}

/// Android: Storage Access Framework sobre una carpeta elegida con ACTION_OPEN_DOCUMENT_TREE.
/// El lado nativo está en MainActivity.kt (canal `chispa/saf`).
class SafFs implements Fs {
  SafFs(this.treeUri);
  final String treeUri;
  static const _ch = MethodChannel('chispa/saf');

  /// Abre el selector de carpetas del sistema. Devuelve la URI con permiso persistente, o null.
  static Future<String?> pickTree() => _ch.invokeMethod<String>('pickTree');

  /// ¿Sigue vigente el permiso sobre la carpeta? (el usuario puede revocarlo).
  static Future<bool> canAccess(String treeUri) async =>
      await _ch.invokeMethod<bool>('canAccess', {'root': treeUri}) ?? false;

  Future<T?> _call<T>(String m, [Map<String, Object?> args = const {}]) =>
      _ch.invokeMethod<T>(m, {'root': treeUri, ...args});

  @override
  String? localPath(String path) => null;

  @override
  String get label => Uri.decodeComponent(treeUri.split('/').last);

  @override
  Future<List<FsEntry>> list(String dir) async {
    final raw = await _call<List<Object?>>('list', {'path': dir}) ?? const [];
    return [
      for (final e in raw.cast<Map<Object?, Object?>>())
        FsEntry(e['name']! as String, e['isDir']! as bool),
    ];
  }

  @override
  Future<Map<String, String>> readTexts(
    String dir,
    String suffix, {
    void Function(String name)? ilegible,
  }) async =>
      (await _call<Map<Object?, Object?>>('readTexts', {
                'path': dir,
                'suffix': suffix,
              }) ??
              const {})
          .cast<String, String>();

  @override
  Future<String> read(String path) async =>
      await _call<String>('read', {'path': path}) ?? '';

  @override
  Future<void> write(String path, String text) =>
      _call('write', {'path': path, 'text': text});

  @override
  Future<void> mkdir(String path) => _call('mkdir', {'path': path});

  @override
  Future<bool> exists(String path) async =>
      await _call<bool>('exists', {'path': path}) ?? false;

  @override
  Future<void> move(String from, String to) =>
      _call('move', {'path': from, 'to': to});

  @override
  Future<void> importFile(String localPath, String to) =>
      _call('importFile', {'src': localPath, 'path': to});

  @override
  Future<void> exportFile(String path, String localPath) =>
      _call('exportFile', {'path': path, 'dst': localPath});
}
