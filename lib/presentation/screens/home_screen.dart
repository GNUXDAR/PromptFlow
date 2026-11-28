import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/repositories/script_repository.dart';
import '../l10n.dart';
import 'about_screen.dart';
import 'editor_screen.dart';
import 'prompter_screen.dart';
import 'remote_screen.dart';

/// Lista de guiones. Tres formas de borrar:
/// * deslizar un guion a un lado (con "Deshacer"),
/// * mantener pulsado para seleccionar varios y borrarlos juntos (con
///   confirmación y "Deshacer"),
/// * menú ⋮ de cada guion → Eliminar (con "Deshacer").
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.repository});
  final ScriptRepository repository;

  /// Cuánto tiempo se ofrece "Deshacer" tras borrar.
  static const undoWindow = Duration(seconds: 5);

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

enum _ScriptAction { delete }

class _HomeScreenState extends State<HomeScreen> {
  ScriptRepository get _repo => widget.repository;

  List<ScriptSummary>? _items;
  Object? _error;
  bool _started = false;

  /// Rutas seleccionadas. Con alguna seleccionada, la pantalla está en modo selección.
  final Set<String> _selected = {};
  bool get _selecting => _selected.isNotEmpty;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _start();
  }

  Future<void> _start() async {
    // Restos de borrados de una sesión anterior que se cerró sin vaciarlos.
    try {
      await _repo.emptyTrash();
    } catch (_) {/* no impide abrir la lista */}
    await _reload();
  }

  Future<List<ScriptSummary>> _load() async {
    // El guion de ejemplo se crea en el idioma del sistema, y solo la primera
    // vez: si el usuario borra todos sus guiones, no reaparece.
    final l10n = context.l10n;
    final firstRun = await _repo.takeFirstRun();
    var list = await _repo.list();
    if (list.isEmpty && firstRun) {
      await _repo.save(l10n.homeSampleFileName, l10n.homeSampleScript);
      list = await _repo.list();
    }
    return list;
  }

  Future<void> _reload() async {
    if (!mounted) return; // p. ej. "Deshacer" pulsado tras salir de la pantalla
    try {
      final list = await _load();
      if (!mounted) return;
      setState(() {
        _items = list;
        _error = null;
        _selected.retainAll(list.map((s) => s.path));
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _open(String path) async {
    final script = await _repo.load(path);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PrompterScreen(repository: _repo, script: script),
    ));
    await _reload();
  }

  Future<void> _edit({String? path}) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => EditorScreen(repository: _repo, path: path),
    ));
    await _reload();
  }

  Future<void> _import() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['txt', 'md']);
    final src = files.isEmpty ? null : files.first.path;
    if (src == null) return;
    final text = await File(src).readAsString();
    final saved = await _repo.save(ScriptRepository.idFor(src), text);
    await _reload();
    await _edit(path: saved);
  }

  // ── Selección ────────────────────────────────────────────────────────

  void _toggle(ScriptSummary s) => setState(() {
        if (!_selected.remove(s.path)) _selected.add(s.path);
      });

  void _selectAll() => setState(() => _selected.addAll((_items ?? const []).map((s) => s.path)));

  void _clearSelection() => setState(_selected.clear);

  Future<void> _deleteSelected() async {
    final scripts = (_items ?? const <ScriptSummary>[]).where((s) => _selected.contains(s.path)).toList();
    if (scripts.isEmpty) return;
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.homeDeleteConfirmTitle(scripts.length)),
        content: Text(l10n.homeDeleteConfirmBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.homeDelete),
          ),
        ],
      ),
    );
    if (ok == true) await _delete(scripts);
  }

  // ── Borrado con deshacer ─────────────────────────────────────────────

  /// Quita los guiones de la lista al instante, los mueve a la papelera y
  /// ofrece "Deshacer". Si el aviso se cierra sin deshacer, se borran del todo.
  Future<void> _delete(List<ScriptSummary> scripts) async {
    final paths = scripts.map((s) => s.path).toSet();
    final repo = _repo; // el aviso puede cerrarse cuando esta pantalla ya no existe
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _items = _items?.where((s) => !paths.contains(s.path)).toList();
      _selected.removeAll(paths);
    });

    final List<TrashedScript> trashed;
    try {
      trashed = await repo.trash(paths);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.commonError('$e'))));
      await _reload();
      return;
    }
    if (trashed.isEmpty) return;

    messenger.hideCurrentSnackBar();
    final bar = messenger.showSnackBar(SnackBar(
      content: Text(l10n.homeDeleted(trashed.length)),
      duration: HomeScreen.undoWindow,
      persist: false,
      action: SnackBarAction(
        label: l10n.homeUndo,
        onPressed: () async {
          await repo.restore(trashed);
          await _reload();
        },
      ),
    ));
    final reason = await bar.closed;
    if (reason != SnackBarClosedReason.action) await repo.purge(trashed);
  }

  // ── Interfaz ─────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _clearSelection();
      },
      child: CallbackShortcuts(
        bindings: {
          if (_selecting) const SingleActivator(LogicalKeyboardKey.delete): _deleteSelected,
          if (_selecting) const SingleActivator(LogicalKeyboardKey.escape): _clearSelection,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: _selecting ? _selectionBar(context) : _normalBar(context),
            floatingActionButton: _selecting
                ? null
                : FloatingActionButton.extended(
                    onPressed: () => _edit(),
                    icon: const Icon(Icons.add),
                    label: Text(l10n.homeNewScript),
                  ),
            body: _body(context),
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _normalBar(BuildContext context) {
    final l10n = context.l10n;
    return AppBar(
      title: Text(l10n.appTitle),
      actions: [
        IconButton(tooltip: l10n.homeImport, onPressed: _import, icon: const Icon(Icons.file_open)),
        IconButton(
          tooltip: l10n.aboutTitle,
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AboutScreen())),
          icon: const Icon(Icons.info_outline),
        ),
        IconButton(
          tooltip: l10n.homeRemote,
          onPressed: () =>
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RemoteScreen())),
          icon: const Icon(Icons.settings_remote),
        ),
      ],
    );
  }

  PreferredSizeWidget _selectionBar(BuildContext context) {
    final l10n = context.l10n;
    final allSelected = _selected.length == (_items?.length ?? 0);
    return AppBar(
      leading: IconButton(
        tooltip: l10n.homeClearSelection,
        onPressed: _clearSelection,
        icon: const Icon(Icons.close),
      ),
      title: Text(l10n.homeSelected(_selected.length)),
      actions: [
        if (!allSelected)
          IconButton(tooltip: l10n.homeSelectAll, onPressed: _selectAll, icon: const Icon(Icons.select_all)),
        IconButton(tooltip: l10n.homeDelete, onPressed: _deleteSelected, icon: const Icon(Icons.delete_outline)),
      ],
    );
  }

  Widget _body(BuildContext context) {
    final l10n = context.l10n;
    if (_error != null) return Center(child: Text(l10n.commonError('$_error')));
    final list = _items;
    if (list == null) return const Center(child: CircularProgressIndicator());
    if (list.isEmpty) return _EmptyState(title: l10n.homeEmptyTitle, hint: l10n.homeEmptyHint);
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      itemCount: list.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) => _tile(context, list[i]),
    );
  }

  Widget _tile(BuildContext context, ScriptSummary s) {
    final l10n = context.l10n;
    final selected = _selected.contains(s.path);
    final tile = ListTile(
      key: ValueKey('tile:${s.path}'),
      selected: selected,
      leading: _selecting ? Checkbox(value: selected, onChanged: (_) => _toggle(s)) : null,
      title: Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(s.id),
      onTap: () => _selecting ? _toggle(s) : _open(s.path),
      onLongPress: () => _toggle(s),
      trailing: _selecting
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: l10n.homeEditScript(s.title),
                  icon: const Icon(Icons.edit),
                  onPressed: () => _edit(path: s.path),
                ),
                PopupMenuButton<_ScriptAction>(
                  tooltip: l10n.homeMoreOptions(s.title),
                  onSelected: (a) => switch (a) {
                    _ScriptAction.delete => _delete([s]),
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: _ScriptAction.delete,
                      child: Row(children: [
                        Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
                        const SizedBox(width: 12),
                        Text(l10n.homeDelete),
                      ]),
                    ),
                  ],
                ),
              ],
            ),
    );
    return Dismissible(
      key: ValueKey(s.path),
      direction: _selecting ? DismissDirection.none : DismissDirection.horizontal,
      background: const _SwipeBackground(alignment: AlignmentDirectional.centerStart),
      secondaryBackground: const _SwipeBackground(alignment: AlignmentDirectional.centerEnd),
      onDismissed: (_) => _delete([s]),
      child: tile,
    );
  }
}

class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({required this.alignment});
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.errorContainer,
      child: Align(
        alignment: alignment,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.title, required this.hint});
  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.description_outlined, size: 64, color: theme.colorScheme.outline),
            const SizedBox(height: 16),
            Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(hint, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
