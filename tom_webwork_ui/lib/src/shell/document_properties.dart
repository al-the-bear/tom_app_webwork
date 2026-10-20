/// The D4 §5.1 document-properties surface (woneprpd110).
///
/// Document preferences (format §5.7 / §6.7) travel with the document, which is
/// why they may only **narrow**: a file can arrive from anyone's repository,
/// and reading a grant out of one would make opening it a privilege decision.
/// Two groups exist — D13 §4.2's AI opt-out and D32 §4.3.2's scripting
/// narrowing — and until this surface nothing in the shell could read or write
/// either, so a user could not exercise the §4.2 right to opt a document out
/// of AI at all.
///
/// **Not the settings panel**, which is app-scoped: mixing two lifetimes in one
/// surface would make "this document" and "this machine" look like the same
/// kind of switch. It opens from the Explorer's row menu, which already acts on
/// the row it was opened on.
///
/// Every write goes through D2 §2.3's `updatePreferences` — one undo entry per
/// change, dirtying the document, on the change stream. A group this build does
/// not know is **shown, read-only**: §5.7 preserves it verbatim, and hiding it
/// would let a user believe the document says nothing it does not say.
library;

import 'package:flutter/material.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'app_state.dart';

/// Shows the properties of the document open at [locator].
Future<void> showWebworkDocumentProperties(
  BuildContext context,
  WebworkAppState app,
  String locator,
) async {
  final document = app.workspace.documents[locator];
  if (document == null) return;
  await showDialog<void>(
    context: context,
    builder: (context) => WebworkAppScope(
      state: app,
      child: _PropertiesDialog(locator: locator, document: document),
    ),
  );
}

class _PropertiesDialog extends StatefulWidget {
  final String locator;
  final WebworkDocument document;
  const _PropertiesDialog({required this.locator, required this.document});

  @override
  State<_PropertiesDialog> createState() => _PropertiesDialogState();
}

class _PropertiesDialogState extends State<_PropertiesDialog> {
  WebworkDocument get _doc => widget.document;

  void _setAi(bool allowed) {
    _doc.updatePreferences(
      WebworkPreferences.aiGroup,
      // Allowing is the default and is written as the group's ABSENCE: a
      // document stating `enabled: true` narrows nothing, and "says nothing"
      // should have one representation.
      allowed ? null : const {WebworkPreferences.aiEnabledKey: false},
      label: allowed ? 'Allow AI in this document' : 'Switch AI off here',
    );
    setState(() {});
  }

