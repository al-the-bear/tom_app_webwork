/// The mobile root's files (D3 §5, phone and tablet): local documents live in
/// the app's own documents folder (on iOS visible in the Files app, on
/// Android in the app's storage), chosen in the app with
/// [WebworkSandboxBrowser]; a file from elsewhere — a key file, an import —
/// comes through the platform's document picker (`file_selector`), read.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' as picker;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:tom_credentials_ui/tom_credentials_ui.dart' show TomKeyFile;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_host_ui/tom_host_ui.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'another_app.dart';
import 'texts.dart';

/// This application's own texts.
TomTexts get _texts => webworkMobileTexts();

/// What [WebworkSandboxBrowser] asks for.
enum WebworkSandboxPick {
  /// A document: a `.webwork.zip` or `.webwork.kdbx` file, or a `.webwork`
  /// folder bundle.
  document,

  /// A folder.
  folder,

  /// A folder and a file name to write.
  save,
}

/// The extensions a Webwork document file ends with.
const _documentFileExtensions = ['.webwork.zip', '.webwork.kdbx'];

/// The extension of a folder bundle.
const _bundleExtension = '.webwork';

/// [WebworkHostFiles] of a phone or tablet: the app's documents folder
/// ([root]) browsed in the app, the platform's document picker for files from
/// elsewhere, the plain-text clipboard, and no print pipeline.
class WebworkSandboxFiles implements WebworkHostFiles {
  WebworkSandboxFiles({
    required this.root,
    required this.context,
    this.handover,
  });

  /// The copies handed to other apps; null where no app is reached (a test
  /// of the browser).
  final WebworkHandover? handover;

  /// The app's documents folder: every local document lives below it.
  final String root;

  /// The context the browser is shown from, read when it is shown.
  final BuildContext? Function() context;

  Future<String?> _browse(
    WebworkSandboxPick pick, {
    String? initialDirectory,
    String? suggestedName,
  }) async {
    final context = this.context();
    if (context == null || !context.mounted) return null;
    return showWebworkSandboxBrowser(
      context,
      root: root,
      pick: pick,
      initialDirectory: initialDirectory,
      suggestedName: suggestedName,
    );
  }

  @override
  Future<String?> openContainerFile({String? initialDirectory}) =>
      _browse(WebworkSandboxPick.document, initialDirectory: initialDirectory);

  @override
  Future<String?> directory({String? initialDirectory}) =>
      _browse(WebworkSandboxPick.folder, initialDirectory: initialDirectory);

  @override
  Future<String?> saveLocation({
    required String suggestedName,
    String? initialDirectory,
  }) => _browse(
    WebworkSandboxPick.save,
    initialDirectory: initialDirectory,
    suggestedName: suggestedName,
  );

  /// A phone runs no executables (no AI transport on a phone or tablet).
  @override
  Future<String?> executable() async => null;

  /// Through the platform's document picker: a key file may come from
  /// anywhere the user keeps it.
  @override
  Future<TomKeyFile?> keyFile() async {
    final file = await picker.openFile();
    if (file == null) return null;
    return TomKeyFile(locator: file.name, bytes: await file.readAsBytes());
  }

  /// Through the platform's document picker, any file: iOS filters by type
  /// identifiers, not extensions, so the extension is checked here.
  @override
  Future<WebworkAttachmentFile?> readFile({
    required String label,
    required List<String> extensions,
    List<String> mimeTypes = const [],
  }) async {
    final file = await picker.openFile();
    if (file == null) return null;
    final extension = p.extension(file.name).replaceFirst('.', '');
    if (extensions.isNotEmpty &&
        !extensions.contains(extension.toLowerCase())) {
      throw StateError(
        _texts.text(
          'files.wrongKindMessage.text',
          params: {'name': file.name, 'kinds': extensions.join(', ')},
        ),
      );
    }
    return WebworkAttachmentFile(
      name: file.name,
      mimeType: file.mimeType ?? 'application/octet-stream',
      bytes: await file.readAsBytes(),
    );
  }

  /// Into the app's documents folder, where the user picks; the file shows
  /// in the Files app (iOS) and the app's storage (Android).
  @override
  Future<String?> writeFile({
    required String suggestedName,
    required Uint8List bytes,
    String? label,
    List<String> extensions = const [],
    List<String> mimeTypes = const [],
  }) async {
    final path = await _browse(
      WebworkSandboxPick.save,
      suggestedName: suggestedName,
    );
    if (path == null) return null;
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }

