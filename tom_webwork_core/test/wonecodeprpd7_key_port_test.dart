/// wonecodeprpd7 — the shell's P8 key surface is typed on a KDBX-free port.
///
/// `WebworkKeyController` used to hold a `TomKdbxKeyProvider`, a class that
/// keeps the KDBX layer's `Credentials` and is exported only from
/// `tom_webwork_kdbx.dart`. So every build of the shell linked the KDBX layer
/// (`tom_kdbx_store` and the library under it), the browser build included,
/// whatever it registered. Seam S26 keeps KDBX behind a non-default entry
/// point precisely so a composition root can choose not to link it, and the
/// shell's own types took that choice away. (The browser root has since
/// chosen to link it — kpass2 — which is the choice this keeps a root's.)
///
/// The port is [TomKeyRegistry], stated in [TomKeyMaterial]; the KDBX
/// provider is one binding of it and [TomMemoryKeyRegistry] the other.
/// Three groups: the two bindings behave alike through the port, the KDBX one
/// still opens containers, and — the claim the change exists for — the shell
/// does not reach the KDBX layer, while the roots that chose it do.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';

import '../tool/package_seams.dart';

const locator = 'mem:/vault/handbook.webwork.kdbx';
const material = TomKeyMaterial(passphrase: 'correct horse');

