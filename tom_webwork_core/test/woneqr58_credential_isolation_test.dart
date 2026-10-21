/// woneqr58 (3) — S15: a credential group never reaches a shell-exposed
/// surface and is never written into a synced document.
///
/// S15 asks for the KDBX credential store's isolation rules — never
/// shell-exposed, never logged, never roamed into a synced document — to be
/// enforced **centrally**. B31-18…27 and W12-21 hold the *registry* half (the
/// store knows no group name); WONEPRPC109-3 holds "never logged" for one
/// failure. Nothing held the isolation itself, so this file does, in two
/// halves:
///
/// * **Behaviour.** Secrets with a sentinel value are put into all three
///   credential groups (`tokens`, `keys`, `locations`), and everything a
///   settings surface, a diagnostic or a document can be built from is read
///   back and searched for the sentinel.
/// * **Reach.** The trees that make up the shell-exposed surfaces — the shell
///   and its settings panel and notices, the AI context, the agent tools,
///   diagnostics — and the trees that write a synced document name none of the
///   accessors that hand a secret out. A surface that cannot name the
///   accessor cannot show what it returns, which is the central enforcement
///   S15 asks for stated as a property of the import graph.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../tool/package_seams.dart' show resolveWebworkRoot;

const sentinel = 'S15-sentinel-7f3a9c';

/// The surfaces a person or a model can see, and the writers of a synced
/// document — relative to the webwork root.
const shellExposedTrees = <String, String>{
  'tom_webwork_ui/lib/src/shell': 'the shell, its settings panel and notices',
  'tom_webwork_ui/lib/src/ai': 'the AI panel',
  'tom_webwork_ai/lib': 'the AI provider and what it sends',
  'tom_webwork_core/lib/src/ai': 'the AI context assembler',
  'tom_webwork_core/lib/src/agents': 'the agent tools',
  'tom_webwork_core/lib/src/diagnostics': 'diagnostics and notices',
};

const documentWriterTrees = <String, String>{
  'tom_webwork_core/lib/src/model': 'the document model',
  'tom_webwork_core/lib/src/yaml': 'the document codec',
  'tom_webwork_core/lib/src/serialize': 'the serialize visitor',
  'tom_webwork_core/lib/src/scripting': 'the DOM',
  'tom_webwork_core/lib/src/ops': 'the document operations',
};

