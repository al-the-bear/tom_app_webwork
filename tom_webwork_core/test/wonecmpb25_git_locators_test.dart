/// A `git:` locator's repository is everything before `::` — a URL full of
/// `/` — and its path inside the repository is everything after. Every rule
/// that reads a locator's folder must cut there, not at the last `/`, or a
/// document at the root of `git:https://host/repo.git::doc` would belong to
/// the folder `git:https://host`.
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const repo = 'git:https://git.example.org/team/notes.git';
const local = 'git:file:///Users/me/notes/';

void main() {
  group('WONECMPB25 git locators', () {
    test('WONECMPB25-1: two documents in one repository and branch refer to '
        'each other relatively, and the relative form resolves back', () {
      const from = '$repo#main::plans/2026/q1.webwork.zip';
      const to = '$repo#main::shared/terms.webwork.zip';
      final relative = webworkRelativeLocator(from: from, to: to);
      expect(relative, '../../shared/terms.webwork.zip');
      expect(webworkAbsoluteLocator(base: from, ref: relative), to);
    });

    test('WONECMPB25-2: a document at the repository root is relative to its '
        'neighbours too', () {
      const from = '$local::a.webwork.zip';
      const to = '$local::b/c.webwork.zip';
      final relative = webworkRelativeLocator(from: from, to: to);
      expect(relative, 'b/c.webwork.zip');
      expect(webworkAbsoluteLocator(base: from, ref: relative), to);
    });

    test('WONECMPB25-3: another branch, another repository or another scheme '
        'is named absolutely', () {
      const from = '$repo#main::a.webwork.zip';
      expect(
        webworkRelativeLocator(from: from, to: '$repo#drafts::b.webwork.zip'),
        '$repo#drafts::b.webwork.zip',
      );
      expect(
        webworkRelativeLocator(from: from, to: '$local::b.webwork.zip'),
        '$local::b.webwork.zip',
      );
      expect(
        webworkRelativeLocator(from: from, to: 'github:o/r/b.webwork.zip'),
        'github:o/r/b.webwork.zip',
      );
    });

    test('WONECMPB25-4: a document\'s annotation scope is its folder inside '
        'the repository, and the repository root for one at the root', () {
      expect(
        WebworkAnnotationScope.forDocument(
          '$repo#main::plans/q1.webwork.zip',
        ).folder,
        '$repo#main::plans',
      );
      expect(
        WebworkAnnotationScope.forDocument('$repo::q1.webwork.zip').folder,
        '$repo::',
      );
      expect(
        WebworkAnnotationScope.forDocument(
          '$local::b/handbook.webwork/',
        ).folder,
        '$local::b',
      );
    });

    test('WONECMPB25-5: a server repository and a folder repository are the '
        'git backend, distinct from GitHub\'s', () {
      expect(webworkLocatorBackend('$repo::a.webwork.zip'), 'git');
      expect(webworkLocatorBackend('$local::a.webwork.zip'), 'git');
      expect(webworkLocatorBackend('github:o/r/a.webwork.zip'), 'github');
    });

    test('WONECMPB25-6: a collaboration file joins a root scope as a path in '
        'the repository', () {
      final scope = WebworkAnnotationScope.forDocument('$repo::q1.webwork.zip');
      expect(
        WebworkCollaborationForm.kdbx.locatorIn(scope.folder),
        '$repo::collaboration.webwork.kdbx',
      );
    });

    test('WONECMPB25-7: a git commit is by the identity\'s display name, '
        'else its author id, else Webwork; never by an invented address', () {
      expect(
        webworkGitCommitter(
          const TomIdentity(displayName: ' Ada ', authorId: 'ada'),
        ),
        (name: 'Ada', email: ''),
      );
      expect(
        webworkGitCommitter(
          const TomIdentity(displayName: '', authorId: 'ada'),
        ),
        (name: 'ada', email: ''),
      );
      expect(webworkGitCommitter(TomIdentity.unknown), (
        name: 'Webwork',
        email: '',
      ));
      expect(webworkGitCommitter(null), (name: 'Webwork', email: ''));
    });
  });
}
