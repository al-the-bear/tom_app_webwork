/// wonetesta11 — D36 §6: the editing contract, over a real folder. Opening
/// never writes; a save writes the encoding back; the disk is checked before
/// every save; a file's history is its own; archive and delete relocate.
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_basics/utilities.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

import 'support/todo_fixtures.dart';

late Directory _dir;

File _file(String path) => File(p.join(_dir.path, path));

Future<WebworkFileSession> _open(String path) async {
  final session =
      WebworkFileSession(tree: WebworkLocalFileTree(_dir.path), path: path);
  await session.load();
  return session;
}

void main() {
  setUp(() {
    _dir = Directory.systemTemp.createTempSync('wonetesta11_');
    _file('quest/todos.garden.todo.yaml')
      ..createSync(recursive: true)
      ..writeAsStringSync(questTodoFile);
    _file('schemas/todo.schema.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(todoSchema);
  });
  tearDown(() => _dir.deleteSync(recursive: true));

  group('WONETESTA11-S session', () {
    test('WONETESTA11-S1: opening never writes, and an edit saves only its '
        'bytes [1011]', () async {
      final before = _file('quest/todos.garden.todo.yaml').statSync().modified;
      final session = await _open('quest/todos.garden.todo.yaml');
      expect(session.dirty, isFalse);
      expect(_file('quest/todos.garden.todo.yaml').statSync().modified,
          before);
      final file = WebworkTodoFile.parse(session.text);
      session.edit(
        file.withTodo(0, file.entries[0].todo!.copy()..title = 'Plant'),
        'Retitle',
      );
      expect(session.dirty, isTrue);
      expect(await session.save(), WebworkFileSaveOutcome.saved);
      expect(_file('quest/todos.garden.todo.yaml').readAsStringSync(),
          questTodoFile.replaceFirst('title: Plant the beds', 'title: Plant'));
      expect(session.dirty, isFalse);
    });

    test('WONETESTA11-S2: a BOM and UTF-16 are written back as they were '
        '[1011]', () async {
      _file('bom.yaml').writeAsBytesSync(
          [0xEF, 0xBB, 0xBF, ...utf8.encode('todos: []\n')]);
      final utf16 = <int>[0xFF, 0xFE];
      for (final unit in 'todos: []\n'.codeUnits) {
        utf16.addAll([unit & 0xFF, unit >> 8]);
      }
      _file('wide.yaml').writeAsBytesSync(utf16);
      for (final name in ['bom.yaml', 'wide.yaml']) {
        final session = await _open(name);
        final text = WebworkTodoFile.parse(session.text)
            .withInserted(WebworkTodo(id: 'a_ajka', title: 'A'));
        session.edit(text, 'Add');
        await session.save();
        final decoded =
            tomDecodeTextBytes(_file(name).readAsBytesSync());
        expect(decoded.text, text);
        expect(decoded.encoding,
            name == 'bom.yaml'
                ? TomTextEncoding.utf8Bom
                : TomTextEncoding.utf16le);
      }
    });

    test('WONETESTA11-S3: undo and redo walk the file\'s own history, one '
        'entry per edit [1011]', () async {
      final session = await _open('quest/todos.garden.todo.yaml');
      final original = session.text;
      var file = WebworkTodoFile.parse(session.text);
      session.edit(file.withTodo(0,
          file.entries[0].todo!.copy()..status = WebworkTodoStatus.blocked),
          'Set status');
      final afterFirst = session.text;
      file = WebworkTodoFile.parse(session.text);
      session.edit(file.withoutTodo(1), 'Remove');
      expect(session.history.map((e) => e.label), ['Set status', 'Remove']);
      await session.undo();
      expect(session.text, afterFirst);
      await session.undo();
      expect(session.text, original);
      expect(session.dirty, isFalse);
      await session.redo();
      expect(session.text, afterFirst);
    });

    test('WONETESTA11-S4: a clean tab reloads a file changed on disk; a dirty '
        'one is asked, and save does not write over it [1011]', () async {
      final session = await _open('quest/todos.garden.todo.yaml');
      final changed = questTodoFile.replaceFirst('Water', 'Water well');
      _file('quest/todos.garden.todo.yaml').writeAsStringSync(changed);
      await session.checkExternal();
      expect(session.text, changed);
      expect(session.takeNotice(), 'Reloaded: changed on disk');

      session.edit('${session.text}# mine\n', 'Mine');
      _file('quest/todos.garden.todo.yaml')
          .writeAsStringSync('$changed# theirs\n');
      expect(await session.save(), WebworkFileSaveOutcome.conflict);
      expect(session.external?.theirs, '$changed# theirs\n');
      expect(_file('quest/todos.garden.todo.yaml').readAsStringSync(),
          '$changed# theirs\n');

      expect(await session.saveMerged('$changed# both\n'),
          WebworkFileSaveOutcome.saved);
      expect(_file('quest/todos.garden.todo.yaml').readAsStringSync(),
          '$changed# both\n');
    });

    test('WONETESTA11-S5: take theirs drops mine; a deleted file is marked '
        'and recreated by save [1011]', () async {
      final session = await _open('quest/todos.garden.todo.yaml');
      session.edit('${session.text}# mine\n', 'Mine');
      _file('quest/todos.garden.todo.yaml').writeAsStringSync('todos: []\n');
      await session.checkExternal();
      session.takeTheirs();
      expect(session.text, 'todos: []\n');
      expect(session.canUndo, isFalse);

      _file('quest/todos.garden.todo.yaml').deleteSync();
      await session.checkExternal();
      expect(session.deletedOnDisk, isTrue);
      expect(session.dirty, isFalse);
      expect(await session.save(), WebworkFileSaveOutcome.saved);
      expect(_file('quest/todos.garden.todo.yaml').readAsStringSync(),
          'todos: []\n');
    });

    test('WONETESTA11-S6: a large file opens read-only, a binary one does '
        'not open [1011]', () async {
      _file('big.txt').writeAsStringSync('a' * (webworkReadOnlyAbove + 1));
      _file('blob.bin').writeAsBytesSync([1, 0, 2, 0]);
      final big = await _open('big.txt');
      expect(big.readOnlyReason, contains('2 MiB'));
      expect(() => big.edit('b', 'x'), throwsStateError);
      final blob = await _open('blob.bin');
      expect(blob.state, WebworkFileSessionState.refused);
    });
  });

  group('WONETESTA11-R relocation', () {
    WebworkTodoRelocator relocator() =>
        WebworkTodoRelocator(clock: () => DateTime(2026, 10, 11, 19, 5, 3));

    test('WONETESTA11-R1: archive moves a completed todo, stamps it, journals '
        'its decisions, and is one undoable entry [1011]', () async {
      final session = await _open('quest/todos.garden.todo.yaml');
      await relocator()
          .relocate(session, 2, WebworkTodoRelocationKind.archive);

      final source = WebworkTodoFile.parse(
          _file('quest/todos.garden.todo.yaml').readAsStringSync());
      expect(source.entries.map((e) => e.id),
          ['gx1_ajka-plant', 'gx2_ajka-water']);
      expect(source.header['updated'], '2026-10-11');
      final archived = WebworkTodoFile.parse(
          _file('quest/todos-archived.garden.todo.yaml').readAsStringSync());
      expect(archived.schemaRef, '../schemas/todo.schema.json');
      expect(archived.quest, 'garden');
      expect(archived.entries.single.todo!.archived,
          DateTime.utc(2026, 10, 11));
      final journal =
          _file('quest/decisions.garden.md').readAsStringSync();
      expect(journal, startsWith('# Decisions — garden\n'));
      expect(journal, contains('`gx3_ajka-harvest` — Harvest'));
      expect(journal, contains('   - **Decided:** Mornings.'));
      expect(session.dirty, isFalse);
      expect(session.history.single.label, 'Archive `gx3_ajka-harvest`');

      await session.undo();
      expect(_file('quest/todos.garden.todo.yaml').readAsStringSync(),
          questTodoFile);
      expect(_file('quest/todos-archived.garden.todo.yaml').existsSync(),
          isFalse);
      expect(_file('quest/decisions.garden.md').existsSync(), isFalse);

      await session.redo();
      expect(_file('quest/todos-archived.garden.todo.yaml').existsSync(),
          isTrue);
    });

    test('WONETESTA11-R2: delete moves a non-completed todo into an existing '
        'sibling, keyed by id [1011]', () async {
      _file('quest/todos-deleted.garden.todo.yaml').writeAsStringSync(
          'quest: garden\ntodos:\n  - id: gx1_ajka-plant\n    title: Old\n'
          '    description: d\n    status: cancelled\n');
      final session = await _open('quest/todos.garden.todo.yaml');
      await relocator().relocate(session, 0, WebworkTodoRelocationKind.delete);
      final deleted = WebworkTodoFile.parse(
          _file('quest/todos-deleted.garden.todo.yaml').readAsStringSync());
      expect(deleted.entries, hasLength(1));
      expect(deleted.entries.single.todo!.title, 'Plant the beds');
      expect(deleted.entries.single.todo!.deleted, DateTime.utc(2026, 10, 11));
      expect(_file('quest/decisions.garden.md').existsSync(), isFalse);
    });

    test('WONETESTA11-R3: the wrong status, a sibling source and unsaved '
        'edits are refused before anything is written [1011]', () async {
      final session = await _open('quest/todos.garden.todo.yaml');
      expect(
        () => relocator()
            .relocate(session, 0, WebworkTodoRelocationKind.archive),
        throwsA(isA<WebworkTodoRelocationRefused>()),
      );
      expect(
        () => relocator()
            .relocate(session, 2, WebworkTodoRelocationKind.delete),
        throwsA(isA<WebworkTodoRelocationRefused>()),
      );
      session.edit('${session.text}# x\n', 'x');
      expect(
        () => relocator()
            .relocate(session, 2, WebworkTodoRelocationKind.archive),
        throwsStateError,
      );
      expect(_file('quest/todos-archived.garden.todo.yaml').existsSync(),
          isFalse);
      _file('quest/todos-archived.garden.todo.yaml')
          .writeAsStringSync(questTodoFile);
      final sibling = await _open('quest/todos-archived.garden.todo.yaml');
      expect(
        () => relocator()
            .relocate(sibling, 2, WebworkTodoRelocationKind.archive),
        throwsA(isA<WebworkTodoRelocationRefused>()),
      );
    });

    test('WONETESTA11-R4: an undo refuses when a file changed since [1011]',
        () async {
      final session = await _open('quest/todos.garden.todo.yaml');
      await relocator()
          .relocate(session, 2, WebworkTodoRelocationKind.archive);
      _file('quest/todos-archived.garden.todo.yaml')
          .writeAsStringSync('todos: []\n');
      expect(session.undo, throwsA(isA<WebworkFileConflict>()));
      expect(_file('quest/todos.garden.todo.yaml').readAsStringSync(),
          isNot(questTodoFile));
    });
  });

  group('WONETESTA11-V validation', () {
    final validator = WebworkTodoFileValidator(
      schemas: WebworkSchemaCache(read: (path) async {
        final f = File(path);
        return f.existsSync() ? f.readAsString() : null;
      }),
    );

    test('WONETESTA11-V1: the schema the file names is applied, and a '
        'violation lands on its todo [1011]', () async {
      final path = p.join(_dir.path, 'quest', 'todos.garden.todo.yaml');
      final ok = await validator.validate(
          WebworkTodoFile.parse(questTodoFile), path);
      expect(ok.valid, isTrue, reason: '${ok.issues}');
      expect(ok.schemaPath, p.join(_dir.path, 'schemas', 'todo.schema.json'));

      final bad = questTodoFile.replaceFirst(
          '    description: Plant the spring beds.\n', '');
      final result =
          await validator.validate(WebworkTodoFile.parse(bad), path);
      expect(result.valid, isFalse);
      expect(result.forTodo(0), isNotEmpty);
      expect(result.forTodo(1), isEmpty);
    });

    test('WONETESTA11-V2: a duplicate id and a missing schema are reported '
        '[1011]', () async {
      final dup = questTodoFile.replaceFirst('gx2_ajka-water', 'gx1_ajka-plant');
      final result = await validator.validate(
          WebworkTodoFile.parse(dup), p.join(_dir.path, 'x', 'y', 'todos.todo.yaml'));
      expect(result.forTodo(1).single.message, contains('also todo 1'));
      expect(result.note, contains('was not found'));
    });
  });
}
