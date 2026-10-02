/// D11 §4.1 discovery and §4.2 creation for the folder's collaboration
/// container — the part that is the same whichever form the container takes.
///
/// Deliberately **kdbx-free**. Deciding *which* container a folder has is a
/// question about file names and heads; only opening the encrypted one needs
/// `package:kdbx`. Keeping the decision on this side of the seam is what lets a
/// plaintext-only build discover an encrypted sidecar and say so, instead of
/// being unable to name the situation at all.
library;

import '../diagnostics/diagnostics.dart';
import '../model/annotation.dart';
import '../storage/storage.dart';

/// The canonical file names D11 §4.1 discovers, in precedence order.
class WebworkCollaborationFiles {
  /// The encrypted form (D11 §2.2). Wins discovery when both exist —
  /// encryption is the stronger guarantee.
  static const kdbx = 'collaboration.webwork.kdbx';

  /// The plaintext form (D11 §2.1).
  static const yaml = 'collaboration.webwork.yaml';

  /// Where a replaced plaintext sidecar is snapshotted, mirroring the bundle
  /// convention (D1 §5.5).
  ///
  /// Written on exactly two paths, per D11 §2.1: a **medium-backed** save whose
  /// content actually changed, and §5 **retirement** — which is the one path
  /// the encrypted form uses too, storing the container's bytes under a
  /// `.webwork.kdbx` name. The encrypted form has no *per-save* counterpart,
  /// because KDBX keeps a bucket's prior versions inside the entry (§2.2); the
  /// D28 sync push has none either, because a synced container is versioned by
  /// the backend it syncs to.
  static const historyDir = '.history/collaboration';

  /// What a D11 §5 **retirement** snapshot carries before its extension, as
  /// in `<stamp>.retired.webwork.yaml`.
  ///
  /// A retirement snapshot is what a mis-targeted migration is recovered
  /// from, so the §2.1 retention rule never removes one. The name is how the
  /// rule knows which it is looking at.
  static const retiredMarker = '.retired';

  /// The suffix that marks a KDBX **document** — what §4.2 looks for when it
  /// decides the default form for a folder that has no collaboration file yet.
  static const kdbxDocumentSuffix = '.webwork.kdbx';

  const WebworkCollaborationFiles._();
}

/// The operation name a §4.1 discovery finding is logged under.
const webworkCollaborationDiscoveryOperation = 'collaboration.discover';

/// Which container form a folder's collaboration file takes (D11 §2).
///
/// **Declaration order is the §4.1 precedence**, so `values` *is* the rule
/// rather than a list that has to be kept in step with one.
enum WebworkCollaborationForm {
  kdbx(WebworkCollaborationFiles.kdbx),
  yaml(WebworkCollaborationFiles.yaml);

  /// The file name this form takes inside the folder.
  final String fileName;

  const WebworkCollaborationForm(this.fileName);

  /// Whether the form encrypts at rest (§2.2 only).
  bool get isEncrypted => this == WebworkCollaborationForm.kdbx;

  /// The locator of this form's file inside [folder].
  String locatorIn(String folder) =>
      folder.isEmpty ? fileName : '${_trimSlash(folder)}/$fileName';
}

String _trimSlash(String folder) =>
    folder.endsWith('/') ? folder.substring(0, folder.length - 1) : folder;

/// What §4.1 found in one folder.
///
/// [bothPresent] is carried as a flag rather than left implicit in [warnings]
/// because the two have different jobs: a caller branches on the flag, a person
/// reads the message. Deriving the branch by matching on a rendered sentence is
/// how a diagnostic quietly becomes load-bearing.
class WebworkCollaborationDiscovery {
  final WebworkAnnotationScope scope;

  /// The forms whose file exists in the folder.
  final Set<WebworkCollaborationForm> present;

  WebworkCollaborationDiscovery({
    required this.scope,
    required Set<WebworkCollaborationForm> present,
  }) : present = Set.unmodifiable(present);

  /// The form that wins §4.1 precedence, or null when the folder has none.
  WebworkCollaborationForm? get form {
    for (final candidate in WebworkCollaborationForm.values) {
      if (present.contains(candidate)) return candidate;
    }
    return null;
  }

  bool get exists => form != null;

  /// Both canonical files exist — a D3 §7.1 diagnostic warning. The KDBX file
  /// wins and the two are **never** merged (§4.1).
  bool get bothPresent => present.length > 1;

  /// The locator of the winning file, or null when the folder has none.
  String? get locator => form?.locatorIn(scope.folder);

