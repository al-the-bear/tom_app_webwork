/// The P8 key fields every KDBX dialog shares (D4 §4.1, §4.2, §4.4).
///
/// Three dialogs ask for a KDBX key — W10 creating an encrypted document, W11
/// opening one, W14 converting to one — and they ask the same thing the same
/// way: a passphrase, a key file, or both, and whether to remember it for this
/// file. One widget, so a key file can be chosen wherever a passphrase can be
/// typed, and "remember" means the same per-file override in all three.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';

/// What a key prompt or a key step collected (spec_app_shell §4.2, W11).
class WebworkKeyRequest {
  final WebworkKeyMaterial material;

  /// The "remember for this file" checkbox — persist the override (P8).
  final bool remember;

  const WebworkKeyRequest({required this.material, required this.remember});
}

/// A key file the host read for a key dialog.
class WebworkKeyFile {
  /// Where it lives (a D3 §2.2 locator, a path on the desktop). A remembered
  /// override stores this, not the bytes, and reads it again next session.
  final String locator;

  final Uint8List bytes;

  const WebworkKeyFile({required this.locator, required this.bytes});

  /// The file's own name, for the field that shows it.
  String get name {
    final cut = locator.lastIndexOf(RegExp(r'[/\\]'));
    return cut < 0 ? locator : locator.substring(cut + 1);
  }
}

/// The host's file picker for a KDBX key file.
///
/// Implemented by a composition root's [WebworkShellActions] when it can reach
/// a file the shell cannot — the desktop root, through the platform's file
/// dialog. A root with no KDBX codec (the browser) never shows a key dialog
/// and implements nothing; without a picker the key-file row is not shown.
abstract interface class WebworkKeyFilePicker {
  /// The chosen key file, read, or null when the user chose none.
  Future<WebworkKeyFile?> pickKeyFile(BuildContext context);
}

/// The key-file picker the host behind [context] offers, if any.
WebworkKeyFilePicker? webworkKeyFilePickerOf(BuildContext context) {
  final actions = WebworkAppState.maybeOf(context)?.actions;
  return actions is WebworkKeyFilePicker
      ? actions as WebworkKeyFilePicker
      : null;
}

/// The state behind [WebworkKeyFields] and [WebworkKeyStep].
///
/// A controller rather than widget state, because the dialog that hosts the
/// fields owns the confirm button: it has to know whether the key is complete
/// ([ready]) and read it ([request]) when it is pressed.
class WebworkKeyStepController extends ChangeNotifier {
  /// Whether the P8 default document key can be chosen. A key step offers it
  /// and preselects it when there is one; the W11 prompt never does — it is
  /// shown because the default key did not open the file.
  final bool hasDefaultKey;

  late bool _useDefault = hasDefaultKey;
  final TextEditingController passphrase = TextEditingController();
  WebworkKeyFile? _keyFile;
  bool _remember = true;

  WebworkKeyStepController({this.hasDefaultKey = false}) {
    passphrase.addListener(notifyListeners);
  }

  bool get useDefault => _useDefault;
  set useDefault(bool value) {
    if (value && !hasDefaultKey) return;
    _useDefault = value;
    notifyListeners();
  }

  WebworkKeyFile? get keyFile => _keyFile;
  set keyFile(WebworkKeyFile? value) {
    _keyFile = value;
    notifyListeners();
  }

  bool get remember => _remember;
  set remember(bool value) {
    _remember = value;
    notifyListeners();
  }

  /// Whether [repeat] is what was typed as the passphrase — the check a
  /// dialog that asks for it twice makes. Answered here, against the typed
  /// text, so no shell surface has to read the material's secret accessor to
  /// ask it (S15, WONEQR58-3e). An empty passphrase matches anything: there is
  /// nothing to repeat.
  bool repeatMatches(String repeat) =>
      passphrase.text.isEmpty || passphrase.text == repeat;

  /// The key typed and chosen, whether or not it is complete.
  WebworkKeyMaterial get material => WebworkKeyMaterial(
    passphrase: passphrase.text.isEmpty ? null : passphrase.text,
    keyFileBytes: _keyFile?.bytes,
    keyFileLocator: _keyFile?.locator,
  );

  /// Whether the dialog may go on: the default key, or material that opens
  /// something — a passphrase, a key file, or both.
  bool get ready => _useDefault || material.isResolvable;

  /// The file's own key, or null for the default document key.
  WebworkKeyRequest? get request => _useDefault
      ? null
      : WebworkKeyRequest(material: material, remember: _remember);

  @override
  void dispose() {
    passphrase.dispose();
    super.dispose();
  }
}

