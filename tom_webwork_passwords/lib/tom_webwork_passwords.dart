/// Webwork's **password content type (C8)** — the Flutter half of D10, read-only
/// in wave 1.
///
/// The model half is deliberately absent from this package. The secret's type,
/// [WebworkProtectedValue], the typed field view, [WebworkPasswordFields], the
/// S9 exclusion predicate and the KDBX mapping all live in `tom_webwork_core`,
/// because the store, the search index, the serialize visitor and the DOM read
/// them and cannot depend on Flutter (D2 §1.2). This package is scoped to
/// exactly what needs a widget tree:
///
/// - [WebworkPasswordSectionBody] — the D10 §2.1 field form inside the common
///   section frame: UserName, URL (with the open-in-browser affordance) and
///   Notes in the clear; Password masked, revealed for thirty seconds on
///   request and masked again on expiry, on dispose and when the section
///   changes; copy buttons that go through the shell's protected clipboard
///   (D3 §6), so the auto-clear and the status line's countdown apply; the
///   §2.2 foreign fields listed by name with protected ones masked, and the §5
///   footer counting what is preserved.
///
/// **Read-only, by the wave-1 decision** (woneqrc3): editing the fields, the §6
/// generator and the §3 creation flow are `wtwoprp32`. Nothing here writes a
/// section, so there is no mutation path to hold to the D2 §2.3 API — the body
/// hands no inverse out because it makes no change.
///
/// License: GPL-3.0-or-later.
library;

export 'src/password_section_body.dart';