  /// Hands [file] to another app the user picks ([WebworkHandover]),
  /// without taking a copy back (an attachment that is no file section).
  @override
  Future<void> openExternally(WebworkAttachmentFile file) async {
    final handover = this.handover;
    if (handover == null) {
      throw StateError(
        _texts.text('files.noAppMessage.text', params: {'name': file.name}),
      );
    }
    await handover.handOver(file);
  }

  @override
  TomPrintHtml? get printHtml => null;

  /// The plain text alone: a phone's clipboard carries no HTML flavour the
  /// app can place.
  @override
  TomPlaceOnClipboard get placeOnClipboard => _placePlainText;

  static Future<TomClipboardPlacement> _placePlainText({
    required String html,
    required String text,
  }) async {
    final receipt = await const TomFlutterClipboardPort().placeConcealed(text);
    return receipt == null
        ? TomClipboardPlacement.failed
        : TomClipboardPlacement.plainTextOnly;
  }
}

/// Shows the browser over the app's documents folder [root]: answers the
/// picked path, or null when cancelled.
Future<String?> showWebworkSandboxBrowser(
  BuildContext context, {
  required String root,
  required WebworkSandboxPick pick,
  String? initialDirectory,
  String? suggestedName,
}) {
  final start =
      initialDirectory != null && p.isWithin(root, initialDirectory) ||
          initialDirectory == root
      ? initialDirectory!
      : root;
  return showDialog<String>(
    context: context,
    builder: (context) => webworkInPackageScope(
      webworkMobilePackage,
      () => WebworkSandboxBrowser(
        root: root,
        start: start,
        pick: pick,
        suggestedName: suggestedName,
      ),
    ),
  );
}

/// The app's documents folder as a list: its folders to go into, and — by
/// [pick] — the documents to open, a folder to choose, or a name to save
/// under.
class WebworkSandboxBrowser extends TomStatefulWidget {
  WebworkSandboxBrowser({
    required this.root,
    required this.start,
    required this.pick,
    this.suggestedName,
  }) : super(key: const Key('webwork-sandbox-browser'));

  /// The app's documents folder; nothing above it is shown.
  final String root;

  /// The folder shown first.
  final String start;

  /// What is asked for.
  final WebworkSandboxPick pick;

  /// The name a save starts with.
  final String? suggestedName;

  @override
  State<WebworkSandboxBrowser> createState() => _WebworkSandboxBrowserState();
}

class _WebworkSandboxBrowserState extends TomState<WebworkSandboxBrowser> {
  late String _folder = widget.start;
  late final TextEditingController _name = TextEditingController(
    text: widget.suggestedName ?? '',
  );
  final TextEditingController _newFolder = TextEditingController();
  bool _creatingFolder = false;

  @override
  void dispose() {
    _name.dispose();
    _newFolder.dispose();
    super.dispose();
  }

  /// The folder's entries: folders first (a folder bundle is a document),
  /// then document files, each by name.
  List<FileSystemEntity> _entries() {
    final directory = Directory(_folder);
    if (!directory.existsSync()) return const [];
    final entries = directory.listSync()
      ..removeWhere((e) => p.basename(e.path).startsWith('.'));
    bool isDocumentFile(FileSystemEntity e) =>
        e is File &&
        _documentFileExtensions.any((x) => e.path.toLowerCase().endsWith(x));
    final folders = entries.whereType<Directory>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final files = entries.where(isDocumentFile).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    return [...folders, ...files];
  }

  bool _isBundle(FileSystemEntity entity) =>
      entity is Directory && entity.path.endsWith(_bundleExtension);

  void _open(FileSystemEntity entity) {
    if (entity is Directory && !_isBundle(entity)) {
      setState(() => _folder = entity.path);
      return;
    }
    if (widget.pick == WebworkSandboxPick.document) {
      Navigator.pop(context, entity.path);
    }
  }

  void _up() {
    if (_folder == widget.root) return;
    setState(() => _folder = p.dirname(_folder));
  }

