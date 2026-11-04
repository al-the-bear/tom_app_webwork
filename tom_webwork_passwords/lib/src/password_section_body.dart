import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

/// Opens [url] outside the application — the D10 §5 open-in-browser
/// affordance. True when the platform took it.
typedef WebworkUrlOpener = Future<bool> Function(Uri url);

/// The default opener: the platform's own handler, in an external
/// application.
Future<bool> webworkOpenUrlExternally(Uri url) =>
    launcher.launchUrl(url, mode: launcher.LaunchMode.externalApplication);

/// The D10 password body, **read-only** in wave 1 (woneqrc3): the §2.1 field
/// set drawn inside the common section frame — UserName, URL with the
/// open-in-browser affordance and Notes in the clear, Password masked with a
/// momentary reveal — plus the §2.2 foreign fields by name and the §5
/// footer. Editing, the §6 generator and creation are `wtwoprp32`.
///
/// What it never does:
///
/// - **Read the secret for anything but the two gestures.** The plaintext
///   leaves the model through `revealPassword()` alone, and this body calls
///   it in exactly two places: to draw the revealed text, and to hand it to
///   the protected clipboard. Nothing else here holds it.
/// - **Keep it revealed.** A reveal re-masks after [revealFor] (30 s by
///   default, §5), when the body is disposed — a closed tab, a closed
///   document — and when the section it draws is replaced.
/// - **Copy any other way.** Every copy, UserName and URL included, goes
///   through the shell's [TomProtectedClipboard], so the D3 §6 auto-clear
///   applies and the status line's chip shows it. Without a [clipboard] there
///   are no copy buttons at all, not buttons that copy plainly.
/// - **Show a foreign value.** A field another application wrote is listed by
///   name; a protected one is masked, a plain one is a name alone. Attachments
///   are a count. The values stay on the entry (§2.2).
///
/// Marked as a [TomEditingSurfaceKind.password] surface so a host offers
/// no clipboard action over it (D12 §3.1).
class WebworkPasswordSectionBody extends StatefulWidget {
  const WebworkPasswordSectionBody({
    super.key,
    required this.data,
    this.clipboard,
    this.openUrl = webworkOpenUrlExternally,
    this.revealFor = const Duration(seconds: 30),
  });

  final WebworkContentViewContext data;

  /// The shell's protected clipboard. Null leaves the body with no copy
  /// buttons.
  final TomProtectedClipboard? clipboard;

  /// Opens the URL field's value. Null leaves the body with no open button.
  final WebworkUrlOpener? openUrl;

  /// How long a reveal lasts before the field masks itself again (§5).
  final Duration revealFor;

  @override
  State<WebworkPasswordSectionBody> createState() =>
      _WebworkPasswordSectionBodyState();
}

