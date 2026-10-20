/// The `ai` settings group's `nodePath`: absent means "discover", and only a
/// set path is written.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  group('woneqrb4 the ai settings group carries nodePath', () {
    test('WONEQRB4-16: absent is "discover", and only a set path is written',
        () {
      expect(WebworkAiSettings.defaults.nodePath, isNull);
      expect(WebworkAiSettings.decode('').nodePath, isNull);
      expect(WebworkAiSettings.decode('enabled: false').encode(),
          isNot(contains('nodePath')));
      const set = WebworkAiSettings(nodePath: '/x/node');
      expect(set.encode(), startsWith('nodePath: '));
      expect(set.toMap(), {'nodePath': '/x/node'});
      expect(WebworkAiSettings.decode(set.encode()), set);
    });

    test('WONEQRB4-17: a blank path is "discover", not an executable called '
        '""; a non-string is refused', () {
      expect(WebworkAiSettings.decode('nodePath: "  "').nodePath, isNull);
      expect(WebworkAiSettings.decode('nodePath: " /x/node "').nodePath,
          '/x/node');
      expect(
        () => WebworkAiSettings.decode('nodePath: 7'),
        throwsA(isA<WebworkFormatException>()),
      );
    });

    test('WONEQRB4-18: copyWith can clear the path back to discovery', () {
      const set = WebworkAiSettings(nodePath: '/x/node');
      expect(set.copyWith(enabled: false).nodePath, '/x/node',
          reason: 'a change that is not the path leaves it alone');
      expect(set.copyWith(nodePath: null).nodePath, isNull);
      expect(set.withFolderEnabled('a/', false).nodePath, '/x/node');
      expect(set == const WebworkAiSettings(), isFalse);
    });
  });
}
