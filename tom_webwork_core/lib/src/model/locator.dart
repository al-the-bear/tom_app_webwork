/// Locators as a reference writes them (format spec §4.1).
///
/// A cross-document reference records its document **relative to** the
/// document that holds it, so a pair of documents moved together keeps
/// resolving. These two functions are the whole conversion, in both
/// directions; everything that writes a locator uses the first and everything
/// that follows one uses the second, through the resolver port.
library;

import 'package:path/path.dart' as p;

/// [to] as a locator **relative to** the document at [from] (format spec
/// §4.1), when both are paths in the same place; [to] unchanged otherwise.
///
/// A locator with a scheme is relative only to another of the same scheme and
/// authority — `github:owner/repo/a` cannot be written relative to a file on
/// disk, and an absolute locator is then the only true one.
String webworkRelativeLocator({required String from, required String to}) {
  final scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:');
  final fromScheme = scheme.firstMatch(from)?.group(0);
  final toScheme = scheme.firstMatch(to)?.group(0);
  if (fromScheme != toScheme) return to;
  final prefix = fromScheme ?? '';
  final fromPath = from.substring(prefix.length);
  final toPath = to.substring(prefix.length);
  if (prefix.isNotEmpty) {
    // Same scheme: relative only inside the same first two segments
    // (owner/repo), which is what makes the two the same container.
    final a = fromPath.split('/');
    final b = toPath.split('/');
    if (a.length < 3 || b.length < 3 || a[0] != b[0] || a[1] != b[1]) {
      return to;
    }
  }
  return p.posix.relative(toPath, from: p.posix.dirname(fromPath));
}

/// The locator [ref] names, as seen from the document at [base] — the inverse
/// of [webworkRelativeLocator].
///
/// A locator with a scheme (`github:…`, `mem:…`) or an absolute path is
/// already absolute and comes back unchanged; a relative one is joined to
/// [base]'s directory and normalized, inside [base]'s scheme. So the pair
/// round-trips: `webworkAbsoluteLocator(base: from, ref:
/// webworkRelativeLocator(from: from, to: to)) == to` for any two locators in
/// the same container.
String webworkAbsoluteLocator({required String base, required String ref}) {
  final scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:');
  if (scheme.hasMatch(ref) || ref.startsWith('/')) return ref;
  final prefix = scheme.firstMatch(base)?.group(0) ?? '';
  final basePath = base.substring(prefix.length);
  final joined = p.posix.join(p.posix.dirname(basePath), ref);
  return '$prefix${p.posix.normalize(joined)}';
}

/// Whether [locator] names its document without reference to any holder: a
/// scheme (`github:…`, `mem:…`) or an absolute path. Such a locator is kept as
/// written wherever a reference is rewritten for another holder — a relative
/// one is re-relativized, an absolute one stays absolute.
bool webworkLocatorIsAbsolute(String locator) =>
    _scheme.hasMatch(locator) || locator.startsWith('/');

final _scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:');

/// The backend name of a locator with no `<scheme>:` prefix: the local
/// filesystem (D3 §2.2).
const webworkLocalBackend = 'local';

/// A `<scheme>:` prefix of **two or more** characters — the rule the local
/// filesystem backend uses to decline a locator, so a Windows drive letter
/// (`C:\…`) is a path and not a scheme.
final _backendScheme = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.\-]+):');

/// The storage backend [locator] lives on (D3 §2.2).
///
/// **The backend is the locator's scheme**: `github:o/r/x` is on `github`,
/// `mem:/x` on `mem`, and a locator with no scheme — an absolute or relative
/// path — on [webworkLocalBackend]. It is the same test each backend's
/// `handles` applies, read without a registry: a document model knows which
/// locator it was loaded under but not which backend object served it, and
/// "the same backend" has to be answerable from the reference alone.
///
/// Two repositories on GitHub are the **same** backend. D3 §2.2 forbids a
/// reference that crosses a backend, not one that crosses a container: a
/// reference into another repository is written absolute
/// ([webworkRelativeLocator] can do no better) and resolves through the same
/// transport, cache and key flow as one into the holder's own.
String webworkLocatorBackend(String locator) =>
    _backendScheme.firstMatch(locator)?.group(1)?.toLowerCase() ??
    webworkLocalBackend;

/// A reference whose locator names a different storage backend from the
/// document that holds it — refused in 1.0 (D3 §2.2).
class WebworkCrossBackendReference {
  /// The backend of the document that holds the reference.
  final String holderBackend;

  /// The backend the reference's locator names.
  final String targetBackend;

  /// The locator as written in the reference.
  final String locator;

  const WebworkCrossBackendReference({
    required this.holderBackend,
    required this.targetBackend,
    required this.locator,
  });

  /// The reason, in a sentence a person can act on.
  String get message =>
      '"$locator" is on the $targetBackend storage backend and this document '
      'is on $holderBackend. A reference stays within one backend in Webwork '
      '1.0: move the two documents to the same place, or copy the section.';

  @override
  String toString() => 'WebworkCrossBackendReference($message)';
}

/// Why [written], a reference locator held by the document loaded under
/// [holder], is refused — or null when it stays on [holder]'s backend.
///
/// A relative locator resolves inside its holder's backend by construction
/// ([webworkAbsoluteLocator] keeps the holder's scheme), so only an absolute
/// one — a scheme, or an absolute path inside a remote document — can cross.
WebworkCrossBackendReference? webworkCrossBackendReference({
  required String holder,
  required String written,
}) {
  final holderBackend = webworkLocatorBackend(holder);
  final targetBackend = webworkLocatorBackend(
      webworkAbsoluteLocator(base: holder, ref: written));
  if (holderBackend == targetBackend) return null;
  return WebworkCrossBackendReference(
    holderBackend: holderBackend,
    targetBackend: targetBackend,
    locator: written,
  );
}