  void _setNarrowing(ScriptProfile profile, WebworkScriptPermissionsNarrowing next) {
    final raw = Map<String, Object?>.from(_doc.scriptingPermissions.toMap());
    if (next.isEmpty) {
      raw.remove(profile.name);
    } else {
      raw[profile.name] = next.toMap();
    }
    _doc.setScriptingPermissions(ScriptingPermissionSet.fromMap(raw));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final app = WebworkAppState.of(context);
    final prefs = _doc.preferences;
    final unknown = [
      for (final group in prefs.groupNames)
        if (!WebworkPreferences.knownGroups.contains(group)) group,
    ];
    final aiElsewhere =
        app.ai.switchFor(null, locator: widget.locator) != WebworkAiSwitch.on;

    return AlertDialog(
      key: const Key('webwork-document-properties'),
      title: const Text('Document properties'),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.locator, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Text(
              'These travel with the document and can only take things away: '
              'a document cannot switch on anything this app has switched off.',
              style: theme.textTheme.bodySmall,
            ),
            const Divider(height: 24),
            Text('AI', style: theme.textTheme.labelLarge),
            SwitchListTile(
              key: const Key('webwork-docprefs-ai'),
              dense: true,
              title: const Text('Allow AI in this document'),
              subtitle: Text(
                aiElsewhere
                    ? 'AI is also switched off in settings, so turning this on '
                          'does not bring it back.'
                    : 'Off hides every AI action for this document, on every '
                          'machine that opens it.',
              ),
              value: prefs.aiEnabled,
              onChanged: _setAi,
            ),
            const Divider(height: 24),
            Text('Scripts', style: theme.textTheme.labelLarge),
            for (final profile in ScriptProfile.values)
              _ProfileNarrowing(
                profile: profile,
                narrowing: _doc.scriptingPermissions.forProfile(profile),
                onChanged: (next) => _setNarrowing(profile, next),
              ),
            if (unknown.isNotEmpty) ...[
              const Divider(height: 24),
              Text('Kept as found', style: theme.textTheme.labelLarge),
              for (final group in unknown)
                ListTile(
                  key: Key('webwork-docprefs-unknown-$group'),
                  dense: true,
                  leading: const Icon(Icons.lock_outline, size: 18),
                  title: Text(group),
                  subtitle: Text(
                    '${tomEmitCanonicalFragment(prefs[group]).trim()}\n'
                    'Written by a newer or different version. This one keeps '
                    'it exactly as it is and cannot change it.',
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('webwork-docprefs-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// One profile's narrowing: three switches and a time limit.
///
/// A switch that is ON states nothing (the group omits the key); OFF writes
/// `false`. `true` would narrow nothing, and a document that could store it
/// would look as though it granted something.
class _ProfileNarrowing extends StatefulWidget {
  final ScriptProfile profile;
  final WebworkScriptPermissionsNarrowing narrowing;
  final ValueChanged<WebworkScriptPermissionsNarrowing> onChanged;

  const _ProfileNarrowing({
    required this.profile,
    required this.narrowing,
    required this.onChanged,
  });

  @override
  State<_ProfileNarrowing> createState() => _ProfileNarrowingState();
}

class _ProfileNarrowingState extends State<_ProfileNarrowing> {
  late final TextEditingController _seconds = TextEditingController(
    text: _secondsText(widget.narrowing.timeout),
  );
  String? _error;

  static String _secondsText(Duration? timeout) => timeout == null
      ? ''
      : '${timeout.inMilliseconds / 1000}'.replaceAll(RegExp(r'\.0$'), '');

  @override
  void dispose() {
    _seconds.dispose();
    super.dispose();
  }

  WebworkScriptPermissionsNarrowing _with({
    Object? dcliBridges = _keep,
    Object? agentsApi = _keep,
    Object? allowSave = _keep,
    Object? timeout = _keep,
  }) {
    final n = widget.narrowing;
    return WebworkScriptPermissionsNarrowing(
      dcliBridges: identical(dcliBridges, _keep)
          ? n.dcliBridges
          : dcliBridges as bool?,
      agentsApi: identical(agentsApi, _keep) ? n.agentsApi : agentsApi as bool?,
      allowSave: identical(allowSave, _keep) ? n.allowSave : allowSave as bool?,
      timeout: identical(timeout, _keep) ? n.timeout : timeout as Duration?,
    );
  }

  static const _keep = Object();

  void _commitTimeout(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      setState(() => _error = null);
      widget.onChanged(_with(timeout: null));
      return;
    }
    final seconds = double.tryParse(trimmed);
    if (seconds == null || seconds <= 0) {
      setState(() => _error = 'A positive number of seconds, or empty.');
      return;
    }
    setState(() => _error = null);
    widget.onChanged(
      _with(timeout: Duration(milliseconds: (seconds * 1000).round())),
    );
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.narrowing;
    final name = widget.profile.name;
    final title = switch (widget.profile) {
      ScriptProfile.full => 'Scripts run from this document',
      ScriptProfile.agent => 'Agent tools on this document',
    };
    Widget toggle(
      String key,
      String label,
      bool? value,
      WebworkScriptPermissionsNarrowing Function(bool) next,
    ) => SwitchListTile(
      key: Key('webwork-docprefs-$name-$key'),
      dense: true,
      title: Text(label),
      value: value != false,
      onChanged: (on) => widget.onChanged(next(on)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8, left: 16),
          child: Text(title, style: Theme.of(context).textTheme.bodyMedium),
        ),
        toggle(
          'dcliBridges',
          'May use the shell (dcli) library',
          n.dcliBridges,
          (on) => _with(dcliBridges: on ? null : false),
        ),
        toggle(
          'agentsApi',
          'May use the agent tools library',
          n.agentsApi,
          (on) => _with(agentsApi: on ? null : false),
        ),
        toggle(
          'allowSave',
          'May save the document',
          n.allowSave,
          (on) => _with(allowSave: on ? null : false),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            key: Key('webwork-docprefs-$name-timeout'),
            controller: _seconds,
            decoration: InputDecoration(
              isDense: true,
              labelText: 'Time limit in seconds (empty: the app\'s own)',
              errorText: _error,
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onSubmitted: _commitTimeout,
          ),
        ),
      ],
    );
  }
}
