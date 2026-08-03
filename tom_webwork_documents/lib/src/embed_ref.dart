import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Resolves a section reference to the section it points at (or `null` if it
/// cannot be resolved). Typically backed by
/// `WebworkDocument.resolveRef` plus any open external documents.
typedef WebworkSectionResolver = WebworkSection? Function(WebworkRef ref);
