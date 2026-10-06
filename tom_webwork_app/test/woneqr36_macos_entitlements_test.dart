/// woneqr36 item 8, woneqrb4, woneqrb8 — D3 §1.4 and §5 on macOS.
///
/// The macOS build is **ad-hoc signed** (`CODE_SIGN_IDENTITY = "-"`) and
/// **not sandboxed**. flutter_secure_storage's default, the data-protection
/// keychain, needs a `keychain-access-groups` entitlement, and Xcode refuses
/// that entitlement on an ad-hoc signed build ("has entitlements that require
/// signing with a development certificate"). So the entitlements declare no
/// access group, and `WebworkPlatformSecretStore` asks for the login keychain
/// (`usesDataProtectionKeychain: false`, tested in tom_webwork_desktop,
/// WONEQR36-B23). The App Sandbox is declared **off** in both files
/// (woneqrb4): the standalone AI transport runs the user's Node from `~/.nvm`
/// and reaches the network, and Webwork opens arbitrary folders and runs
/// unrestricted scripts — see D3 §5. These tests keep the halves of those two
/// decisions together: an access group added here without a signing identity
/// breaks the release build, and a sandbox switched back on breaks GitHub,
/// remembered folders and Node at once.
///
/// WONEQRB8-1 reads the *packaged* app, when one exists, so what `codesign`
/// embedded is what the files say.
// TEST-DEADLINE: WONEQRB8-1 runs `codesign` twice; each returns in well under a second.
@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final project =
      File('macos/Runner.xcodeproj/project.pbxproj').readAsStringSync();
  final adHoc = !project.contains('DEVELOPMENT_TEAM');

  for (final name in ['DebugProfile', 'Release']) {
    test(
        'WONEQR36-B28 ($name): the build declares the App Sandbox off and no '
        'keychain access group while it is ad-hoc signed [1005]', () {
      final plist =
          File('macos/Runner/$name.entitlements').readAsStringSync();
      expect(
          plist,
          matches(RegExp(
              r'<key>com\.apple\.security\.app-sandbox</key>\s*<false/>')),
          reason: 'woneqrb4: the sandbox is declared off, not merely absent');
      expect(
          plist,
          isNot(matches(RegExp(
              r'<key>com\.apple\.security\.app-sandbox</key>\s*<true/>'))));
      if (adHoc) {
        expect(plist, isNot(contains('keychain-access-groups')),
            reason: 'Xcode refuses this entitlement without a development '
                'certificate; the secret store uses the login keychain');
      }
    });
  }

  final packaged = _packagedApp();
  test(
      'WONEQRB8-1: the packaged release app is signed with the App Sandbox '
      'off, and its hardened-runtime flag is what the project states [1005]',
      () {
    final app = packaged!;
    final entitlements = Process.runSync(
        'codesign', ['-d', '--entitlements', '-', '--xml', app.path]);
    expect(entitlements.exitCode, 0, reason: '${entitlements.stderr}');
    final xml = entitlements.stdout as String;
    expect(
        xml,
        isNot(matches(RegExp(
            r'<key>com\.apple\.security\.app-sandbox</key>\s*<true/>'))),
        reason: 'the sandbox would keep the build from GitHub, remembered '
            'folders and Node (D3 §5)');

    // `codesign -dv` reports the signature's flags on stderr, e.g.
    // `flags=0x2(adhoc)` or `flags=0x10000(runtime)`.
    final described = Process.runSync('codesign', ['-dv', app.path]);
    final flags = RegExp(r'flags=0x[0-9a-f]+\(([^)]*)\)')
            .firstMatch(described.stderr as String)
            ?.group(1)
            ?.split(',') ??
        const <String>[];
    if (adHoc) expect(flags, contains('adhoc'));
    // The hardened runtime is **not** enabled on this ad-hoc build, and the
    // test pins that to the project rather than asserting it either way: a
    // hardened ad-hoc app enforces library validation, which refuses the
    // ad-hoc signed Flutter frameworks beside it ("mapped file has no Team ID
    // and is not a platform binary"), so the flag comes with the signing
    // identity, together with the keychain access group (D3 §5).
    final hardened = project.contains('ENABLE_HARDENED_RUNTIME = YES');
    expect(flags.contains('runtime'), hardened,
        reason: 'ENABLE_HARDENED_RUNTIME in project.pbxproj and the '
            'signature disagree; flags were $flags');
  },
      skip: !Platform.isMacOS
          ? 'the packaged app is a macOS bundle'
          : packaged == null
              ? 'no packaged release build under build/macos — run '
                  '`dart run tool/package_app.dart macos` first'
              : null);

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

/// The release `.app` a `flutter build macos --release` left, or null.
Directory? _packagedApp() {
  final products = Directory('build/macos/Build/Products/Release');
  if (!products.existsSync()) return null;
  for (final entity in products.listSync()) {
    if (entity is Directory && entity.path.endsWith('.app')) return entity;
  }
  return null;
}
