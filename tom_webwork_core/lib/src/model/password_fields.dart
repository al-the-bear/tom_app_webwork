/// The D10 §2.1 field set of a password section, read from its content map.
///
/// A password section's `content` is the plain map every section has (D2 §1),
/// so it can hold a `String` under `password` as easily as a
/// [WebworkProtectedValue] — and a `String` there is the defect this file
/// refuses: the secret would be `toString()`-able into every log line. The
/// typed view is where the shape is held: it is what the KDBX store reads
/// before writing an entry, what the D10 body reads before drawing one, and
/// what the merge view compares. A caller that reaches into the map itself
/// is doing the same work with no check.
library;

import 'package:meta/meta.dart';

import 'protected_value.dart';
import 'section.dart';

/// A KDBX string field or attachment on a password entry that Webwork did not
/// write and does not interpret (D10 §2.2) — listed by **name**, never by
/// value. The value stays on the entry: preserved, never read into the model.
final class WebworkForeignField {
  /// The field's KDBX key — `otp`, `TOTP Seed`, whatever the other
  /// application called it.
  final String name;

  /// Whether the entry marks it memory-protected. A protected field is
  /// shown masked; a plain one by name alone (the value is still withheld).
  final bool protected;

  const WebworkForeignField(this.name, {required this.protected});

  Map<String, Object?> toMap() => {'name': name, 'protected': protected};

  static WebworkForeignField fromMap(Map<Object?, Object?> map) =>
      WebworkForeignField(
        '${map['name'] ?? ''}',
        protected: map['protected'] == true,
      );

  @override
  bool operator ==(Object other) =>
      other is WebworkForeignField &&
      other.name == name &&
      other.protected == protected;

  @override
  int get hashCode => Object.hash(name, protected);

  @override
  String toString() => 'WebworkForeignField($name, protected: $protected)';
}

/// The D10 §2.1 fields of a password section, typed.
final class WebworkPasswordFields {
  /// The content keys (D1 §7.6 for the first four).
  @visibleForTesting
  static const keyUsername = 'username';
  @visibleForTesting
  static const keyPassword = 'password';
  @visibleForTesting
  static const keyUrl = 'url';
  static const keyNotes = 'notes';

  /// The names of the entry's foreign string fields (D10 §2.2), as a list of
  /// `{name, protected}` maps. Read-only metadata the KDBX store records on
  /// read and never writes back: the fields themselves stay on the entry.
  @visibleForTesting
  static const keyForeignFields = 'foreignFields';

  /// How many attachments the entry carries — a count, never the bytes.
  @visibleForTesting
  static const keyAttachments = 'attachments';

  final String? username;

  /// The secret — behind [revealPassword], never as text.
  final WebworkProtectedValue? password;
  final String? url;

  /// Plain multi-line text (D10 §2.1), never rich text.
  final String? notes;
  final List<WebworkForeignField> foreignFields;
  final int attachmentCount;

  const WebworkPasswordFields({
    this.username,
    this.password,
    this.url,
    this.notes,
    this.foreignFields = const [],
    this.attachmentCount = 0,
  });

  /// Reads [section]'s content. Absent keys are absent fields; a `String`
  /// under `password` is refused with a [StateError] that names the section
  /// and **not** the value.
  factory WebworkPasswordFields.of(WebworkSection section) {
    final content = section.content;
    final secret = content[keyPassword];
    if (secret != null && secret is! WebworkProtectedValue) {
      throw StateError(
        'password section ${section.id} holds its secret as '
        '${secret.runtimeType}; a password section carries a '
        'WebworkProtectedValue under "$keyPassword" (D10 §2.3)',
      );
    }
    final foreign = content[keyForeignFields];
    return WebworkPasswordFields(
      username: content[keyUsername]?.toString(),
      password: secret as WebworkProtectedValue?,
      url: content[keyUrl]?.toString(),
      notes: content[keyNotes]?.toString(),
      foreignFields: [
        if (foreign is List)
          for (final entry in foreign)
            if (entry is Map) WebworkForeignField.fromMap(entry),
      ],
      attachmentCount: switch (content[keyAttachments]) {
        final int n => n,
        _ => 0,
      },
    );
  }

  /// The secret, through the one accessor that exists for the purpose
  /// (D10 §2.3). Null when the section holds no password.
  String? revealPassword() => password?.reveal();

  /// How many foreign fields and attachments the entry preserves — what the
  /// D10 §5 footer counts.
  int get preservedCount => foreignFields.length + attachmentCount;

  /// The content map a section with these fields holds. Absent fields emit
  /// no key, so a section read from an entry and one built here agree.
  Map<String, Object?> toContent() => {
        if (username != null) keyUsername: username,
        if (password != null) keyPassword: password,
        if (url != null) keyUrl: url,
        if (notes != null) keyNotes: notes,
        if (foreignFields.isNotEmpty)
          keyForeignFields: [for (final f in foreignFields) f.toMap()],
        if (attachmentCount > 0) keyAttachments: attachmentCount,
      };
}
