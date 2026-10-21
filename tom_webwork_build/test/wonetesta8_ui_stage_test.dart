/// wonetesta8 — the `:ui` stage: the golden suites and the UI flows, run by
/// hand on macOS and skipped with a reason elsewhere, found by their tags.
/// That a tag counts only from an annotation, and that a skip is counted
/// apart in the summary, are `package:tom_build_base/ci.dart`'s, tested there.
library;

import 'package:test/test.dart';
import 'package:tom_build_base/ci.dart';
import 'package:tom_webwork_build/tom_webwork_build.dart';

void main() {
  group('WONETESTA8 the :ui stage', () {
    test('WONETESTA8-1: :all takes :ui on macOS only, after :licences; named '
        'on its own it runs on any host [1011]', () {
      List<String> resolve(List<String> names, String host) => resolveCiStages(
        names,
        stages: webworkCiStages,
        inAll: webworkCiInAll(host: host),
      );
      final mac = resolve(['all'], 'macos');
      expect(mac, contains('ui'));
      expect(mac.indexOf('ui'), mac.indexOf('licences') + 1);
      expect(resolve(['all'], 'linux'), isNot(contains('ui')));
      expect(resolve(['all'], 'windows'), isNot(contains('ui')));
      expect(resolve(['ui'], 'linux'), ['ui']);
      expect(webworkCiStageDescriptions['ui'], contains('macOS'));
    });

    test('WONETESTA8-2: the UI packages are found by the tags their tests '
        'declare [1011]', () {
      final ws = WebworkCiWorkspace.find();
      final ui = {for (final e in ws.uiPackages().entries) e.key.name: e.value};
      expect(ui['tom_webwork_app'], ['golden', 'ui-flow']);
      expect(ui.containsKey('tom_webwork_core'), isFalse);
      expect(
        ui.containsKey('tom_webwork_build'),
        isFalse,
        reason: 'its own test quotes the annotation in a string',
      );
      expect(ws.uiTagsOf(ws.package('tom_webwork_core')), isEmpty);
    });
  });
}
