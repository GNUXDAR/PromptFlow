import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:promptflow/data/repositories/script_repository.dart';

void main() {
  late Directory dir;
  late ScriptRepository repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pf_repo_');
    repo = ScriptRepository(root: dir);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<List<String>> ids() async => (await repo.list()).map((s) => s.id).toList()..sort();

  test('borrar mueve a la papelera y la lista ya no lo muestra', () async {
    final a = await repo.save('a.md', '# A');
    await repo.save('b.md', '# B');
    final t = await repo.trash([a]);
    expect(t, hasLength(1));
    expect(await ids(), ['b.md']);
    expect(File(a).existsSync(), isFalse);
    expect(File(t.single.trashPath).existsSync(), isTrue);
  });

  test('restaurar devuelve el guion con su contenido y su fecha', () async {
    final a = await repo.save('a.md', '# A\n\nhola');
    final when = DateTime(2025, 1, 2, 3, 4, 5);
    await File(a).setLastModified(when);
    final t = await repo.trash([a]);
    await repo.restore(t);
    expect(await File(a).readAsString(), '# A\n\nhola');
    expect((await repo.list()).single.modified, when, reason: 'vuelve a su sitio en la lista');
  });

  test('restaurar no pisa un guion nuevo con el mismo nombre', () async {
    final a = await repo.save('a.md', 'viejo');
    final t = await repo.trash([a]);
    await repo.save('a.md', 'nuevo');
    await repo.restore(t);
    expect(await ids(), ['a (2).md', 'a.md']);
    expect(await File(a).readAsString(), 'nuevo');
  });

  test('purgar borra del todo; vaciar la papelera limpia restos', () async {
    final a = await repo.save('a.md', '# A');
    final b = await repo.save('b.md', '# B');
    final t = await repo.trash([a]);
    await repo.purge(t);
    expect(File(t.single.trashPath).existsSync(), isFalse);

    await repo.trash([b]); // queda en la papelera (p. ej. la app se cerró)
    await repo.emptyTrash();
    expect(Directory('${dir.path}/.trash').existsSync(), isFalse);
    expect(await ids(), isEmpty);
  });

  test('borrar varios a la vez e ignorar los que ya no existen', () async {
    final paths = [for (final n in ['a', 'b', 'c']) await repo.save('$n.md', '# $n')];
    final t = await repo.trash([...paths, '${dir.path}/no-existe.md']);
    expect(t, hasLength(3));
    expect(await ids(), isEmpty);
    await repo.restore(t);
    expect(await ids(), ['a.md', 'b.md', 'c.md']);
  });

  test('primer arranque solo una vez', () async {
    expect(await repo.takeFirstRun(), isTrue);
    expect(await repo.takeFirstRun(), isFalse);
    expect(await ids(), isEmpty, reason: 'la marca no aparece como guion');
  });
}