  void _createFolder() {
    final name = _newFolder.text.trim();
    if (name.isEmpty || name.contains('/') || name.startsWith('.')) return;
    Directory(p.join(_folder, name)).createSync(recursive: true);
    setState(() {
      _creatingFolder = false;
      _newFolder.clear();
    });
  }

  void _choose() {
    switch (widget.pick) {
      case WebworkSandboxPick.document:
        return;
      case WebworkSandboxPick.folder:
        Navigator.pop(context, _folder);
      case WebworkSandboxPick.save:
        final name = _name.text.trim();
        if (name.isEmpty || name.contains('/')) return;
        Navigator.pop(context, p.join(_folder, name));
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final relative = p.relative(_folder, from: widget.root);
    final entries = _entries();
    final content = SizedBox(
      width: 480,
      height: 420,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              TomIconButton(
                key: const Key('webwork-sandbox-up'),
                tomId: 'sandbox.upIconButton',
                icon: const Icon(Icons.arrow_upward),
                onPressed: _folder == widget.root ? null : _up,
              ),
              Expanded(
                child: relative == '.'
                    ? TomText(tomId: 'sandbox.rootFolderText')
                    : Text(relative, overflow: TextOverflow.ellipsis),
              ),
              TomIconButton(
                key: const Key('webwork-sandbox-new-folder'),
                tomId: 'sandbox.newFolderIconButton',
                icon: const Icon(Icons.create_new_folder_outlined),
                onPressed: () => setState(() => _creatingFolder = true),
              ),
            ],
          ),
          if (_creatingFolder)
            Row(
              children: [
                Expanded(
                  child: TomTextField(
                    key: const Key('webwork-sandbox-new-folder-name'),
                    tomId: 'sandbox.newFolderField',
                    controller: _newFolder,
                    autofocus: true,
                    onSubmitted: (_) => _createFolder(),
                  ),
                ),
                TomTextButton(
                  key: const Key('webwork-sandbox-create-folder'),
                  tomId: 'sandbox.createFolderButton',
                  onPressed: _createFolder,
                ),
              ],
            ),
          const Divider(),
          Expanded(
            child: entries.isEmpty
                ? Center(child: TomText(tomId: 'sandbox.emptyFolderText'))
                : ListView(
                    children: [
                      for (final entity in entries)
                        ListTile(
                          key: Key(
                            'webwork-sandbox-entry-${p.basename(entity.path)}',
                          ),
                          leading: Icon(
                            entity is Directory && !_isBundle(entity)
                                ? Icons.folder_outlined
                                : Icons.description_outlined,
                          ),
                          title: Text(
                            p.basename(entity.path),
                            overflow: TextOverflow.ellipsis,
                          ),
                          enabled:
                              entity is Directory && !_isBundle(entity) ||
                              widget.pick == WebworkSandboxPick.document,
                          onTap: () => _open(entity),
                        ),
                    ],
                  ),
          ),
          if (widget.pick == WebworkSandboxPick.save)
            TomTextField(
              key: const Key('webwork-sandbox-name'),
              tomId: 'sandbox.fileNameField',
              controller: _name,
              onSubmitted: (_) => _choose(),
            ),
        ],
      ),
    );
    final actions = [
      TomTextButton(
        key: const Key('webwork-sandbox-cancel'),
        tomId: 'sandbox.cancelButton',
        onPressed: () => Navigator.pop(context),
      ),
      if (widget.pick == WebworkSandboxPick.folder)
        TomFilledButton(
          key: const Key('webwork-sandbox-choose'),
          tomId: 'sandbox.chooseFolderButton',
          onPressed: _choose,
        ),
      if (widget.pick == WebworkSandboxPick.save)
        TomFilledButton(
          key: const Key('webwork-sandbox-choose'),
          tomId: 'sandbox.saveButton',
          onPressed: _choose,
        ),
    ];
    return switch (widget.pick) {
      WebworkSandboxPick.document => TomAlertDialog(
        tomId: 'sandbox.openDialog',
        content: content,
        actions: actions,
      ),
      WebworkSandboxPick.folder => TomAlertDialog(
        tomId: 'sandbox.folderDialog',
        content: content,
        actions: actions,
      ),
      WebworkSandboxPick.save => TomAlertDialog(
        tomId: 'sandbox.saveDialog',
        content: content,
        actions: actions,
      ),
    };
  }
}