/// A key of this file's own: passphrase, key file, remember.
///
/// Widget keys are `<keyPrefix>-passphrase`, `<keyPrefix>-keyfile` (choose),
/// `<keyPrefix>-keyfile-name`, `<keyPrefix>-keyfile-clear` and
/// `<keyPrefix>-remember`.
class WebworkKeyFields extends StatefulWidget {
  final WebworkKeyStepController controller;
  final String keyPrefix;

  /// The host's picker; the key-file row is shown only with one.
  final WebworkKeyFilePicker? keyFiles;

  /// Runs the host's picker. The dialog's own context sits above the app
  /// scope, so the picker is handed the context the dialog was opened from.
  final BuildContext? pickerContext;

  /// Whether the "Remember for this file" row is shown. The Settings area's
  /// key editors (D4 §5) leave it out: what they set is kept by definition —
  /// a default, or a per-file key edited where remembered keys are listed —
  /// so the question would have one answer.
  final bool offersRemember;

  final bool autofocus;
  final VoidCallback? onSubmitted;

  const WebworkKeyFields({
    super.key,
    required this.controller,
    required this.keyPrefix,
    this.keyFiles,
    this.pickerContext,
    this.offersRemember = true,
    this.autofocus = false,
    this.onSubmitted,
  });

  @override
  State<WebworkKeyFields> createState() => _WebworkKeyFieldsState();
}

class _WebworkKeyFieldsState extends State<WebworkKeyFields> {
  bool _obscure = true;

  Future<void> _chooseKeyFile() async {
    final picker = widget.keyFiles;
    if (picker == null) return;
    final pickerContext = widget.pickerContext ?? context;
    final file = await picker.pickKeyFile(pickerContext);
    if (file == null || !mounted) return;
    widget.controller.keyFile = file;
  }

  @override
  Widget build(BuildContext context) {
    final prefix = widget.keyPrefix;
    final small = Theme.of(context).textTheme.bodySmall;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final keyFile = widget.controller.keyFile;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: Key('$prefix-passphrase'),
              controller: widget.controller.passphrase,
              obscureText: _obscure,
              autofocus: widget.autofocus,
              decoration: InputDecoration(
                labelText: 'Passphrase',
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Show passphrase' : 'Hide passphrase',
                  icon: Icon(
                    _obscure ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              onSubmitted: (_) => widget.onSubmitted?.call(),
            ),
            if (widget.keyFiles != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Text(
                      'Key file',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        keyFile?.name ?? 'none',
                        key: Key('$prefix-keyfile-name'),
                        style: small,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (keyFile != null)
                      IconButton(
                        key: Key('$prefix-keyfile-clear'),
                        tooltip: 'Use no key file',
                        icon: const Icon(Icons.close),
                        onPressed: () => widget.controller.keyFile = null,
                      ),
                    TextButton(
                      key: Key('$prefix-keyfile'),
                      onPressed: _chooseKeyFile,
                      child: const Text('Choose…'),
                    ),
                  ],
                ),
              ),
            if (widget.offersRemember)
              CheckboxListTile(
                key: Key('$prefix-remember'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: widget.controller.remember,
                onChanged: (v) => widget.controller.remember = v ?? false,
                title: const Text('Remember for this file'),
                subtitle:
                    const Text('Kept as a per-file key in your settings.'),
              ),
          ],
        );
      },
    );
  }
}

/// The key step of W10 and W14: the P8 default document key, or a key for
/// this file only ([WebworkKeyFields]).
///
/// Widget keys are `<keyPrefix>-key-default` and `<keyPrefix>-key-own`, plus
/// those of [WebworkKeyFields].
class WebworkKeyStep extends StatelessWidget {
  final WebworkKeyStepController controller;
  final String keyPrefix;
  final WebworkKeyFilePicker? keyFiles;
  final BuildContext? pickerContext;

  const WebworkKeyStep({
    super.key,
    required this.controller,
    required this.keyPrefix,
    this.keyFiles,
    this.pickerContext,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 4),
        Text('Key', style: Theme.of(context).textTheme.labelMedium),
        RadioGroup<bool>(
          groupValue: controller.useDefault,
          onChanged: (v) => controller.useDefault = v!,
          child: Column(
            children: [
              RadioListTile<bool>(
                key: Key('$keyPrefix-key-default'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: true,
                enabled: controller.hasDefaultKey,
                title: const Text('My default document key'),
                subtitle: controller.hasDefaultKey
                    ? null
                    : const Text('No default document key is set.'),
              ),
              RadioListTile<bool>(
                key: Key('$keyPrefix-key-own'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: false,
                title: const Text('A key for this file only'),
              ),
            ],
          ),
        ),
        if (!controller.useDefault)
          WebworkKeyFields(
            controller: controller,
            keyPrefix: keyPrefix,
            keyFiles: keyFiles,
            pickerContext: pickerContext,
          ),
      ],
    ),
  );
}
