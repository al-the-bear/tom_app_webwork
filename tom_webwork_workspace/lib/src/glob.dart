/// The glob language of D36 §4.1 filter rules and of `.gitignore` lines.
///
/// `*` is any run of characters within one path segment, `**` any run across
/// segments (so `**/x` matches `x` at every depth, the root included), `?` one
/// character within a segment, `{a,b}` either alternative and `[…]` a
/// character class. A glob is matched against a whole path relative to the
/// root, with `/` separators, case-sensitively.
library;

/// A compiled glob.
class WebworkGlob {
  /// The glob as written.
  final String pattern;

  final RegExp _regExp;

  WebworkGlob(this.pattern) : _regExp = RegExp('^${_translate(pattern)}\$');

  /// Whether [path] (relative, `/`-separated) matches.
  bool matches(String path) => _regExp.hasMatch(path);

  static String _translate(String glob) {
    final out = StringBuffer();
    var i = 0;
    var braces = 0;
    while (i < glob.length) {
      final c = glob[i];
      switch (c) {
        case '*':
          if (i + 1 < glob.length && glob[i + 1] == '*') {
            final slashAfter = i + 2 < glob.length && glob[i + 2] == '/';
            if (slashAfter) {
              // `**/` — any number of whole segments, none included.
              out.write('(?:.*/)?');
              i += 3;
            } else {
              out.write('.*');
              i += 2;
            }
          } else {
            out.write('[^/]*');
            i += 1;
          }
        case '?':
          out.write('[^/]');
          i += 1;
        case '{':
          braces++;
          out.write('(?:');
          i += 1;
        case '}' when braces > 0:
          braces--;
          out.write(')');
          i += 1;
        case ',' when braces > 0:
          out.write('|');
          i += 1;
        case '[':
          final end = glob.indexOf(']', i + 1);
          if (end == -1) {
            out.write(r'\[');
            i += 1;
          } else {
            var body = glob.substring(i + 1, end);
            if (body.startsWith('!')) body = '^${body.substring(1)}';
            out.write('[${body.replaceAll(r'\', r'\\')}]');
            i = end + 1;
          }
        default:
          out.write(RegExp.escape(c));
          i += 1;
      }
    }
    return out.toString();
  }

  @override
  String toString() => pattern;
}

/// The rules of one `.gitignore` file, in the folder [base] (relative to the
/// root, `''` for the root itself).
///
/// The parts of git's matching the browser needs: comments, blank lines,
/// `!` negation, a trailing `/` for folders only, a leading or inner `/`
/// anchoring the pattern to [base], and otherwise a match at any depth below
/// it. Later lines override earlier ones, as in git.
class WebworkGitignore {
  final String base;
  final List<_IgnoreLine> _lines;

  WebworkGitignore._(this.base, this._lines);

  /// Parses the text of the `.gitignore` in [base].
  factory WebworkGitignore.parse(String base, String text) {
    final lines = <_IgnoreLine>[];
    for (var raw in text.split('\n')) {
      raw = raw.trimRight();
      if (raw.endsWith('\r')) raw = raw.substring(0, raw.length - 1);
      if (raw.isEmpty || raw.startsWith('#')) continue;
      var negate = false;
      if (raw.startsWith('!')) {
        negate = true;
        raw = raw.substring(1);
      } else if (raw.startsWith(r'\!') || raw.startsWith(r'\#')) {
        raw = raw.substring(1);
      }
      var directoryOnly = false;
      if (raw.endsWith('/')) {
        directoryOnly = true;
        raw = raw.substring(0, raw.length - 1);
      }
      if (raw.isEmpty) continue;
      final anchored = raw.contains('/');
      if (raw.startsWith('/')) raw = raw.substring(1);
      final glob = anchored ? raw : '**/$raw';
      lines.add(_IgnoreLine(WebworkGlob(glob), negate, directoryOnly));
    }
    return WebworkGitignore._(base, lines);
  }

  /// This file's verdict on [path] — ignored, re-included, or null when no
  /// line speaks to it. [path] is relative to the root.
  bool? verdict(String path, {required bool isDirectory}) {
    final String local;
    if (base.isEmpty) {
      local = path;
    } else if (path.startsWith('$base/')) {
      local = path.substring(base.length + 1);
    } else {
      return null;
    }
    bool? result;
    for (final line in _lines) {
      if (line.directoryOnly && !isDirectory) continue;
      if (line.glob.matches(local)) result = !line.negate;
    }
    return result;
  }
}

class _IgnoreLine {
  final WebworkGlob glob;
  final bool negate;
  final bool directoryOnly;

  const _IgnoreLine(this.glob, this.negate, this.directoryOnly);
}