void main() {
  group('WONECODEPRPD7 the port, under both bindings', () {
    final bindings = <String, TomKeyRegistry Function()>{
      'memory': TomMemoryKeyRegistry.new,
      'kdbx': TomKdbxKeyProvider.new,
    };

    for (final MapEntry(key: name, value: create) in bindings.entries) {
      test('1-$name: default and per-file keys register and clear [0929]',
          () {
        final registry = create();
        expect(registry.hasDefault, isFalse);
        expect(registry.hasOverrideFor(locator), isFalse);

        registry.registerDefault(material);
        registry.registerKeyFor(locator, material);
        expect(registry.hasDefault, isTrue);
        expect(registry.hasOverrideFor(locator), isTrue);

        registry.removeKeyFor(locator);
        registry.registerDefault(null);
        expect(registry.hasOverrideFor(locator), isFalse);
        expect(registry.hasDefault, isFalse);
      });

      test('2-$name: a second scope is empty and of the same binding [0929]',
          () {
        final registry = create()..registerDefault(material);
        final scope = registry.newScope();
        expect(scope, isNot(same(registry)));
        expect(scope.runtimeType, registry.runtimeType);
        expect(scope.hasDefault, isFalse);
      });

      test('3-$name: unresolvable material is refused, in one sentence '
          '[0929]', () {
        const unread = TomKeyMaterial(keyFileLocator: '/keys/a.key');
        final registry = create();
        expect(
          () => registry.registerKeyFor(locator, unread),
          throwsA(isA<StateError>().having((e) => e.message, 'message',
              contains('has not been read'))),
        );
        expect(
          () => registry.registerDefault(const TomKeyMaterial()),
          throwsA(isA<StateError>().having((e) => e.message, 'message',
              contains('needs a passphrase'))),
        );
        expect(registry.hasDefault, isFalse);
        expect(registry.hasOverrideFor(locator), isFalse);
      });
    }
  });

  group('WONECODEPRPD7 the KDBX binding still opens what it is given', () {
    test('4: material registered through the port opens a container written '
        'under it [0929]', () async {
      final bytes = await KdbxFormat()
          .create(material.toCredentials(), 'probe')
          .save();

      final TomKeyRegistry port = TomKdbxKeyProvider();
      port.registerKeyFor(locator, material);

      final opened =
          await (port as TomKdbxKeyProvider).open(KdbxFormat(), locator, bytes);
      expect(opened.body.meta.databaseName.get(), 'probe');
    });
  });

  group('WONECODEPRPD7 a conditional import is a dependency', () {
    test('5: directiveUris yields the alternative and keeps scanning [0929]',
        () {
      const source = '''
import 'a.dart';
import 'stub.dart'
    if (dart.library.js_interop) 'web.dart'
    if (dart.library.io) 'io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart'
    show Credentials;

class X {}
''';
      expect(directiveUris(source).toList(), [
        'a.dart',
        'stub.dart',
        'web.dart',
        'io.dart',
        'package:tom_kdbx_store/tom_kdbx_store.dart',
      ]);
    });
  });

  group('WONECODEPRPD7 what a build links', () {
    final root = resolveWebworkRoot(Directory.current.path);
    String at(String package, String path) => p.join(root, package, path);

    /// The files of [closure] that are the KDBX side of core, and the leaves
    /// that name `package:tom_kdbx_store`, the one package Webwork reaches KDBX
    /// through, or `package:tom_kpasslib`, the library under it.
    ({List<String> files, List<String> leaves}) kdbxReach(
      Map<String, Set<String>> closure,
    ) {
      final kdbxDir = at('tom_webwork_core', p.join('lib', 'src', 'kdbx'));
      final barrel = at('tom_webwork_core', p.join('lib', 'tom_webwork_kdbx.dart'));
      return (
        files: [
          for (final file in closure.keys)
            if (file == barrel || p.isWithin(kdbxDir, file))
              p.relative(file, from: root),
        ],
        leaves: [
          for (final entry in closure.entries)
            for (final uri in entry.value)
              if (uri.startsWith('package:tom_kpasslib/') ||
                  uri.startsWith('package:tom_kdbx_store/'))
                '${p.relative(entry.key, from: root)} -> $uri',
        ],
      );
    }

    test('6: the browser root reaches the KDBX layer from its own files, as '
        'its kpass2 decision has it [1113]', () {
      final closure = siblingImportClosureOf(
        at('tom_webwork_web', p.join('lib', 'main.dart')),
        root,
        followPrefix: 'tom_webwork_',
      );
      // Anti-vacuity: the walk crossed into the shell and into core, and
      // reached the key controller this change retyped.
      expect(closure.keys, contains(at('tom_webwork_core',
          p.join('lib', 'tom_webwork_core.dart'))));
      expect(closure.keys, contains(at('tom_webwork_ui',
          p.join('lib', 'src', 'keys', 'key_controller.dart'))));

      final reach = kdbxReach(closure);
      expect(reach.files, isNotEmpty,
          reason: 'the browser root registers the KDBX codec (kpass2)');
      // The link is the root's choice, made in the root: the key controller
      // the root hands a KDBX provider to stays typed on the port.
      expect(
        reach.leaves.where((l) => l.startsWith('tom_webwork_ui')),
        isEmpty,
        reason: 'the shell itself links the KDBX layer',
      );
    });

    test('7: nor does the shell, or any content-type package [0929]', () {
      for (final package in [
        'tom_webwork_ui',
        'tom_webwork_documents',
        'tom_webwork_spreadsheets',
        'tom_webwork_todos',
        'tom_webwork_calendars',
        // The composition package both roots call: it registers editors and
        // decides nothing about formats, so it stays KDBX-free.
        'tom_webwork_views',
      ]) {
        final barrel = at(package, p.join('lib', '$package.dart'));
        expect(File(barrel).existsSync(), isTrue, reason: '$package has moved');
        final reach = kdbxReach(
          siblingImportClosureOf(barrel, root, followPrefix: 'tom_webwork_'),
        );
        expect(reach.files, isEmpty, reason: '$package links the KDBX side');
        expect(reach.leaves, isEmpty, reason: '$package links the KDBX layer');
      }
    });

    test('8: the desktop root does — the walk can see a KDBX link [0929]', () {
      // The control for 7: a walk that could not find KDBX anywhere would
      // pass it by blindness.
      final reach = kdbxReach(siblingImportClosureOf(
        at('tom_webwork_app', p.join('lib', 'main.dart')),
        root,
        followPrefix: 'tom_webwork_',
      ));
      expect(reach.files, isNotEmpty);
      expect(reach.leaves, isNotEmpty);
    });
  });
}
