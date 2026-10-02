/// woneqr31 — the D32 §6.1 AST cache is sized by the D3 §1.2 `scripting`
/// settings group.
///
/// §6.1 makes the cache bounded and its size "configurable through the D3
/// settings registry". The group that already says how scripts run on this
/// machine is where that number lives, beside the per-profile narrowings, as
/// one top-level key: `astCacheCapacity`.
///
/// It is a **settings-layer** key only. The same codec reads a document's
/// `preferences.scripting` group, and a document has no business sizing a
/// process-local cache on the machine that opens it — so the document binding
/// rejects the key rather than ignoring it, the same way it rejects the
/// execution-consent key: a value that is accepted and then has no effect looks
/// like a working setting.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-00000000a310';

void main() {
  group('WONEQR31 the AST cache capacity setting', () {
    test('WONEQR31-S1: an empty group means the default of 32 [1002]', () {
      expect(ScriptingPermissionSet.defaultAstCacheCapacity, 32);
      expect(ScriptingPermissionSet.empty.astCacheCapacity, isNull,
          reason: 'omission is the neutral element, not a stored default');
      expect(ScriptingPermissionSet.empty.effectiveAstCacheCapacity, 32);
    });

    test('WONEQR31-S2: the key round-trips through the fragment [1002]', () {
      final set = ScriptingPermissionSet.fromMap({
        'astCacheCapacity': 8,
        'agent': {'timeoutMs': 5000},
      });
      expect(set.astCacheCapacity, 8);
      expect(set.effectiveAstCacheCapacity, 8);
      expect(set.isEmpty, isFalse);

      final fragment = set.encode();
      expect(fragment, contains('astCacheCapacity: 8'));
      final back = ScriptingPermissionSet.decode(fragment);
      expect(back, set);
      expect(back.astCacheCapacity, 8);
      expect(back.forProfile(ScriptProfile.agent).timeout,
          const Duration(seconds: 5),
          reason: 'a top-level key beside the profiles must not cost them');
    });

    test('WONEQR31-S3: only a positive integer is a capacity [1002]', () {
      for (final bad in <Object?>[0, -1, '32', 2.5, true]) {
        expect(
          () => ScriptingPermissionSet.fromMap({'astCacheCapacity': bad}),
          throwsA(isA<WebworkFormatException>()),
          reason: '$bad',
        );
      }
    });

    test('WONEQR31-S4: narrowing a profile keeps the capacity [1002]', () {
      final set = ScriptingPermissionSet.empty
          .withAstCacheCapacity(4)
          .withProfile(ScriptProfile.full,
              const WebworkScriptPermissionsNarrowing(dcliBridges: false));
      expect(set.astCacheCapacity, 4);
      expect(set.forProfile(ScriptProfile.full).dcliBridges, isFalse);
      expect(set.withAstCacheCapacity(null).astCacheCapacity, isNull);
      expect(set.withAstCacheCapacity(null) == set, isFalse,
          reason: 'equality covers the capacity');
    });

    test('WONEQR31-S5: a document cannot size the cache [1002]', () {
      final document = WebworkDocument(rootId: idRoot)
        ..attachSection(WebworkSection(
            id: idRoot, headline: 'Root', type: WebworkSectionType.container));
      document.updatePreferences(
          WebworkPreferences.scriptingGroup, {'astCacheCapacity': 4});
      expect(
        () => document.scriptingPermissions,
        throwsA(isA<WebworkFormatException>().having((e) => e.message,
            'message', contains('astCacheCapacity'))),
        reason: 'a process-local cache is sized by the machine that runs it, '
            'never by a document it happens to open',
      );
    });

    test('WONEQR31-S6: storing a settings set on a document drops the '
        'capacity [1002]', () {
      final document = WebworkDocument(rootId: idRoot)
        ..attachSection(WebworkSection(
            id: idRoot, headline: 'Root', type: WebworkSectionType.container));
      document.setScriptingPermissions(ScriptingPermissionSet.fromMap({
        'astCacheCapacity': 4,
        'agent': {'timeoutMs': 5000},
      }));
      final stored = document.scriptingPermissions;
      expect(stored.astCacheCapacity, isNull);
      expect(stored.forProfile(ScriptProfile.agent).timeout,
          const Duration(seconds: 5));
    });
  });
}
