/// D36 §7.4: archive and delete as **relocation** — a todo moves to the
/// file's `-archived` or `-deleted` sibling, stamped with the date, and a
/// completed todo's decisions are copied to the quest's decisions journal.
///
/// The order is the workspace tooling's: target first, then the journal, then
/// the source. A failure between them leaves the todo in both files, which a
/// second attempt reconciles because the target is keyed by id; source first
/// would fail the other way, with the todo in neither. Unlike the tooling,
/// the act is undoable: it is one entry in the source file's history, and the
/// undo puts all three files back — refusing, rather than guessing, when any
/// of them changed on disk since.
library;

import 'package:path/path.dart' as p;
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import '../file_tree.dart';
import '../text/file_session.dart';
import '../text/text_codec.dart';
import 'decisions_journal.dart';
import 'todo_file.dart';
import 'yaml_emit.dart';

/// Which sibling a todo moves to.
enum WebworkTodoRelocationKind {
  archive('archived', 'Archive'),
  delete('deleted', 'Delete');

  const WebworkTodoRelocationKind(this.stamp, this.verb);

  /// The sibling suffix and the key stamped on the moved todo.
  final String stamp;
  final String verb;
}

/// A relocation the file or the todo does not allow.
class WebworkTodoRelocationRefused implements Exception {
  WebworkTodoRelocationRefused(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The sibling of [fileName] for [kind]: the first dot-segment suffixed.
String webworkTodoSiblingName(String fileName, WebworkTodoRelocationKind kind) {
  final dot = fileName.indexOf('.');
  return dot == -1
      ? '$fileName-${kind.stamp}'
      : '${fileName.substring(0, dot)}-${kind.stamp}'
          '${fileName.substring(dot)}';
}

/// Moves todos out of a file into its siblings.
class WebworkTodoRelocator {
  WebworkTodoRelocator({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// Why [index] of [file] (named [fileName]) cannot be relocated by
  /// [kind], or null when it can.
  static String? refusal(
    WebworkTodoFile file,
    String fileName,
    int index,
    WebworkTodoRelocationKind kind,
  ) {
    final name = WebworkTodoFileName.parse(fileName);
    if (name != null && name.sibling != WebworkTodoFileSibling.live) {
      return 'This is an archived or deleted todo file; its todos stay here.';
    }
    final todo = file.entries[index].todo;
    final completed = todo?.status == WebworkTodoStatus.completed;
    return switch (kind) {
      WebworkTodoRelocationKind.archive when !completed =>
        'Only a completed todo is archived.',
      WebworkTodoRelocationKind.delete when completed =>
        'A completed todo is archived, not deleted.',
      _ => null,
    };
  }

  /// Relocates todo [index] of [session]'s file by [kind]. The session must
  /// hold no unsaved edits: the act writes the file. Records the act in the
  /// session's history.
  Future<void> relocate(
    WebworkFileSession session,
    int index,
    WebworkTodoRelocationKind kind,
  ) async {
    if (session.dirty) {
      throw StateError('Save or discard the unsaved edits first.');
    }
    final tree = session.tree;
    final source = WebworkTodoFile.parse(session.text);
    final fileName = p.posix.basename(session.path);
    final refused = refusal(source, fileName, index, kind);
    if (refused != null) throw WebworkTodoRelocationRefused(refused);
    final entry = source.entries[index];
    final now = _clock();
    final date = WebworkTodo.encodeDate(now);
    final dir = p.posix.dirname(session.path);
    String inDir(String name) => dir == '.' ? name : '$dir/$name';

    // Target: keyed by id, so a re-run after an interruption replaces.
    final targetPath = inDir(webworkTodoSiblingName(fileName, kind));
    final block = source.blockWith(index, kind.stamp, date);
    final targetBefore = await _readOrNull(tree, targetPath);
    final String targetText;
    var encoding = WebworkTextEncoding.utf8;
    if (targetBefore == null) {
      targetText = _newSibling(source, date) + block;
    } else {
      final decoded = webworkDecodeTextBytes(targetBefore.bytes);
      if (!decoded.encoding.writable) {
        throw WebworkTodoRelocationRefused(
            '$targetPath is not UTF-8 or UTF-16; it is not written.');
      }
      encoding = decoded.encoding;
      var target = WebworkTodoFile.parse(decoded.text);
      final existing = target.entryFor(entry.id);
      var at = target.entries.length;
      if (existing != null) {
        at = existing.index;
        target = WebworkTodoFile.parse(target.withoutTodo(existing.index));
      }
      target = WebworkTodoFile.parse(target.withInsertedBlock(block, at: at));
      targetText = target.withFileKey('updated', date);
    }

    // The journal, for a completed todo with decisions (archive only).
    final todo = entry.todo;
    String? journalPath;
    WebworkFileContent? journalBefore;
    String? journalText;
    if (kind == WebworkTodoRelocationKind.archive &&
        todo != null &&
        todo.decisions.isNotEmpty) {
      final quest =
          source.quest ?? WebworkTodoFileName.parse(fileName)?.quest;
      if (quest != null && quest.isNotEmpty) {
        journalPath = inDir(webworkDecisionsJournalName(quest));
        journalBefore = await _readOrNull(tree, journalPath);
        final current = journalBefore == null
            ? webworkDecisionsJournalHeader(quest)
            : webworkDecodeTextBytes(journalBefore.bytes).text;
        journalText = current + webworkDecisionJournalEntry(todo, now);
      }
    }

    final sourceBefore = WebworkFileContent(
      webworkEncodeText(session.text, session.encoding),
      session.revision!,
    );
    final sourceText = WebworkTodoFile.parse(source.withoutTodo(index))
        .withFileKey('updated', date);

    // The writes, target first.
    final targetAfter = await tree.write(
        targetPath, webworkEncodeText(targetText, encoding),
        expected: targetBefore?.revision);
    WebworkFileRevision? journalAfter;
    if (journalPath != null) {
      journalAfter = await tree.write(
          journalPath, webworkEncodeText(journalText!, WebworkTextEncoding.utf8),
          expected: journalBefore?.revision);
    }
    final sourceBytes = webworkEncodeText(sourceText, session.encoding);
    final WebworkFileRevision sourceAfter;
    try {
      sourceAfter = await tree.write(session.path, sourceBytes,
          expected: session.revision);
    } on WebworkFileConflict {
      await _restore(tree, targetPath, targetBefore, targetAfter);
      if (journalPath != null) {
        await _restore(tree, journalPath, journalBefore, journalAfter!);
      }
      rethrow;
    }

    final targetBytes = webworkEncodeText(targetText, encoding);
    final journalBytes = journalText == null
        ? null
        : webworkEncodeText(journalText, WebworkTextEncoding.utf8);
    var sourceNow = sourceAfter;
    var targetNow = targetAfter;
    var journalNow = journalAfter;
    final label = '${kind.verb} `${entry.id}`';
    session.recordDiskAct(
      WebworkFileDiskAct(
        label,
        undo: () async {
          await _expect(tree, session.path, sourceNow);
          await _expect(tree, targetPath, targetNow);
          if (journalPath != null) await _expect(tree, journalPath, journalNow);
          await _restore(tree, targetPath, targetBefore, targetNow);
          if (journalPath != null) {
            await _restore(tree, journalPath, journalBefore, journalNow!);
          }
          final rev = await tree.write(session.path, sourceBefore.bytes,
              expected: sourceNow);
          sourceNow = rev;
          return WebworkFileContent(sourceBefore.bytes, rev);
        },
        redo: () async {
          await _expect(tree, session.path, sourceNow);
          targetNow = await tree.write(targetPath, targetBytes,
              expected: targetBefore?.revision);
          if (journalPath != null) {
            journalNow = await tree.write(journalPath, journalBytes!,
                expected: journalBefore?.revision);
          }
          final rev = await tree.write(session.path, sourceBytes,
              expected: sourceNow);
          sourceNow = rev;
          return WebworkFileContent(sourceBytes, rev);
        },
      ),
      WebworkFileContent(sourceBytes, sourceAfter),
    );
  }

  /// A new sibling's header: the source's schema line, its quest, the date.
  static String _newSibling(WebworkTodoFile source, String date) {
    final nl = source.newline;
    final out = StringBuffer();
    final schema = source.schemaRef;
    if (schema != null) out.write('# yaml-language-server: \$schema=$schema$nl');
    if (source.quest != null) {
      out.write('quest: ${webworkYamlScalar(source.quest!)}$nl');
    }
    out.write('created: ${webworkYamlScalar(date)}$nl');
    out.write('updated: ${webworkYamlScalar(date)}$nl');
    out.write('todos:$nl');
    return out.toString();
  }

  static Future<WebworkFileContent?> _readOrNull(
      WebworkFileTree tree, String path) async {
    if (await tree.stat(path) == null) return null;
    return tree.read(path);
  }

  /// Refuses when [path] is no longer the revision this act left it at.
  static Future<void> _expect(
      WebworkFileTree tree, String path, WebworkFileRevision? revision) async {
    final now = await _readOrNull(tree, path);
    if (now?.revision != revision) {
      throw WebworkFileConflict(path, now?.revision);
    }
  }

  /// Puts [path] back as [before] — or removes it, when the act created it.
  static Future<void> _restore(
    WebworkFileTree tree,
    String path,
    WebworkFileContent? before,
    WebworkFileRevision written,
  ) async {
    if (before == null) {
      await tree.deletePermanently(path);
    } else {
      await tree.write(path, before.bytes, expected: written);
    }
  }
}
