/// D5 §6: where a heading lands once it is rebased to its host, and whether
/// it still fits.
///
/// §6 has two clauses and they are one rule. A heading at local level `n`
/// under a host at level `H` renders at `min(H + n, 6)` — and one that had to
/// be clamped is **not** a level-6 heading. It is a bold paragraph. That is
/// the only signal that structure was lost: drawn as a level-6 heading, every
/// heading from the sixth level down looks like a peer, and a section's
/// structure reads as flat where it was truncated.
///
/// So the two facts travel together. A caller that is handed only the level
/// cannot tell a heading that landed on 6 from one that was clamped from 9,
/// because the clamp happened before it was asked. Everything that renders a
/// heading — the serialize visitor, and the widgets that draw a section on
/// screen — decides it here.
library;

/// The deepest level a heading can render at.
const webworkDeepestHeadingLevel = 6;

class WebworkRebasedHeading {
  /// The level to render at, 1 to [webworkDeepestHeadingLevel].
  final int level;

  /// Whether the heading was deeper than it could be shown. A clamped heading
  /// renders as a bold paragraph, never as a heading at [level].
  final bool clamped;

  const WebworkRebasedHeading._(this.level, this.clamped);

  /// A heading at local level [localLevel] under a host at [hostLevel].
  ///
  /// [hostLevel] is 0 for a section drawn as itself, so that its own headline,
  /// local level 1, is level 1.
  factory WebworkRebasedHeading.under(int hostLevel, int localLevel) =>
      WebworkRebasedHeading.at(hostLevel + localLevel);

  /// A heading whose level is already summed and not yet clamped.
  factory WebworkRebasedHeading.at(int unclamped) => unclamped < 1
      ? const WebworkRebasedHeading._(1, false)
      : unclamped > webworkDeepestHeadingLevel
          ? const WebworkRebasedHeading._(webworkDeepestHeadingLevel, true)
          : WebworkRebasedHeading._(unclamped, false);

  @override
  bool operator ==(Object other) =>
      other is WebworkRebasedHeading &&
      other.level == level &&
      other.clamped == clamped;

  @override
  int get hashCode => Object.hash(level, clamped);

  @override
  String toString() =>
      clamped ? 'bold paragraph (clamped to $level)' : 'heading $level';
}