/// Every way this codebase hands a credential's secret out, and the types
/// that hold one. A surface naming none of them has no secret to show.
final secretAccessors = <String, RegExp>{
  'TomToken.secret': RegExp(r'\.secret\b'),
  'tokenFor': RegExp(r'\btokenFor\s*\('),
  'TomKeyMaterial.passphrase': RegExp(r'\.passphrase\b'),
  'TomKeyMaterial.keyFileBytes': RegExp(r'\.keyFileBytes\b'),
  'loadDefaultKey': RegExp(r'\bloadDefaultKey\s*\('),
  'loadCollaborationDefaultKey': RegExp(r'\bloadCollaborationDefaultKey\s*\('),
  'loadOverrides': RegExp(r'\bloadOverrides\s*\('),
  'TomKdbxTokenStore': RegExp(r'\bTomKdbxTokenStore\b'),
  'TomKdbxKeyStore': RegExp(r'\bTomKdbxKeyStore\b'),
  'TomSecretStore': RegExp(r'\bTomSecretStore\b'),
  'KdbxKeyCommon.PASSWORD': RegExp(r'\bKdbxKeyCommon\.PASSWORD\b'),
  'ProtectedValue': RegExp(r'\bProtectedValue\b'),
};

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final credentials = Credentials(ProtectedValue.fromString('settings-pw'));

  /// A settings container holding a sentinel secret in every credential
  /// group, and an ordinary location that points at the token's host.
  Future<TomKdbxSettingsStore> populated() async {
    final settings = TomKdbxSettingsStore.create(KdbxFormat(), credentials,
      namespace: webworkSettingsNamespace);
    TomKdbxTokenStore(settings).put(
      const TomToken(
        host: 'github.com',
        secret: sentinel,
        account: 'al-the-bear',
      ),
    );
    final keys = TomKdbxKeyStore(settings);
    await keys.saveDefaultKey(const TomKeyMaterial(passphrase: sentinel));
    await keys.saveCollaborationDefaultKey(
      const TomKeyMaterial(passphrase: sentinel),
    );
    await keys.saveOverride(
      'github:al-the-bear/handbook',
      const TomKeyMaterial(passphrase: sentinel),
    );
    TomKdbxLocationStore(settings).put(
      const TomStorageLocation(
        displayName: 'Handbook',
        locator: 'github:al-the-bear/handbook',
      ),
    );
    return settings;
  }

  group(
    'WONEQR58-3 S15 — what a surface can be built from carries no secret',
    () {
      test('WONEQR58-3a: the settings panel\'s values — listings, locators, '
          'locations and every group fragment — hold no secret', () async {
        final settings = await populated();
        // The secret is there to be found: the test is not vacuous.
        expect(
          (await TomKdbxTokenStore(
            settings,
          ).tokenFor('github.com'))!.secret,
          sentinel,
        );

        final listings = TomKdbxTokenStore(settings).listings;
        expect(listings, hasLength(1));
        final shown = [
          for (final listing in listings) ...[
            listing.toString(),
            listing.host,
            '${listing.account}',
          ],
          ...TomKdbxKeyStore(settings).overriddenLocators,
          for (final location in TomKdbxLocationStore(settings).locations)
            '${location.displayName} ${location.locator} $location',
          for (final group in settings.groupNames) ...[
            group,
            '${settings.readFragment(group)}',
          ],
        ];
        for (final value in shown) {
          expect(value, isNot(contains(sentinel)));
        }
        // A location carries no Password of its own: its credential is the
        // host's token, so the secret has one home (D3 §1.3).
        for (final entry in settings.entries(
          TomStorageLocation.groupName,
        )) {
          expect(
            entry.getString(KdbxKeyCommon.PASSWORD)?.getText() ?? '',
            isEmpty,
          );
        }
      });

      test('WONEQR58-3b: diagnostics and notices — a token and its failures '
          'stringify and log without the secret', () {
        const token = TomToken(
          host: 'github.com',
          secret: sentinel,
          account: 'al-the-bear',
        );
        const rejected = TomTokenRejectedException(
          'github:al-the-bear/handbook',
          'github.com',
          'the remote refused the credential',
          cause: token,
        );
        final logged = [
          token.toString(),
          rejected.toString(),
          const TomTokenRequiredException('github.com').toString(),
          jsonEncode(
            TomDiagnosticEvent(
              operation: 'sync.commit',
              level: TomDiagnosticLevel.error,
              fields: tomFailureFields(rejected),
            ).toMap(),
          ),
          jsonEncode(tomFailureFields(token)),
          TomKeyMaterial(passphrase: sentinel).toString(),
        ];
        for (final line in logged) {
          expect(line, isNot(contains(sentinel)), reason: line);
        }
      });

      test('WONEQR58-3c: a synced document — no credential group is a '
          'preference a document can be given, and the document written '
          'beside a populated settings container carries no secret', () async {
        await populated();
        const credentialGroups = [
          TomKdbxTokenStore.groupName,
          TomKdbxKeyStore.groupName,
          TomStorageLocation.groupName,
        ];
        expect(
          WebworkPreferences.knownGroups.intersection(credentialGroups.toSet()),
          isEmpty,
        );

        const idRoot = '00000000-0000-4000-8000-000000005801';
        final document = WebworkDocument(rootId: idRoot)
          ..attachSection(
            WebworkSection(
              id: idRoot,
              headline: 'Root',
              type: WebworkSectionType.container,
            ),
          );
        for (final group in credentialGroups) {
          expect(
            () => document.updatePreferences(group, {'github.com': sentinel}),
            throwsArgumentError,
            reason: '"$group" is not a document preference',
          );
        }
        expect(
          jsonEncode(webworkEncodeDocumentSnapshot(document)),
          isNot(contains(sentinel)),
        );

        // The one settings group that roams with the user is closed: it refuses
        // a key it does not define, so a credential cannot ride along in it.
        for (final key in ['tokens', 'secret', 'github.com']) {
          expect(
            () => WebworkRoamingPreferences.fromMap({key: sentinel}),
            throwsA(isA<WebworkFormatException>()),
            reason: key,
          );
        }
      });

      test('WONEQR58-3d: the agent tools name no credential — no tool, and no '
          'argument of one, asks for or returns a secret', () {
        final words = RegExp(
          r'token|secret|passphrase|password|credential|apikey|api_key',
          caseSensitive: false,
        );
        for (final tool in webworkAgentTools.tools) {
          expect(words.hasMatch(tool.name), isFalse, reason: tool.name);
          for (final argument in tool.arguments.arguments) {
            expect(
              words.hasMatch(argument.name),
              isFalse,
              reason: '${tool.name}.${argument.name}',
            );
          }
        }
      });
    },
  );

  group(
    'WONEQR58-3 S15 — no shell-exposed surface names a secret accessor',
    () {
      /// The library files of [tree], comments stripped.
      Map<String, String> sources(String tree) {
        final dir = Directory(p.join(webworkRoot, tree));
        return {
          if (dir.existsSync())
            for (final file in dir.listSync(recursive: true).whereType<File>())
              if (file.path.endsWith('.dart'))
                p.relative(file.path, from: webworkRoot): stripDartComments(
                  file.readAsStringSync(),
                ),
        };
      }

      List<String> reach(Map<String, String> trees) => [
        for (final tree in trees.keys)
          for (final entry in sources(tree).entries)
            for (final accessor in secretAccessors.entries)
              if (accessor.value.hasMatch(entry.value))
                '${entry.key} names ${accessor.key} (${trees[tree]})',
      ];

      test('WONEQR58-3e: the shell, its settings panel and notices, the AI '
          'context, the agent tools and diagnostics', () {
        for (final tree in shellExposedTrees.keys) {
          expect(sources(tree), isNotEmpty, reason: '$tree moved or emptied');
        }
        expect(reach(shellExposedTrees), isEmpty);
      });

      test('WONEQR58-3f: the code that writes a synced document', () {
        for (final tree in documentWriterTrees.keys) {
          expect(sources(tree), isNotEmpty, reason: '$tree moved or emptied');
        }
        expect(reach(documentWriterTrees), isEmpty);
      });

      test(
        'WONEQR58-3g: anti-vacuity — every accessor is still named somewhere '
        'in the product, so none of the patterns has gone stale',
        () async {
          // The key material and the secret-store port are tom_core_settings',
          // the KDBX stores tom_kdbx_store's; their sources count as the
          // product's, found where each resolves.
          final sharedLibs = [
            for (final barrel in const [
              'package:tom_core_settings/tom_core_settings.dart',
              'package:tom_kdbx_store/tom_kdbx_store.dart',
            ])
              File.fromUri(
                (await Isolate.resolvePackageUri(Uri.parse(barrel)))!,
              ).parent,
          ];
          final everywhere = [
            for (final lib in sharedLibs)
              for (final file in lib.listSync(recursive: true).whereType<File>())
                if (file.path.endsWith('.dart'))
                  stripDartComments(file.readAsStringSync()),
            for (final pubspec in packagesIn(webworkRoot))
              if (pubspec.name.startsWith('tom_webwork_') &&
                  Directory(p.join(pubspec.directory, 'lib')).existsSync())
                for (final file in Directory(
                  p.join(pubspec.directory, 'lib'),
                ).listSync(recursive: true).whereType<File>())
                  if (file.path.endsWith('.dart'))
                    stripDartComments(file.readAsStringSync()),
          ];
          for (final accessor in secretAccessors.entries) {
            expect(
              everywhere.any(accessor.value.hasMatch),
              isTrue,
              reason: '${accessor.key} matches nothing — renamed?',
            );
          }
        },
      );

      test(
        'WONEQR58-3h: negative control — the same walk finds a planted read',
        () {
          const planted =
              'String show(TomToken t) => t.secret;\n'
              'Future<Object?> k(store) => store.loadDefaultKey();\n';
          final hits = [
            for (final accessor in secretAccessors.entries)
              if (accessor.value.hasMatch(planted)) accessor.key,
          ];
          expect(hits, ['TomToken.secret', 'loadDefaultKey']);
        },
      );
    },
  );
}