class _WebworkPasswordSectionBodyState
    extends State<WebworkPasswordSectionBody> {
  Timer? _ticker;
  int _revealRemaining = 0;

  bool get _revealed => _revealRemaining > 0;

  @override
  void didUpdateWidget(WebworkPasswordSectionBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Another section in the same body is another secret: mask.
    if (oldWidget.data.section.id != widget.data.section.id) _mask();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _reveal() {
    _ticker?.cancel();
    setState(() => _revealRemaining = widget.revealFor.inSeconds);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _revealRemaining = _revealRemaining > 1 ? _revealRemaining - 1 : 0;
      });
      if (_revealRemaining == 0) {
        _ticker?.cancel();
        _ticker = null;
      }
    });
  }

  void _mask() {
    _ticker?.cancel();
    _ticker = null;
    if (_revealRemaining != 0) setState(() => _revealRemaining = 0);
  }

  Future<void> _copy(String value) async {
    final clipboard = widget.clipboard;
    if (clipboard == null) return;
    await clipboard.copy(value);
  }

  @override
  Widget build(BuildContext context) {
    final section = widget.data.section;
    final fields = WebworkPasswordFields.of(section);
    final theme = Theme.of(context);
    final hasCopy = widget.clipboard != null;
    final url = fields.url;
    final parsedUrl = url == null || url.isEmpty ? null : Uri.tryParse(url);

    return TomEditingSurface(
      kind: TomEditingSurfaceKind.password,
      child: SingleChildScrollView(
        key: Key('webwork-password-body-${section.id}'),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _Field(
              label: 'UserName',
              valueKey: const Key('webwork-password-username'),
              value: fields.username ?? '',
              trailing: [
                if (hasCopy && (fields.username ?? '').isNotEmpty)
                  _IconAction(
                    key: const Key('webwork-password-copy-username'),
                    icon: Icons.copy,
                    tooltip: 'Copy user name',
                    onPressed: () => _copy(fields.username!),
                  ),
              ],
            ),
            _Field(
              label: 'Password',
              valueKey: const Key('webwork-password-password'),
              value: fields.password == null
                  ? ''
                  : _revealed
                      // One of the two places the secret is read (§2.3).
                      ? fields.revealPassword()!
                      : TomProtectedValue.mask,
              monospace: _revealed,
              trailing: [
                if (_revealed)
                  Padding(
                    key: const Key('webwork-password-reveal-countdown'),
                    padding: const EdgeInsets.only(right: 4),
                    child: Chip(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(
                        'Hides in $_revealRemaining s',
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  ),
                if (fields.password != null)
                  _IconAction(
                    key: const Key('webwork-password-reveal'),
                    icon: _revealed ? Icons.visibility_off : Icons.visibility,
                    tooltip: _revealed ? 'Hide password' : 'Reveal password',
                    onPressed: _revealed ? _mask : _reveal,
                  ),
                if (hasCopy && fields.password != null)
                  _IconAction(
                    key: const Key('webwork-password-copy-password'),
                    icon: Icons.copy,
                    tooltip: 'Copy password',
                    // The other place (§2.3): straight to the protected
                    // clipboard, never held here.
                    onPressed: () => _copy(fields.revealPassword()!),
                  ),
              ],
            ),
            _Field(
              label: 'URL',
              valueKey: const Key('webwork-password-url'),
              value: url ?? '',
              trailing: [
                if (widget.openUrl != null && parsedUrl != null)
                  _IconAction(
                    key: const Key('webwork-password-open-url'),
                    icon: Icons.open_in_browser,
                    tooltip: 'Open in browser',
                    onPressed: () => unawaited(widget.openUrl!(parsedUrl)),
                  ),
                if (hasCopy && (url ?? '').isNotEmpty)
                  _IconAction(
                    key: const Key('webwork-password-copy-url'),
                    icon: Icons.copy,
                    tooltip: 'Copy URL',
                    onPressed: () => _copy(url!),
                  ),
              ],
            ),
            _Field(
              label: 'Notes',
              valueKey: const Key('webwork-password-notes'),
              value: fields.notes ?? '',
              multiline: true,
            ),
            if (fields.foreignFields.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Other fields',
                style: theme.textTheme.labelSmall,
              ),
              for (final foreign in fields.foreignFields)
                _Field(
                  label: foreign.name,
                  valueKey: Key('webwork-password-foreign-${foreign.name}'),
                  // §2.2: by name. A protected value is masked; a plain one
                  // is withheld too — its value was never read.
                  value: foreign.protected ? TomProtectedValue.mask : '',
                  subdued: true,
                ),
            ],
            if (fields.preservedCount > 0) ...[
              const SizedBox(height: 12),
              Text(
                _footer(fields),
                key: const Key('webwork-password-foreign-footer'),
                style: theme.textTheme.bodySmall?.copyWith(
                  fontStyle: FontStyle.italic,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              'Fields are read-only in this version.',
              key: const Key('webwork-password-read-only'),
              style: theme.textTheme.bodySmall?.copyWith(
                fontStyle: FontStyle.italic,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The §5 footer: "N additional fields from another application are
  /// preserved", with the attachments counted alongside.
  static String _footer(WebworkPasswordFields fields) {
    final parts = <String>[];
    final n = fields.foreignFields.length;
    if (n > 0) {
      parts.add('$n additional ${n == 1 ? 'field' : 'fields'} from another '
          'application ${n == 1 ? 'is' : 'are'} preserved');
    }
    final a = fields.attachmentCount;
    if (a > 0) {
      parts.add('$a ${a == 1 ? 'attachment is' : 'attachments are'} preserved');
    }
    return '${parts.join('; ')}.';
  }
}

/// One labelled row: the label, the value as selectable text, and the row's
/// actions. Read-only by construction — there is no text field here.
class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.valueKey,
    required this.value,
    this.trailing = const [],
    this.multiline = false,
    this.monospace = false,
    this.subdued = false,
  });

  final String label;
  final Key valueKey;
  final String value;
  final List<Widget> trailing;
  final bool multiline;
  final bool monospace;
  final bool subdued;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(
      fontFamily: monospace ? 'monospace' : null,
      color: subdued ? theme.colorScheme.onSurfaceVariant : null,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment:
            multiline ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 96,
            child: Text(label, style: theme.textTheme.labelSmall),
          ),
          Expanded(
            child: SelectableText(
              value,
              key: valueKey,
              style: style,
              maxLines: multiline ? null : 1,
            ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
        icon: Icon(icon, size: 18),
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        onPressed: onPressed,
      );
}
