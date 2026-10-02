/// woneqr36 items 5 and 7.
///
/// Item 5 — D3 §6: a copied protected value is cleared after
/// `clipboardClearSeconds` (default 30 s), only while the clipboard still
/// holds it, and a later protected copy supersedes an earlier one. Run with a
/// fake clock and a fake clipboard.
///
/// Item 7 — D3 §1.1: the device and user scopes hold disjoint keys by design,
/// so no layered resolver exists for keys that never collide. Read from the
/// sources, so a key added to either scope is checked without editing this
/// test.
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// A clipboard that can be written by "another app" behind the service's back.
class FakeClipboard implements WebworkClipboardPort {
  String? text;
  int generation = 0;
  final placed = <String>[];
  bool refuse = false;

  void userCopies(String value) {
    text = value;
    generation++;
  }

  @override
  Future<WebworkClipboardReceipt?> placeConcealed(String value) async {
    if (refuse) return null;
    placed.add(value);
    userCopies(value);
    return WebworkClipboardReceipt(value, generation: generation);
  }

  @override
  Future<bool> clearIfHolding(WebworkClipboardReceipt receipt) async {
    if (generation != receipt.generation) return false;
    text = null;
    generation++;
    return true;
  }
}

/// A clock the test advances by hand.
class FakeClock {
  Duration now = Duration.zero;
  final _timers = <_FakeTimer>[];

  Timer create(Duration delay, void Function() callback) {
    final timer = _FakeTimer(now + delay, callback);
    _timers.add(timer);
    return timer;
  }

  Future<void> advance(Duration by) async {
    now += by;
    for (final timer in List.of(_timers)) {
      if (timer.isActive && timer.due <= now) {
        timer.fire();
      }
    }
    // Let the clear the timer started run to completion.
    await Future<void>.delayed(Duration.zero);
  }
}

class _FakeTimer implements Timer {
  final Duration due;
  final void Function() _callback;
  bool _active = true;

  _FakeTimer(this.due, this._callback);

  void fire() {
    _active = false;
    _callback();
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}

void main() {
  group('WONEQR36 protected clipboard', () {
    late FakeClipboard clipboard;
    late FakeClock clock;
    var preferences = WebworkRoamingPreferences.defaults;

    WebworkProtectedClipboard service() => WebworkProtectedClipboard(
          port: clipboard,
          clearAfter: () => preferences.clipboardClearAfter,
          timer: clock.create,
        );

    setUp(() {
      clipboard = FakeClipboard();
      clock = FakeClock();
      preferences = WebworkRoamingPreferences.defaults;
    });

    test(
        'WONEQR36-B14: a copied value is cleared after the default 30 s and '
        'not a moment before [1002]', () async {
      final copy = await service().copy('hunter2');
      expect(copy.placed, isTrue);
      expect(copy.clearAfter, const Duration(seconds: 30));
      expect(clipboard.placed, ['hunter2']);

      await clock.advance(const Duration(seconds: 29));
      expect(clipboard.text, 'hunter2');
      await clock.advance(const Duration(seconds: 1));
      expect(clipboard.text, isNull);
    });

    test(
        'WONEQR36-B15: what the user copied since is left alone — the clear '
        'runs only while the clipboard still holds the copied value [1002]',
        () async {
      final clip = service();
      await clip.copy('hunter2');
      await clock.advance(const Duration(seconds: 10));
      clipboard.userCopies('a shopping list');
      await clock.advance(const Duration(seconds: 30));
      expect(clipboard.text, 'a shopping list');
      expect(clip.isArmed, isFalse);
    });

    test(
        'WONEQR36-B16: the delay is the clipboardClearSeconds preference, '
        'read at copy time; a second copy supersedes the first [1002]',
        () async {
      preferences = preferences.copyWith(clipboardClearSeconds: 10);
      final clip = service();
      await clip.copy('first');
      await clock.advance(const Duration(seconds: 5));
      preferences = preferences.copyWith(clipboardClearSeconds: 20);
      final second = await clip.copy('second');
      expect(second.clearAfter, const Duration(seconds: 20));

      // The first copy's 10 s pass: its clear must not take the second value.
      await clock.advance(const Duration(seconds: 6));
      expect(clipboard.text, 'second');
      await clock.advance(const Duration(seconds: 14));
      expect(clipboard.text, isNull);
    });

    test(
        'WONEQR36-B17: clearNow clears a held value at once; a refused copy '
        'arms nothing [1002]', () async {
      final clip = service();
      await clip.copy('token');
      expect(await clip.clearNow(), isTrue);
      expect(clipboard.text, isNull);
      expect(clip.isArmed, isFalse);

      clipboard
        ..refuse = true
        ..userCopies('mine');
      final refused = await clip.copy('never placed');
      expect(refused.placed, isFalse);
      expect(clip.isArmed, isFalse);
      await clock.advance(const Duration(minutes: 1));
      expect(clipboard.text, 'mine');
    });

    test(
        'WONEQR36-B18: clipboardClearSeconds round-trips through the '
        'preferences fragment, is omitted at its default, and refuses a '
        'clear that would never run [1002]', () {
      expect(WebworkRoamingPreferences.defaults.encode(), isEmpty);
      final ten = WebworkRoamingPreferences.defaults
          .copyWith(clipboardClearSeconds: 10);
      expect(ten.encode(), contains('clipboardClearSeconds: 10'));
      expect(WebworkRoamingPreferences.decode(ten.encode()), ten);
      expect(WebworkRoamingPreferences.decode(ten.encode())
          .clipboardClearAfter, const Duration(seconds: 10));
      for (final bad in ['0', '-5', '2.5', '"30"']) {
        expect(
          () => WebworkRoamingPreferences.decode('clipboardClearSeconds: $bad'),
          throwsA(isA<WebworkFormatException>()),
          reason: bad,
        );
      }
    });
  });

  test(
      'WONEQR36-B19: D3 §1.1 — no key appears in both the device scope and '
      'the user scope (group names and fragment keys) [1002]', () {
    final src = Directory(p.join('lib', 'src'));
    final constant = RegExp(r"static const (\w+) =\s*'([A-Za-z][\w.-]*)';");

    final device = <String>{
      for (final match in constant.allMatches(
          File(p.join(src.path, 'settings', 'device_settings.dart'))
              .readAsStringSync()))
        if (match.group(1)!.endsWith('Key')) match.group(2)!,
    };
    expect(device, containsAll([
      WebworkDeviceSettings.settingsKeyHandleKey,
      WebworkDeviceSettings.diagnosticsLogPathKey,
      WebworkDeviceSettings.cacheQuotaBytesKey,
      WebworkDeviceSettings.formulaBackendKey,
    ]));

    // Every file that names a D3 §1.2 group contributes its group name and
    // every string constant beside it — an over-approximation of the keys its
    // fragment can hold, which only makes the check stricter.
    final user = <String>{};
    final groupFiles = <String>[];
    for (final file in src.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      if (!source.contains('static const groupName')) continue;
      groupFiles.add(file.path);
      for (final match in constant.allMatches(source)) {
        user.add(match.group(2)!);
      }
    }
    expect(groupFiles, isNotEmpty);
    expect(user, containsAll([
      WebworkRoamingPreferences.groupName,
      WebworkSyncSettings.groupName,
      WebworkStorageLocation.groupName,
      'clipboardClearSeconds',
    ]));

    expect(device.intersection(user), isEmpty,
        reason: 'D3 §1.1: the scopes hold disjoint keys, so precedence '
            'between them never has to be resolved');
  });
}
