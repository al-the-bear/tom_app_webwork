import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Node-type and attribute keys of the custom `webwork-embed` block.
///
/// The block's payload is a unified `[<document-locator>]#<section-uuid>`
/// reference (strategy §2.3 C1, §3.7): the referenced section — of any type —
/// renders inline through Webwork's own renderer.
class WebworkEmbedBlockKeys {
  const WebworkEmbedBlockKeys._();

  /// The editor node type.
  static const String type = 'webwork_embed';

  /// Attribute holding the encoded [WebworkRef] string.
  static const String ref = 'ref';
}

/// Resolves a section reference to the section it points at (or `null` if it
/// cannot be resolved). Typically backed by
/// `WebworkDocument.resolveRef` plus any open external documents.
typedef WebworkSectionResolver = WebworkSection? Function(WebworkRef ref);
