/// Seam **S9**: the one question "is this section's content withheld?".
///
/// A password section's content is in no projection. Every place that
/// produces content from a section — the YAML fragment, the serialize walk,
/// the search text, the AI context, the script snapshot, the agent tools —
/// asks here and nowhere else, so that the boundary has one name a reader can
/// search for and one place it can be changed.
///
/// What a user interface *offers* for a password section — its icon, its view
/// mode, the menus it leaves out — is a different question and is not asked
/// here.
library;

import 'section.dart';

/// Whether [section]'s content is withheld from every projection.
bool webworkWithholdsPasswordContent(WebworkSection section) =>
    webworkTypeWithholdsContent(section.type);

/// [webworkWithholdsPasswordContent] for a type with no section in hand.
bool webworkTypeWithholdsContent(WebworkSectionType type) =>
    type == WebworkSectionType.password;
