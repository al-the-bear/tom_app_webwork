import '../model/document.dart';
import '../model/preferences.dart';
import '../model/section.dart';
import '../yaml/section_codec.dart';

/// A whole document as primitives — the form a document takes when it has to
/// cross an isolate boundary (D32 §6.2).
///
/// A `WebworkDocument` cannot be sent: it owns a broadcast `StreamController`
/// and a recorder that reaches back into the owner's undo stack. So the worker
/// gets a snapshot and rebuilds a replica from it.
///
/// The section half reuses [WebworkSectionCodec] rather than inventing a second
/// encoding, which buys one property outright: `WebworkSectionCodec.toMap` withholds
/// `content` from a `password` section (format spec §7.6), so **no password
/// body ever crosses into the interpreter's isolate at all**. D32 §5 asks for
/// that exclusion to be a matter of surface shape rather than containment; here
/// it is a matter of the bytes not existing on the other side.
Map<String, Object?> webworkEncodeDocumentSnapshot(WebworkDocument document) {
  const codec = WebworkSectionCodec();
  return {
    'formatVersion': document.formatVersion,
    'version': document.version,
    'rootId': document.rootId,
    'preferences': document.preferences.toMap(),
    'sections': [
      for (final section in document.sections.values) codec.toMap(section),
    ],
  };
}

/// Rebuilds a replica from [snapshot].
///
/// The replica is a real `WebworkDocument`, so the §2.3 mutation API applies to
/// it unchanged — which is what lets a script read back its own writes without
/// the DOM keeping a shadow copy of anything.
WebworkDocument webworkDecodeDocumentSnapshot(Map<Object?, Object?> snapshot) {
  const codec = WebworkSectionCodec();
  final sections = <String, WebworkSection>{};
  for (final raw in (snapshot['sections']! as List)) {
    final section = codec.fromMap(Map<String, Object?>.from(raw! as Map));
    sections[section.id] = section;
  }
  final preferences = snapshot['preferences'];
  return WebworkDocument(
    rootId: snapshot['rootId']! as String,
    sections: sections,
    preferences: preferences == null
        ? WebworkPreferences.empty
        : WebworkPreferences.fromMap(Map<String, Object?>.from(preferences as Map)),
    formatVersion:
        (snapshot['formatVersion'] as String?) ?? WebworkDocument.currentFormatVersion,
    version: (snapshot['version'] as int?) ?? 0,
  );
}
