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
