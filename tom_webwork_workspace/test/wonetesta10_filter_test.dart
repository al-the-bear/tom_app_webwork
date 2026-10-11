/// wonetesta10 — D36 §4: globs, gitignore, rules with the last match
/// deciding, the built-in presets and their persisted form.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

WebworkFilterSubject _file(String path, {bool ignored = false}) =>
    WebworkFilterSubject(
      path: path,
      name: path.split('/').last,
      isDirectory: false,
      gitignored: ignored,
    );

WebworkFilterSubject _dir(String path, {bool ignored = false}) =>
    WebworkFilterSubject(
      path: path,
      name: path.split('/').last,
      isDirectory: true,
      gitignored: ignored,
    );

bool _shows(WebworkFilterPreset preset, WebworkFilterSubject s) =>
    preset.filter.evaluate(s).shown;

void main() {
  group('WONETESTA10-G globs', () {
    test('WONETESTA10-G1: * stays in a segment, ** crosses them, **/ may be '
        'empty [1011]', () {
      expect(WebworkGlob('*.md').matches('a.md'), isTrue);
      expect(WebworkGlob('*.md').matches('x/a.md'), isFalse);
      expect(WebworkGlob('**/*.md').matches('a.md'), isTrue);
      expect(WebworkGlob('**/*.md').matches('x/y/a.md'), isTrue);
      expect(WebworkGlob('**/history/**').matches('q/history/h.md'), isTrue);
      expect(WebworkGlob('**/history/**').matches('q/historyx/h.md'), isFalse);
      expect(WebworkGlob('**').matches('anything/at/all'), isTrue);
    });

    test('WONETESTA10-G2: ?, {a,b} and [...] [1011]', () {
      expect(WebworkGlob('a?.md').matches('ab.md'), isTrue);
      expect(WebworkGlob('a?.md').matches('a/.md'), isFalse);
      expect(WebworkGlob('*.{yaml,yml}').matches('c.yml'), isTrue);
      expect(WebworkGlob('*.{yaml,yml}').matches('c.json'), isFalse);
      expect(WebworkGlob('[ab]*.md').matches('b1.md'), isTrue);
      expect(WebworkGlob('[!ab]*.md').matches('b1.md'), isFalse);
    });

    test('WONETESTA10-G3: a gitignore line without a slash matches at any '
        'depth, with one it is anchored, a trailing slash is folders only, '
        'and ! re-includes [1011]', () {
      final g = WebworkGitignore.parse('', '''
# comment
*.log
/top.txt
build/
!keep.log
''');
      expect(g.verdict('a/b/x.log', isDirectory: false), isTrue);
      expect(g.verdict('keep.log', isDirectory: false), isFalse);
      expect(g.verdict('top.txt', isDirectory: false), isTrue);
      expect(g.verdict('a/top.txt', isDirectory: false), isNull);
      expect(g.verdict('x/build', isDirectory: true), isTrue);
      expect(g.verdict('x/build', isDirectory: false), isNull);
      final nested = WebworkGitignore.parse('sub', 'out/\n');
      expect(nested.verdict('sub/out', isDirectory: true), isTrue);
      expect(nested.verdict('other/out', isDirectory: true), isNull);
    });
  });

  group('WONETESTA10-F rules', () {
    test('WONETESTA10-F1: the last matching rule decides; no match shows '
        '[1011]', () {
      final filter = WebworkFilter([
        WebworkGlobRule('**', include: false),
        WebworkExtensionRule(['md'], include: true),
        WebworkGlobRule('drafts/**', include: false),
      ]);
      expect(filter.evaluate(_file('a.md')).shown, isTrue);
      expect(filter.evaluate(_file('a.txt')).shown, isFalse);
      expect(filter.evaluate(_file('drafts/a.md')).shown, isFalse);
      final verdict = filter.evaluate(_file('drafts/a.md'));
      expect(verdict.rule?.describe(), 'exclude: drafts/**');
      expect(const WebworkFilter([]).evaluate(_file('x')).shown, isTrue);
    });

    test('WONETESTA10-F2: extensions never match a folder, and `.env` has the '
        'extension env [1011]', () {
      final rule = WebworkExtensionRule(['env', '.MD'], include: true);
      expect(rule.matches(_file('.env')), isTrue);
      expect(rule.matches(_file('x.env')), isTrue);
      expect(rule.matches(_file('README.md')), isTrue);
      expect(rule.matches(_dir('notes.md')), isFalse);
    });

    test('WONETESTA10-F3: only a hidden or gitignored folder hides its '
        'subtree [1011]', () {
      final filter = WebworkFilter([
        WebworkGlobRule('**', include: false),
        const WebworkHiddenRule(show: false),
      ]);
      final dotDir = _dir('.git');
      expect(filter.hidesSubtree(dotDir, filter.evaluate(dotDir)), isTrue);
      final plain = _dir('docs');
      expect(filter.hidesSubtree(plain, filter.evaluate(plain)), isFalse);
    });

    test('WONETESTA10-F4: a filter and a preset survive their persisted form '
        '[1011]', () {
      final filter = WebworkBuiltInPresets.questFolder.filter;
      final again = WebworkFilter.decode(filter.encode());
      expect(again.encode(), filter.encode());
      final preset = WebworkFilterPreset('Mine', filter);
      expect(WebworkFilterPreset.decode(preset.encode())!.encode(),
          preset.encode());
      expect(WebworkFilterRule.decode({'rule': 'nonsense'}), isNull);
    });
  });

  group('WONETESTA10-P built-in presets', () {
    test('WONETESTA10-P1: All files hides dot entries and gitignored ones, '
        'shows todo siblings [1011]', () {
      final all = WebworkBuiltInPresets.allFiles;
      expect(_shows(all, _file('a.png')), isTrue);
      expect(_shows(all, _file('.hidden.md')), isFalse);
      expect(_shows(all, _file('x.log', ignored: true)), isFalse);
      expect(_shows(all, _file('q/todos-archived.q.todo.yaml')), isTrue);
    });

    test('WONETESTA10-P2: Text files shows the text extensions and still '
        'hides a dot folder [1011]', () {
      final text = WebworkBuiltInPresets.textFiles;
      expect(_shows(text, _file('a.md')), isTrue);
      expect(_shows(text, _file('a.dart')), isTrue);
      expect(_shows(text, _file('a.png')), isFalse);
      final git = _dir('.git');
      expect(text.filter.hidesSubtree(git, text.filter.evaluate(git)), isTrue);
    });

    test('WONETESTA10-P3: the quest preset shows the quest documents, todo '
        'files, trails and configuration, and hides archived siblings, '
        'history and dot entries — even under its later includes '
        '[1011]', () {
      final quest = WebworkBuiltInPresets.questFolder;
      for (final shown in [
        'q/overview.q.md',
        'q/quest-notes.q.md',
        'q/todos.q.todo.yaml',
        'q/session-todo.mbp.q.todo.yaml',
        'q/live-trail.md',
        'q/config.yaml',
        'q/secrets.env',
      ]) {
        expect(_shows(quest, _file(shown)), isTrue, reason: shown);
      }
      for (final hidden in [
        'q/todos-archived.q.todo.yaml',
        'q/session-todo-deleted.mbp.q.todo.yaml',
        'q/history/history.md',
        'q/image.png',
        'q/notes.txt',
      ]) {
        expect(_shows(quest, _file(hidden)), isFalse, reason: hidden);
      }
      // A dot folder hides everything inside it, so the walk never reaches
      // `.hidden/inside.md` — even though `**/*.md` would show the file.
      final dot = _dir('.hidden');
      expect(quest.filter.hidesSubtree(dot, quest.filter.evaluate(dot)), isTrue);
    });

    test('WONETESTA10-P4: the quest preset names no folder — every glob '
        'starts at any depth [1011]', () {
      for (final rule in WebworkBuiltInPresets.questFolder.filter.rules) {
        if (rule is WebworkGlobRule) {
          expect(rule.glob.pattern, startsWith('**'), reason: '$rule');
        }
      }
    });
  });
}
