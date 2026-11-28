import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promptflow/data/repositories/script_repository.dart';
import 'package:promptflow/l10n/app_localizations.dart';
import 'package:promptflow/presentation/screens/home_screen.dart';

/// Las tres formas de borrar guiones desde la pantalla de inicio, con
/// archivos reales en un directorio temporal.
void main() {
  late Directory dir;
  late ScriptRepository repo;
  late AppLocalizations l10n;

  setUpAll(() async => l10n = await AppLocalizations.delegate.load(const Locale('en')));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pf_home_');
    repo = ScriptRepository(root: dir);
    await repo.takeFirstRun(); // sin guion de ejemplo
    for (final n in ['Alpha', 'Beta', 'Gamma']) {
      await repo.save('${n.toLowerCase()}.md', '# $n\n\ntexto');
    }
  });
  tearDown(() => dir.delete(recursive: true));

  bool exists(String name) => File('${dir.path}/$name').existsSync();

  /// Deja correr la E/S real de disco y repinta.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: HomeScreen(repository: repo),
    ));
    await settle(tester);
    expect(find.text('Alpha'), findsOneWidget);
  }

  testWidgets('deslizar borra y "Deshacer" lo recupera', (tester) async {
    await start(tester);
    await tester.drag(find.text('Beta'), const Offset(-600, 0));
    await settle(tester);
    expect(find.text('Beta'), findsNothing);
    expect(exists('beta.md'), isFalse);
    expect(find.text(l10n.homeDeleted(1)), findsOneWidget);

    await tester.tap(find.text(l10n.homeUndo));
    await settle(tester);
    expect(exists('beta.md'), isTrue);
    expect(find.text('Beta'), findsOneWidget);
  });

  testWidgets('menú ⋮ → Eliminar; sin deshacer se borra del todo', (tester) async {
    await start(tester);
    await tester.tap(find.byTooltip(l10n.homeMoreOptions('Gamma')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.homeDelete));
    await settle(tester);
    expect(find.text('Gamma'), findsNothing);
    expect(exists('gamma.md'), isFalse);

    await tester.pump(HomeScreen.undoWindow + const Duration(seconds: 1));
    await settle(tester);
    expect(find.text(l10n.homeDeleted(1)), findsNothing);
    final trash = Directory('${dir.path}/.trash');
    expect(trash.existsSync() ? trash.listSync() : const [], isEmpty, reason: 'papelera vaciada');
  });

  testWidgets('mantener pulsado: seleccionar varios y borrarlos con confirmación', (tester) async {
    await start(tester);
    await tester.longPress(find.text('Alpha'));
    await tester.pump();
    await tester.tap(find.text('Gamma'));
    await tester.pump();
    expect(find.text(l10n.homeSelected(2)), findsOneWidget);

    // Cancelar no borra nada.
    await tester.tap(find.byTooltip(l10n.homeDelete));
    await tester.pumpAndSettle();
    expect(find.text(l10n.homeDeleteConfirmTitle(2)), findsOneWidget);
    await tester.tap(find.text(l10n.commonCancel));
    await tester.pumpAndSettle();
    expect(exists('alpha.md') && exists('gamma.md'), isTrue);

    await tester.tap(find.byTooltip(l10n.homeDelete));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.homeDelete));
    await settle(tester);
    expect(exists('alpha.md') || exists('gamma.md'), isFalse);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text(l10n.homeDeleted(2)), findsOneWidget);
    expect(find.text(l10n.homeSelected(2)), findsNothing, reason: 'sale del modo selección');

    await tester.tap(find.text(l10n.homeUndo));
    await settle(tester);
    expect(exists('alpha.md') && exists('gamma.md'), isTrue);
  });

  testWidgets('borrarlo todo deja la lista vacía (no reaparece el ejemplo)', (tester) async {
    await start(tester);
    await tester.longPress(find.text('Alpha'));
    await tester.pump();
    await tester.tap(find.byTooltip(l10n.homeSelectAll));
    await tester.pump();
    expect(find.text(l10n.homeSelected(3)), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.homeDelete));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.homeDelete));
    await settle(tester);
    expect(find.text(l10n.homeEmptyTitle), findsOneWidget);
    expect(await tester.runAsync(repo.list), isEmpty);
  });
}