  /// D3 §7.1 findings — the log form and the sentence, from one producer.
  ///
  /// Both halves, because this is read by two things that must not disagree: a
  /// snack bar shows [WebworkDiagnosticNotice.message] and a diagnostics sink
  /// keeps [WebworkDiagnosticNotice.fields]. Handing the sink the sentence
  /// instead would put a rendered string where §7.1 requires data.
  List<WebworkDiagnosticNotice> get warnings => bothPresent
      ? [
          WebworkDiagnosticNotice(
            operation: webworkCollaborationDiscoveryOperation,
            fields: {
              'folder': scope.folder,
              'present': [for (final form in present) form.name]..sort(),
              'using': form!.name,
              'ignored': [
                for (final candidate in WebworkCollaborationForm.values)
                  if (candidate != form && present.contains(candidate))
                    candidate.name,
              ],
            },
            message: 'Folder ${scope.folder} holds both '
                '${WebworkCollaborationFiles.kdbx} and '
                '${WebworkCollaborationFiles.yaml}. The encrypted file is in '
                'use; the plaintext one is ignored and will not receive new '
                'annotations. Convert or remove one of them.',
          ),
        ]
      : const [];

  @override
  String toString() => 'WebworkCollaborationDiscovery(${scope.folder}: '
      '${form?.name ?? 'none'}${bothPresent ? ', both present' : ''})';
}

/// Looks for the folder's collaboration file (D11 §4.1).
///
/// Two head reads, not a directory listing: a head read is the one operation
/// every [WebworkStorage] backend answers cheaply for a named path, and the
/// question here is exactly "does this path exist".
Future<WebworkCollaborationDiscovery> webworkDiscoverCollaboration({
  required WebworkStorage storage,
  required WebworkAnnotationScope scope,
}) async {
  final present = <WebworkCollaborationForm>{};
  for (final form in WebworkCollaborationForm.values) {
    if (await storage.headOf(form.locatorIn(scope.folder)) != null) {
      present.add(form);
    }
  }
  return WebworkCollaborationDiscovery(scope: scope, present: present);
}

/// The form the folder's collaboration file takes, creating nothing (D11 §4.2).
///
/// The form is chosen **once, at creation**, so an existing file always wins:
/// changing form afterwards is the explicit conversion action, never a
/// consequence of a setting being edited or a KDBX document being added.
///
/// For a folder that has none, [configured] — the D3 §1 per-storage-location
/// setting — decides; failing that, the default is KDBX when the folder holds
/// **any** KDBX document, because those users have already opted into
/// encryption.
/// Returns the [WebworkCollaborationDiscovery] alongside the chosen form, not
/// just the form. The discovery is computed here either way, and it carries the
/// §4.1 **both-present** warning — a folder holding two collaboration files has
/// annotations split across them with one silently ignored, which is precisely
/// the kind of thing a caller must be able to pass on. Returning only the form
/// made that warning uncomputable at every call site and unreachable from this
/// one (`woneprpc13`).
Future<WebworkCollaborationChoice> webworkCollaborationFormFor({
  required WebworkStorage storage,
  required WebworkAnnotationScope scope,
  WebworkCollaborationForm? configured,
}) async {
  final found = await webworkDiscoverCollaboration(storage: storage, scope: scope);
  final existing = found.form;
  if (existing != null) {
    return WebworkCollaborationChoice(form: existing, discovery: found);
  }
  if (configured != null) {
    return WebworkCollaborationChoice(form: configured, discovery: found);
  }
  return WebworkCollaborationChoice(
    form: await webworkFolderHoldsKdbxDocument(storage: storage, scope: scope)
        ? WebworkCollaborationForm.kdbx
        : WebworkCollaborationForm.yaml,
    discovery: found,
  );
}

/// The §4.2 form choice plus the §4.1 discovery it was made from.
///
/// Two fields rather than one because they answer different questions: [form]
/// is what to build, [discovery] is what the folder actually holds. A caller
/// that only builds reads the first; a caller that also reports reads both, and
/// neither has to re-run the storage reads to get the other.
class WebworkCollaborationChoice {
  final WebworkCollaborationForm form;
  final WebworkCollaborationDiscovery discovery;

  const WebworkCollaborationChoice({
    required this.form,
    required this.discovery,
  });

  /// D3 §7.1 findings for this folder — see
  /// [WebworkCollaborationDiscovery.warnings].
  List<WebworkDiagnosticNotice> get warnings => discovery.warnings;

  @override
  String toString() => 'WebworkCollaborationChoice(${form.name}, $discovery)';
}

/// Whether [scope]'s folder holds at least one `*.webwork.kdbx` document.
///
/// A folder that does not exist yet holds nothing — that is not an error, it is
/// the first-annotation-in-a-new-folder case §4.2 is written for.
Future<bool> webworkFolderHoldsKdbxDocument({
  required WebworkStorage storage,
  required WebworkAnnotationScope scope,
}) async {
  final List<WebworkStorageEntry> entries;
  try {
    entries = await storage.list(scope.folder);
  } on WebworkContainerNotFoundException {
    return false;
  }
  return entries.any((entry) =>
      entry.isFile &&
      entry.name.toLowerCase().endsWith(
            WebworkCollaborationFiles.kdbxDocumentSuffix,
          ) &&
      entry.name != WebworkCollaborationFiles.kdbx);
}
