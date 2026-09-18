/// The encrypted collaboration container as a D28 §9 sync codec (D11 §2.2).
///
/// This is the piece that puts an encrypted folder on the scheduler. The unit
/// owns pull → §7.2 merge → CAS commit, which is form-independent; this owns
/// the only part that is not, the bytes.
///
/// **It writes onto the container it is replacing, and that is the whole
/// point.** §2.2 keeps one KDBX entry per section bucket precisely so each
/// bucket carries its own `KdbxEntry.history`. Encoding a fresh container from
/// state alone would produce a file that is byte-correct, decodes to the right
/// annotations, and has silently discarded every prior version of every bucket
/// — a data loss with no error and no symptom until somebody looks for a
/// version that is gone.
///
/// Behind `tom_webwork_kdbx.dart` (seam S26). The port it implements lives in
/// core's default barrel, so the plaintext build names the seam without linking
/// `kdbx`, and a composition root supplies this the way it supplies the store
/// factory and the §4.2 converter.
library;

import 'dart:typed_data';

import 'package:kdbx/kdbx.dart';

import '../collaboration/collaboration_container.dart';
import '../collaboration/container_codec.dart';
import '../model/collaboration.dart';
import 'kdbx_collaboration_store.dart';
import 'key_provider.dart';

/// The encrypted form (D11 §2.2) as a [WebworkCollaborationContainerCodec].
final class WebworkKdbxCollaborationContainerCodec
    implements WebworkCollaborationContainerCodec {
  /// The collaboration keys (§2.3, P8) — the separate provider, for the reason
  /// [WebworkKdbxAnnotationStore.keys] is separate.
  final WebworkKeyProvider keys;

  final KdbxFormat format;

  /// The container this codec reads and writes.
  ///
  /// Needed rather than incidental: a P8 key is resolved **per file**
  /// (constraint 7), so the codec cannot ask for one without naming which file
  /// it is opening.
  final String locator;

  WebworkKdbxCollaborationContainerCodec({
    required this.keys,
    required this.locator,
    KdbxFormat? format,
  }) : format = format ?? KdbxFormat();

  /// The codec for the encrypted collaboration file inside [folder].
  ///
  /// The locator is derived rather than passed, for the reason the unit derives
  /// its own from the codec's form: a codec pointed at the wrong file reports a
  /// decrypt failure about a file the user believes is fine.
  factory WebworkKdbxCollaborationContainerCodec.forFolder({
    required WebworkKeyProvider keys,
    required String folder,
    KdbxFormat? format,
  }) =>
      WebworkKdbxCollaborationContainerCodec(
        keys: keys,
        locator: WebworkCollaborationForm.kdbx.locatorIn(folder),
        format: format,
      );

  @override
  WebworkCollaborationForm get form => WebworkCollaborationForm.kdbx;

  @override
  Future<WebworkCollaboration> decode(Uint8List bytes) async =>
      WebworkKdbxAnnotationStore.readCollaboration(
        await WebworkKdbxAnnotationStore.openContainer(
          keys: keys,
          format: format,
          locator: locator,
          bytes: bytes,
        ),
      );

  @override
  Future<Uint8List> encode(
    WebworkCollaboration state, {
    Uint8List? current,
  }) async {
    final file = current == null
        ? WebworkKdbxAnnotationStore.createContainer(
            keys: keys,
            format: format,
            locator: locator,
          )
        : await WebworkKdbxAnnotationStore.openContainer(
            keys: keys,
            format: format,
            locator: locator,
            bytes: current,
          );
    // In place, so every bucket's existing history travels with it, and a
    // bucket that disappeared goes to the recycle bin rather than vanishing —
    // §2.2's tombstone, which is what another device's merge reads.
    WebworkKdbxAnnotationStore.writeCollaboration(file, state);
    return file.save();
  }
}
