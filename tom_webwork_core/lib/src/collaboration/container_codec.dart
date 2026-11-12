/// How a collaboration container's bytes become state and back (D11 §2).
///
/// The D28 §9 sync unit's job is pull → §7.2 merge → CAS commit, and **none of
/// those three depend on the container's form**. Only two things do: turning
/// bytes into a [WebworkCollaboration] and turning one back into bytes. So they
/// are the seam, and everything else in the unit is written once.
///
/// Before this existed the unit encoded YAML inline, which made the plaintext
/// sidecar the only form the loop could carry. The encrypted one was left with
/// its own compare-and-swap inside `WebworkKdbxAnnotationStore` — a second
/// mechanism the D28 §4 scheduler could not see, so an encrypted folder never
/// *pulled*: a remote annotation arrived only when this device happened to
/// write. D-ARC-15 is one loop, not two that resemble each other.
///
/// ## Why `encode` takes the bytes it is replacing
///
/// A form may keep per-item history **inside** the container. The encrypted one
/// does: D11 §2.2 puts one KDBX entry per section bucket precisely so each
/// bucket carries its own `KdbxEntry.history`. Encoding a fresh container from
/// state alone would produce a byte-correct file that had silently dropped
/// every prior version in it.
///
/// So [encode] is given [current] — the bytes the container held when they were
/// last read — and writes *onto* them. A form with no in-container history
/// ignores the argument, which is the plaintext case and is why the plaintext
/// path is unchanged by any of this.
///
/// ## Why both halves are asynchronous
///
/// Opening an encrypted container is a key lookup and a decrypt, and saving one
/// is a re-encrypt; the KDBX layer exposes both as futures. A synchronous port
/// would have been implementable for YAML and not for KDBX, which is the wrong
/// way round — the port exists to describe what *both* forms do.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../model/collaboration.dart';
import 'collaboration_container.dart';

/// One container form's serialization (D11 §2).
abstract interface class WebworkCollaborationContainerCodec {
  /// Which §4.1 form this codec reads and writes.
  ///
  /// Carried rather than assumed so a unit can derive its own locator from it:
  /// a codec and a locator that disagree would decode one form's bytes with the
  /// other's reader, which fails late and unhelpfully.
  WebworkCollaborationForm get form;

  /// The state held in [bytes].
  Future<WebworkCollaboration> decode(Uint8List bytes);

  /// [state] as container bytes, written onto [current] where the form keeps
  /// per-item history inside the container.
  ///
  /// [current] is null when the container does not exist yet — the ordinary
  /// first-annotation-in-a-folder case, not an error.
  Future<Uint8List> encode(WebworkCollaboration state, {Uint8List? current});
}

/// The plaintext form (D11 §2.1): UTF-8 YAML, whole-file.
///
/// Ignores `current` because a YAML sidecar keeps no history inside itself —
/// the medium-backed store snapshots the replaced file into `.history/` instead
/// (D11 §2.1), and a **synced** sidecar is versioned by the backend it syncs to,
/// which for the wave-1 GitHub tier means the commit *is* the history.
final class WebworkYamlCollaborationContainerCodec
    implements WebworkCollaborationContainerCodec {
  static const _codec = WebworkCollaborationCodec();

  const WebworkYamlCollaborationContainerCodec();

  @override
  WebworkCollaborationForm get form => WebworkCollaborationForm.yaml;

  @override
  Future<WebworkCollaboration> decode(Uint8List bytes) async =>
      _codec.decode(utf8.decode(bytes));

  @override
  Future<Uint8List> encode(
    WebworkCollaboration state, {
    Uint8List? current,
  }) async =>
      Uint8List.fromList(utf8.encode(_codec.encode(state)));
}
