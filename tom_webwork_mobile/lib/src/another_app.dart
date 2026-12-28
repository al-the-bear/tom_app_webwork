/// *Open in another app* on a phone or tablet (OR-12: there is no office
/// editor on a phone): a file section's file is handed to another app over a
/// copy in the app's hand-over folder, and a changed copy comes back.
///
/// - **Android:** the copy goes out as a content URI the other app may write
///   to (`ACTION_EDIT` with a write grant, else `ACTION_VIEW`), through the
///   platform's chooser. An app that saves into the URI writes the copy
///   itself, and the change is read back when Webwork comes to the
///   foreground again.
/// - **iOS:** the copy goes out through the *Open in* menu; the other app
///   works on its own copy, so the changed file comes back through the
///   document picker (*Take back a changed copy*).
///
/// The native halves are `MainActivity.kt` and `AppDelegate.swift`, on the
/// channel [webworkAnotherAppChannel].
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:uuid/uuid.dart';

import 'texts.dart';

/// This application's own texts.
TomTexts get _texts => webworkMobileTexts();

/// The channel of the native halves.
const webworkAnotherAppChannel = MethodChannel(
  'tom_webwork_mobile/another_app',
);

/// Opens [path] (a file of the hand-over folder, of type [mimeType]) in
/// another app the user picks, titled [title]; throws a [StateError] in the
/// app's words when no app on the device takes it.
typedef WebworkOpenFileInAnotherApp = Future<void> Function(
  String path,
  String mimeType,
  String title,
);

/// The native *Open in another app*, over [webworkAnotherAppChannel].
Future<void> webworkOpenFileInAnotherApp(
  String path,
  String mimeType,
  String title,
) => _call('openFile', {
  'path': path,
  'mimeType': mimeType,
  'title': title,
}, name: p.basename(path));

/// Opens [uri] (a link of a document a PDF shows) with the platform's
/// handler: what the PDF editor's `openExternal` calls on a phone.
Future<void> webworkMobileOpenUri(Uri uri) =>
    _call('openUri', {'uri': '$uri'}, name: '$uri');

Future<void> _call(
  String method,
  Map<String, String> arguments, {
  required String name,
}) async {
  try {
    await webworkAnotherAppChannel.invokeMethod<void>(method, arguments);
  } on PlatformException catch (error) {
    if (error.code == 'noApp') {
      throw StateError(
        _texts.text('files.noAppMessage.text', params: {'name': name}),
      );
    }
    rethrow;
  }
}

/// The copies handed to other apps, watched for changes: each time the
/// application comes back to the foreground ([checkReturned]) a copy whose
/// bytes changed is passed to the callback it was handed over with.
///
/// The copies live in [folder] — the app's cache on Android, which its
/// FileProvider shares (`res/xml/handover_paths.xml`), its temporary folder
/// on iOS — and are removed by [dispose]; a start clears what a previous run
/// left ([clear]).
class WebworkHandover with WidgetsBindingObserver {
  WebworkHandover({
    required this.folder,
    this.open = webworkOpenFileInAnotherApp,
    this.uuid = const Uuid(),
    WidgetsBinding? binding,
  }) : _binding = binding ?? WidgetsBinding.instance {
    _binding.addObserver(this);
  }

  /// Where the copies are written.
  final String folder;

  /// The native hand-over; a test passes its own.
  final WebworkOpenFileInAnotherApp open;

  /// Names each copy's own folder.
  final Uuid uuid;

  final WidgetsBinding _binding;
  final _watched = <String, _Watched>{};

  /// The copies being watched, by path.
  Iterable<String> get watched => _watched.keys;

  /// Removes every copy of [folder].
  static Future<void> clear(String folder) async {
    final directory = Directory(folder);
    if (directory.existsSync()) await directory.delete(recursive: true);
  }

  /// Writes [file] into a folder of its own under [folder] and hands it to
  /// another app; with [changed], the copy is watched and every change is
  /// passed to it. Answers the copy's path.
  Future<String> handOver(
    WebworkAttachmentFile file, {
    void Function(Uint8List bytes)? changed,
  }) async {
    final name = file.name.isEmpty ? 'file' : p.basename(file.name);
    final path = p.join(folder, uuid.v4(), name);
    final copy = File(path);
    await copy.parent.create(recursive: true);
    await copy.writeAsBytes(file.bytes, flush: true);
    if (changed != null) {
      _watched[path] = _Watched(Uint8List.fromList(file.bytes), changed);
    }
    try {
      await open(
        path,
        file.mimeType,
        _texts.text('files.anotherAppTitleText.label', params: {'name': name}),
      );
    } catch (_) {
      _watched.remove(path);
      await copy.parent.delete(recursive: true);
      rethrow;
    }
    return path;
  }

  /// Reads every watched copy and passes each that changed since it was
  /// last read to its callback.
  Future<void> checkReturned() async {
    for (final MapEntry(key: path, value: watched) in [..._watched.entries]) {
      final copy = File(path);
      if (!copy.existsSync()) continue;
      final bytes = await copy.readAsBytes();
      if (_same(bytes, watched.last)) continue;
      watched.last = bytes;
      watched.changed(bytes);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(checkReturned());
  }

  /// Stops watching and removes the copies.
  Future<void> dispose() async {
    _binding.removeObserver(this);
    _watched.clear();
    await clear(folder);
  }

  static bool _same(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class _Watched {
  _Watched(this.last, this.changed);

  Uint8List last;
  final void Function(Uint8List bytes) changed;
}

/// The mobile root's file actions: the desktop's ([WebworkFileActions]) over
/// the app's own folder, and the round trip through another app
/// ([WebworkAnotherAppActions]) over [handover].
class WebworkMobileFileActions extends WebworkFileActions
    implements WebworkAnotherAppActions {
  WebworkMobileFileActions(
    super.app, {
    required super.pickers,
    required super.newDocumentTitle,
    required super.saveAsTitle,
    required this.handover,
    super.forgetting,
  });

  /// The copies handed to other apps.
  final WebworkHandover handover;

  @override
  Future<void> openInAnotherApp(
    WebworkAttachmentFile file, {
    required void Function(Uint8List bytes) changed,
  }) => handover.handOver(file, changed: changed);

  /// Through the platform's document picker, a file of [file]'s extension.
  @override
  Future<Uint8List?> takeBackChangedCopy(WebworkAttachmentFile file) async {
    final extension = p.extension(file.name).replaceFirst('.', '');
    final picked = await pickers.readFile(
      label: _texts.text(
        'files.takeBackLabelText.label',
        params: {'name': file.name},
      ),
      extensions: [if (extension.isNotEmpty) extension.toLowerCase()],
      mimeTypes: [file.mimeType],
    );
    return picked?.bytes;
  }
}
