import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../domain/entities/script.dart';
import '../parsing/script_parser.dart';

/// Resumen ligero para listados (y para `welcome.scripts` en el protocolo).
final class ScriptSummary {
  const ScriptSummary({required this.id, required this.title, required this.path, required this.modified});
  final String id;
  final String title;
  final String path;
  final DateTime modified;

  Map<String, Object?> toJson() => {'id': id, 'title': title};
}

/// Guion movido a la papelera interna: se puede restaurar (Deshacer) o
/// borrar del todo.
final class TrashedScript {
  const TrashedScript({required this.originalPath, required this.trashPath});
  final String originalPath;
  final String trashPath;
}

/// Persistencia en disco local (sin nube). Los guiones son ficheros
/// `.md`/`.txt` normales: se pueden editar también fuera de la app.
class ScriptRepository {
  ScriptRepository({Directory? root}) : _root = root; // ignore: prefer_initializing_formals

  Directory? _root;

  Future<Directory> get root async {
    if (_root != null) return _root!;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}${Platform.pathSeparator}PromptFlow');
    await dir.create(recursive: true);
    return _root = dir;
  }

  static ScriptFormat formatFor(String path) =>
      path.toLowerCase().endsWith('.txt') ? ScriptFormat.plainText : ScriptFormat.markdown;

  static String idFor(String path) => path.split(Platform.pathSeparator).last;

  Future<List<ScriptSummary>> list() async {
    final dir = await root;
    final out = <ScriptSummary>[];
    await for (final e in dir.list()) {
      if (e is! File) continue;
      final lower = e.path.toLowerCase();
      if (!lower.endsWith('.md') && !lower.endsWith('.txt')) continue;
      final head = await e.openRead(0, 512).transform(const SystemEncoding().decoder).join();
      final title = RegExp(r'^#\s+(.+)$', multiLine: true).firstMatch(head)?.group(1)?.trim();
      out.add(ScriptSummary(
        id: idFor(e.path),
        title: title ?? idFor(e.path),
        path: e.path,
        modified: await e.lastModified(),
      ));
    }
    out.sort((a, b) => b.modified.compareTo(a.modified));
    return out;
  }

  Future<Script> load(String path) async {
    final text = await File(path).readAsString();
    return ScriptParser.parse(text, id: idFor(path), format: formatFor(path));
  }

  Future<Script?> loadById(String id) async {
    final f = File('${(await root).path}${Platform.pathSeparator}$id');
    return await f.exists() ? load(f.path) : null;
  }

  /// Guarda dentro del directorio de la app. Devuelve la ruta final.
  Future<String> save(String fileName, String content) async {
    final safe = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final name = safe.contains('.') ? safe : '$safe.md';
    final f = File('${(await root).path}${Platform.pathSeparator}$name');
    await f.writeAsString(content, flush: true);
    return f.path;
  }

  Future<void> saveTo(String path, String content) => File(path).writeAsString(content, flush: true);

  // ── Borrado con deshacer ──────────────────────────────────────────────
  // Borrar mueve el archivo a `.trash/` (renombrar es atómico y conserva la
  // fecha de modificación, así que al restaurar vuelve a su sitio en la
  // lista). `list()` solo mira archivos del primer nivel: la papelera no
  // aparece. Lo que queda en ella se vacía con [purge] o [emptyTrash].

  static const _trashName = '.trash';
  static const _firstRunMarker = '.initialized';

  Future<Directory> get _trash async {
    final dir = Directory('${(await root).path}${Platform.pathSeparator}$_trashName');
    await dir.create(recursive: true);
    return dir;
  }

  /// Mueve los guiones a la papelera. Los que ya no existen se ignoran.
  Future<List<TrashedScript>> trash(Iterable<String> paths) async {
    final trash = await _trash;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final out = <TrashedScript>[];
    var i = 0;
    for (final path in paths) {
      final f = File(path);
      if (!await f.exists()) continue;
      final dest = '${trash.path}${Platform.pathSeparator}$stamp-${i++}-${idFor(path)}';
      await f.rename(dest);
      out.add(TrashedScript(originalPath: path, trashPath: dest));
    }
    return out;
  }

  /// Devuelve los guiones a su sitio. Si mientras tanto se creó otro con el
  /// mismo nombre, el restaurado recibe un sufijo en vez de pisarlo.
  Future<void> restore(Iterable<TrashedScript> items) async {
    for (final t in items) {
      final f = File(t.trashPath);
      if (!await f.exists()) continue;
      await f.rename(await _freePath(t.originalPath));
    }
  }

  /// Borra definitivamente lo que estaba en la papelera.
  Future<void> purge(Iterable<TrashedScript> items) async {
    for (final t in items) {
      final f = File(t.trashPath);
      if (await f.exists()) await f.delete();
    }
  }

  /// Vacía la papelera (restos de una sesión que se cerró antes de tiempo).
  Future<void> emptyTrash() async {
    final dir = Directory('${(await root).path}${Platform.pathSeparator}$_trashName');
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// `true` solo la primera vez que se abre la app en este equipo. Sirve para
  /// crear el guion de ejemplo una única vez: si el usuario borra todos sus
  /// guiones, la lista queda vacía en vez de reaparecer el ejemplo.
  Future<bool> takeFirstRun() async {
    final marker = File('${(await root).path}${Platform.pathSeparator}$_firstRunMarker');
    if (await marker.exists()) return false;
    await marker.writeAsString('1', flush: true);
    return true;
  }

  static Future<String> _freePath(String path) async {
    if (!await File(path).exists()) return path;
    final dot = path.lastIndexOf('.');
    final base = dot > path.lastIndexOf(Platform.pathSeparator) ? path.substring(0, dot) : path;
    final ext = base.length == path.length ? '' : path.substring(dot);
    for (var n = 2;; n++) {
      final candidate = '$base ($n)$ext';
      if (!await File(candidate).exists()) return candidate;
    }
  }
}
