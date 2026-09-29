import '../serialize/section_projection.dart';
import '../serialize/serialized_block.dart';
import 'password_exclusion.dart';
import 'section.dart';

/// The C8 `password` type's serialize behaviour (D10 + D5 §7/§8) — the
/// structural half of seam **S9**: *every* export/serialize path routes
/// password exclusion through **one** visitor.
///
/// The rule has two parts and both are structural rather than advisory:
///
/// - **A password section projects to nothing.** §7: "password → Title only
///   (never fields)". The Title is the section headline, which the visitor
///   emits for every section; the body — UserName, Password, URL, Notes — has
///   no rendering at all. There is no code path here that *could* emit a
///   field value, so no export backend can acquire one by asking politely.
/// - **It is reached only by explicit selection.** §8: password sections are
///   excluded from print output unless the print root *is* the password
///   section. [reachedByTraversal] is the predicate the visitor consults; a
///   traversed password contributes a marker, not a section.
///
/// The class carries no field model on purpose: D10's editor owns that, over
/// KDBX protected values that must never be copied into a plain `String`.
class WebworkPasswordCodec {
  const WebworkPasswordCodec();

  /// §7: no body. Not "empty for now" — empty by specification.
  List<WebworkSerializedBlock> projectBody(WebworkProjectionContext context) =>
      const [];

  /// Whether [section] must be excluded from a serialize run that reached it
  /// by walking children rather than by being asked for it.
  ///
  /// [isRoot] is whether the section *is* the run's root. A password section
  /// that is the root renders its Title; one found in a subtree does not.
  static bool reachedByTraversal(WebworkSection section, {required bool isRoot}) =>
      webworkWithholdsPasswordContent(section) && !isRoot;
}
