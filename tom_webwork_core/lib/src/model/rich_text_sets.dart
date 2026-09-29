/// D6 §2.2 and §2.3: the two **closed sets** of a rich-text body (seams S20
/// and S33).
///
/// A body is a tree of blocks, each holding runs of text with inline
/// attributes. Which blocks exist and which attributes exist is stated here
/// and nowhere else. Adding a member is an edit to this file, which is what
/// makes "did anyone add a block?" a question a diff answers.
///
/// A name outside either set is not an error. D6 §2.2 has an editor keep an
/// unknown block as it found it, and §2.3 the same for an unknown attribute:
/// a body written by a later build must survive being opened by this one.
///
/// **There is no `script` block and no `script` attribute** (S33). A script
/// is a section, embedded through [WebworkBlockType.embed]. Sections execute;
/// blocks never do.
library;

/// Node type of the `webwork-embed` block — a `$ref` to another section.
const String webworkEmbedBlockType = 'webwork_embed';

/// Attribute of [webworkEmbedBlockType] holding the encoded reference.
const String webworkEmbedRefKey = 'ref';

/// The blocks of D6 §2.2.
enum WebworkBlockType {
  paragraph('paragraph'),
  heading('heading'),
  bulletedList('bulleted_list'),
  numberedList('numbered_list'),
  todoList('todo_list'),
  quote('quote'),
  divider('divider'),
  code('code'),
  table('table'),
  embed(webworkEmbedBlockType),
  pageBreak('webwork_page_break'),

  /// Reserved for D21. A wave-1 writer does not make one.
  image('webwork_image', reserved: true),

  /// Reserved for D29. A wave-1 writer does not make one.
  webEmbed('web_embed', reserved: true);

  /// The name in a stored body's `type`.
  final String wire;

  /// Whether the block is only read in this wave, and never written.
  final bool reserved;

  const WebworkBlockType(this.wire, {this.reserved = false});

  /// The block [wire] names, or null for a name outside the set.
  static WebworkBlockType? tryParse(Object? wire) {
    for (final type in values) {
      if (type.wire == wire) return type;
    }
    return null;
  }
}

/// The inline attributes of D6 §2.3.
enum WebworkDeltaAttribute {
  bold('bold'),
  italic('italic'),
  underline('underline'),
  strikethrough('strikethrough'),
  code('code'),
  href('href'),
  fontColor('font_color'),
  bgColor('bg_color');

  /// The name in a stored run's `attributes`.
  final String wire;

  const WebworkDeltaAttribute(this.wire);

  /// The attribute [wire] names, or null for a name outside the set.
  static WebworkDeltaAttribute? tryParse(Object? wire) {
    for (final attribute in values) {
      if (attribute.wire == wire) return attribute;
    }
    return null;
  }
}
