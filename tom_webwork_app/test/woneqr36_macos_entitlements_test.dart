/// woneqr36 item 8 — D3 §1.4 on macOS.
///
/// The macOS build is sandboxed and **ad-hoc signed** (`CODE_SIGN_IDENTITY =
/// "-"`). flutter_secure_storage's default, the data-protection keychain,
/// needs a `keychain-access-groups` entitlement, and Xcode refuses that
/// entitlement on an ad-hoc signed build ("has entitlements that require
/// signing with a development certificate"). So the entitlements declare no
/// access group, and `WebworkPlatformSecretStore` asks for the login keychain
/// (`usesDataProtectionKeychain: false`, tested in tom_webwork_desktop,
/// WONEQR36-B23). These tests keep the two halves of that decision together:
/// an access group added here without a signing identity breaks the release
/// build, and the sandbox must stay on in both configurations.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final project =
      File('macos/Runner.xcodeproj/project.pbxproj').readAsStringSync();
  final adHoc = !project.contains('DEVELOPMENT_TEAM');

  for (final name in ['DebugProfile', 'Release']) {
    test(
        'WONEQR36-B28 ($name): the sandboxed build declares no keychain '
        'access group while it is ad-hoc signed [1002]', () {
      final plist =
          File('macos/Runner/$name.entitlements').readAsStringSync();
      expect(plist, contains('<key>com.apple.security.app-sandbox</key>'));
      if (adHoc) {
        expect(plist, isNot(contains('keychain-access-groups')),
            reason: 'Xcode refuses this entitlement without a development '
                'certificate; the secret store uses the login keychain');
      }
    });
  }

  test(
      'WONEQR36-B29: the macOS runner answers the protected-copy methods on '
      'the clipboard channel, with the concealed marker [1002]', () {
    final runner =
        File('macos/Runner/MainFlutterWindow.swift').readAsStringSync();
    expect(runner, contains('"tom_webwork_app/clipboard"'));
    expect(runner, contains('"placeConcealed"'));
    expect(runner, contains('"clearIfUnchanged"'));
    expect(runner, contains('org.nspasteboard.ConcealedType'));
  });
}
