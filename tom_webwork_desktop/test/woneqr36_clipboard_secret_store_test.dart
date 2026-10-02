/// woneqr36 items 5 and 8 — the desktop bindings.
///
/// Item 5 — D3 §6: `WebworkDesktopClipboardPort` marks a protected copy
/// concealed through the macOS runner and clears it by the pasteboard's change
/// count; without the runner, and on Linux and Windows, it falls back to the
/// portable text comparison over Flutter's clipboard.
///
/// Item 8 — D3 §1.3/§1.4: `WebworkPlatformSecretStore` against
/// flutter_secure_storage's method channel, answered by the test.
///
/// No real clipboard and no real keychain is touched: both channels are
/// answered here.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';

const _secureChannel =
    MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

/// The system clipboard as `SystemChannels.platform` sees it.
class _PlatformClipboard {
  String? text;
  final calls = <String>[];

  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    switch (call.method) {
      case 'Clipboard.setData':
        text = (call.arguments as Map)['text'] as String?;
        return null;
      case 'Clipboard.getData':
        return text == null ? null : {'text': text};
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late _PlatformClipboard platform;
  setUp(() {
    platform = _PlatformClipboard();
    messenger.setMockMethodCallHandler(
        SystemChannels.platform, platform.handle);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(webworkClipboardChannel, null);
    messenger.setMockMethodCallHandler(_secureChannel, null);
  });

  group('WONEQR36 desktop clipboard', () {
    test(
        'WONEQR36-B20: on macOS the runner places the value concealed and the '
        'clear is by change count — a later copy of the same text survives '
        '[1002]', () async {
      var changeCount = 41;
      final runner = <MethodCall>[];
      messenger.setMockMethodCallHandler(webworkClipboardChannel,
          (call) async {
        runner.add(call);
        switch (call.method) {
          case 'placeConcealed':
            return ++changeCount;
          case 'clearIfUnchanged':
            final count = (call.arguments as Map)['changeCount'];
            if (count != changeCount) return false;
            changeCount++;
            return true;
        }
        return null;
      });
      const port = WebworkDesktopClipboardPort(platform: 'macos');

      final receipt = await port.placeConcealed('hunter2');
      expect(receipt?.generation, 42);
      expect(runner.single.arguments, {'text': 'hunter2'});
      expect(platform.calls, isEmpty,
          reason: 'the runner placed it; Flutter\'s clipboard was not used');
      expect(await port.clearIfHolding(receipt!), isTrue);
      expect(runner.last.arguments, {'changeCount': 42});

      // The same text placed again by somebody else is a new change count.
      final second = await port.placeConcealed('hunter2');
      changeCount++; // the user copied over it
      expect(await port.clearIfHolding(second!), isFalse);
    });

    test(
        'WONEQR36-B21: a macOS host whose runner does not answer, and a Linux '
        'or Windows host, get the portable text comparison [1002]', () async {
      for (final os in ['macos', 'linux', 'windows']) {
        platform.text = null;
        const port = WebworkDesktopClipboardPort(platform: 'macos');
        final chosen =
            os == 'macos' ? port : WebworkDesktopClipboardPort(platform: os);
        final receipt = await chosen.placeConcealed('token-$os');
        expect(receipt?.generation, isNull, reason: os);
        expect(platform.text, 'token-$os');

        platform.text = 'mine';
        expect(await chosen.clearIfHolding(receipt!), isFalse, reason: os);
        expect(platform.text, 'mine');

        platform.text = 'token-$os';
        expect(await chosen.clearIfHolding(receipt), isTrue, reason: os);
        expect(platform.text, isEmpty);
      }
    });

    testWidgets(
        'WONEQR36-B22: the service over the desktop port clears after the '
        'preference delay, on the test binding\'s fake clock [1002]',
        (tester) async {
      // The binding's fake clock drives the real Timer the service arms by
      // default.
      final clip = WebworkProtectedClipboard(
        port: const WebworkDesktopClipboardPort(platform: 'linux'),
        clearAfter: () => const WebworkRoamingPreferences(
          clipboardClearSeconds: 12,
        ).clipboardClearAfter,
      );
      await clip.copy('secret');
      expect(platform.text, 'secret');
      await tester.pump(const Duration(seconds: 11));
      expect(platform.text, 'secret');
      await tester.pump(const Duration(seconds: 1));
      expect(platform.text, isEmpty);
    });
  });

  group('WONEQR36 platform secret store', () {
    test(
        'WONEQR36-B23: WebworkPlatformSecretStore writes, reads and deletes '
        'one prefixed entry through flutter_secure_storage\'s channel [1002]',
        () async {
      final keychain = <String, String>{};
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(_secureChannel, (call) async {
        calls.add(call);
        final args = (call.arguments as Map).cast<String, Object?>();
        switch (call.method) {
          case 'write':
            keychain[args['key']! as String] = args['value']! as String;
            return null;
          case 'read':
            return keychain[args['key']! as String];
          case 'delete':
            keychain.remove(args['key']);
            return null;
        }
        return null;
      });
      // The options the plugin sends are chosen by the target platform.
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const store = WebworkPlatformSecretStore();

      expect(await store.read('h1'), isNull,
          reason: 'a miss is an answer, not an error (§1.4)');
      await store.write('h1', 'master-key');
      expect(keychain, {'${WebworkPlatformSecretStore.keyPrefix}h1': 'master-key'});
      expect(await store.read('h1'), 'master-key');
      await store.delete('h1');
      expect(keychain, isEmpty);

      expect(calls.map((c) => c.method), ['read', 'write', 'read', 'delete']);
      for (final call in calls) {
        final options = (call.arguments as Map)['options'] as Map;
        expect(options['usesDataProtectionKeychain'], 'false',
            reason: 'the ad-hoc signed sandboxed build has no keychain '
                'access group, so the data-protection keychain refuses '
                'every call (-34018)');
      }
    });

    test(
        'WONEQR36-B24: a keychain failure surfaces as the platform error, so '
        'the bootstrap can tell it from a miss [1002]', () async {
      messenger.setMockMethodCallHandler(_secureChannel, (call) async {
        throw PlatformException(
            code: 'Unexpected security result code',
            message: 'Code: -34018, Message: A required entitlement '
                "isn't present.");
      });
      const store = WebworkPlatformSecretStore(
        storage: FlutterSecureStorage(),
      );
      await expectLater(store.read('h1'), throwsA(isA<PlatformException>()));
    });
  });
}
