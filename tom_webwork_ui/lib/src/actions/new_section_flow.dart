/// `webwork.newSection`: a new, empty section of a chosen type, appended to a
/// container (D2 §2.3 `createSection`, one undo entry).
///
/// **Only a container takes one.** Every other type places its children
/// itself — a text body puts an embed in a block, a sheet in a cell — and the
/// structure group's *Insert reference* is how a section is put there; a child
/// slot added beside a body that does not place it would be a section the
/// body never shows.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:uuid/uuid.dart';

import '../shell/app_state.dart';
import '../shell/created_section_notice.dart';
import '../structure/structure_dialogs.dart' show webworkSectionTypeLabel;

/// The types a new section may have, in the picker's order. `dataset` waits
/// for its wave-2 editor, and an opaque section is loaded, never made.
const webworkCreatableSectionTypes = [
  WebworkSectionType.container,
  WebworkSectionType.text,
  WebworkSectionType.spreadsheet,
  WebworkSectionType.todo,
  WebworkSectionType.kanban,
  WebworkSectionType.calendar,
  WebworkSectionType.script,
  WebworkSectionType.password,
];

/// D10 §3's explainer for a password section outside a KDBX document.
const webworkPasswordNeedsKdbx =
    'Passwords require an encrypted (KDBX) document';

/// Why a password section cannot be created inside a KDBX document in wave 1
/// (D10, woneqrc3/woneqrc14 amendments): the type is read-only in this
/// version. The entry stays in the picker, disabled, so D10 §3 point 1's
/// explainer has its place when the editing flow (wtwoprp32) enables it.
const webworkPasswordReadOnly =
    'Passwords are read-only in this version — create the entry in TomPass or '
    'another KeePass-family app';

/// Why [parent] takes no new section, or null when it does.
String? webworkNewSectionUnavailable(WebworkSection parent) =>
    parent.type == WebworkSectionType.container
    ? null
    : 'New sections are created inside a container section; use Insert '
          'reference to place one in this ${webworkSectionTypeLabel(parent.type).toLowerCase()} section.';

/// Whether the document at [locator] is a KDBX container (D10 §3).
bool webworkIsKdbxLocator(String locator) {
  try {
    return WebworkDocumentFormat.fromLocator(locator) ==
        WebworkDocumentFormat.kdbx;
  } on FormatException {
    return false;
  }
}

/// What the new-section dialog returns.
typedef WebworkNewSectionRequest = ({WebworkSectionType type, String headline});

/// Asks for a type and a headline, then appends the section to [parent] and
/// says so (D4 §6.1: the view stays where it is, a notice names what was
/// made and offers to open it).
///
/// Returns the new section, or null when cancelled or refused.
Future<WebworkSection?> runWebworkNewSection(
  BuildContext context, {
  required WebworkAppState app,
  required String locator,
  required WebworkSection parent,
}) async {
  final document = app.workspace.documents[locator];
  if (document == null || webworkNewSectionUnavailable(parent) != null) {
    return null;
  }
  final request = await showWebworkNewSectionDialog(
    context,
    kdbx: webworkIsKdbxLocator(locator),
  );
  if (request == null || !context.mounted) return null;
  final created = document.createSection(
    id: const Uuid().v4(),
    type: request.type,
    headline: request.headline,
    parentId: parent.id,
    label: 'New section',
  );
  showWebworkCreatedSectionNotice(
    context,
    app,
    section: created,
    message:
        'Created ${webworkQuotedHeadline(created)} in '
        '${webworkQuotedHeadline(parent)}.',
  );
  return created;
}

/// The type and headline of a new section. Password is offered only when
/// [kdbx], and shown disabled with D10 §3's explainer otherwise.
Future<WebworkNewSectionRequest?> showWebworkNewSectionDialog(
  BuildContext context, {
  required bool kdbx,
}) => showDialog<WebworkNewSectionRequest>(
  context: context,
  builder: (context) => _NewSectionDialog(kdbx: kdbx),
);

class _NewSectionDialog extends StatefulWidget {
  const _NewSectionDialog({required this.kdbx});

  final bool kdbx;

  @override
  State<_NewSectionDialog> createState() => _NewSectionDialogState();
}

class _NewSectionDialogState extends State<_NewSectionDialog> {
  final TextEditingController _headline = TextEditingController();
  WebworkSectionType _type = WebworkSectionType.text;

  @override
  void dispose() {
    _headline.dispose();
    super.dispose();
  }

  void _submit() =>
      Navigator.of(context).pop((type: _type, headline: _headline.text.trim()));

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('webwork-new-section-dialog'),
    title: const Text('New section'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('webwork-new-section-headline'),
            controller: _headline,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Headline'),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<WebworkSectionType>(
            key: const Key('webwork-new-section-type'),
            initialValue: _type,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Type'),
            items: [
              for (final type in webworkCreatableSectionTypes)
                DropdownMenuItem(
                  value: type,
                  enabled: type != WebworkSectionType.password,
                  child: Text(
                    type != WebworkSectionType.password
                        ? webworkSectionTypeLabel(type)
                        : '${webworkSectionTypeLabel(type)} — ${widget.kdbx ? webworkPasswordReadOnly : webworkPasswordNeedsKdbx}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (type) {
              if (type != null) setState(() => _type = type);
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('webwork-new-section-create'),
        onPressed: _submit,
        child: const Text('Create'),
      ),
    ],
  );
}
