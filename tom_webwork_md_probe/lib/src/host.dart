/// The probe's MD Browser host: it answers every page → host message of
/// `doc/md_browser_page_protocol.md` (version 1, all six capabilities) from
/// Dart, over documents held in memory.
///
/// The text-changing decisions are lib/src/decisions.dart's (the TomSpecs
/// runtime). What a host does outside the page — opening an editor, an
/// external viewer, an agent's assist, the user's own file dialog — is
/// answered as the protocol asks and otherwise only logged: the probe has no
/// editor and no agent.
library;

import 'dart:async';

import 'package:markdown/markdown.dart' as md;

import 'decisions.dart';
import 'page_assets.dart';

/// Sends one host → page message.
typedef PageSender = void Function(Map<String, Object?> message);

/// One page → host message the host received.
class ReceivedMessage {
  ReceivedMessage(this.type, this.bytes, this.at, {this.transport = false});

  final String type;
  final int bytes;
  final DateTime at;

  /// A probe transport message (`__probeTransport`): received and counted,
  /// not acted on.
  final bool transport;
}

/// The host of one panel.
class ProbeHost {
  ProbeHost({
    required this.send,
    required Map<String, String> documents,
    required String shown,
    this.author = 'Probe Reader',
    this.memberId = 'probe',
    Duration assistStep = const Duration(milliseconds: 200),
  }) : documents = Map.of(documents),
       _assistStep = assistStep,
       _history = [shown],
       _positions = {} {
    if (!this.documents.containsKey(shown)) {
      throw ArgumentError.value(shown, 'shown', 'not a document');
    }
  }

  final PageSender send;

  /// The host's files: path → text. Writes land here.
  final Map<String, String> documents;

  final String author;
  final String memberId;
  final Duration _assistStep;

  final List<String> _history;
  int _at = 0;
  final Map<String, Object?> _positions;
  bool _crlf = false;
  int openEditors = 0;
  String? pageVersion;

  /// Every message received, in order.
  final List<ReceivedMessage> received = [];

  /// Every page → host message type received.
  final Set<String> types = {};

  /// Messages the host answered with a log entry only (no editor, no viewer).
  final List<String> log = [];

  final _events = StreamController<Map<String, Object?>>.broadcast();

  /// The page → host messages, as they arrive (after the host acted).
  Stream<Map<String, Object?>> get events => _events.stream;

  String get shown => _history[_at];

  /// The `mdContent` of [path], as the extension's host composes it.
  Map<String, Object?> mdContent(
    String path, {
    String? anchor,
    Object? position,
    String? tag,
  }) {
    final text = documents[path];
    if (text == null) {
      return {'type': 'mdContent', 'content': '', 'error': 'No file $path.'};
    }
    final (shownText, lineMap) = _crlf ? _convert(text) : (text, null);
    return {
      'type': 'mdContent',
      'content': shownText,
      'filePath': path,
      'relativePath': path,
      'fileName': path.split('/').last,
      'anchor': ?anchor,
      'position': ?position,
      'author': author,
      'memberId': memberId,
      'liveMode': false,
      'crlf': _crlf,
      'lineMap': lineMap,
      '__probeTag': ?tag,
    };
  }

  /// Escaped (`\n`) line breaks turned into lines; the map gives each shown
  /// line its line in the file.
  static (String, List<int>?) _convert(String text) {
    final shown = <String>[];
    final map = <int>[];
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      for (final part in lines[i].split(r'\n')) {
        shown.add(part);
        map.add(i);
      }
    }
    return (shown.join('\n'), map.length == lines.length ? null : map);
  }

  void _show(String path, {String? anchor, Object? position}) {
    _out(mdContent(path, anchor: anchor, position: position));
  }

  void _navState() => _out({
    'type': 'navState',
    'canGoBack': _at > 0,
    'canGoForward': _at < _history.length - 1,
  });

  void _goTo(String path, {String? anchor}) {
    _history
      ..removeRange(_at + 1, _history.length)
      ..add(path);
    _at = _history.length - 1;
    _show(path, anchor: anchor);
    _navState();
  }

  /// The round-trip mark of the message being answered (`__probeAck`):
  /// copied onto every reply, so the probe can time the round trip. The
  /// page ignores the field.
  Object? _ack;

  void _out(Map<String, Object?> message) =>
      send(_ack == null ? message : {...message, '__probeAck': _ack});

  /// Handles one page → host message ([bytes]: its size on the wire).
  Future<void> handle(Map<String, Object?> msg, {int bytes = 0}) async {
    final type = msg['type'];
    if (type is! String) return;
    final transport = msg['__probeTransport'] == true;
    received.add(
      ReceivedMessage(type, bytes, DateTime.now(), transport: transport),
    );
    types.add(type);
    _ack = msg['__probeAck'];
    try {
      if (!transport) await _act(type, msg);
    } finally {
      _ack = null;
    }
    _events.add(msg);
  }

  /// Shows [path] (added to the documents when [text] is given), as a
  /// navigation does.
  void show(String path, {String? text}) {
    if (text != null) documents[path] = text;
    _goTo(path);
  }

  Future<void> _act(String type, Map<String, Object?> msg) async {
    switch (type) {
      case 'webviewReady':
        pageVersion = '${msg['protocolVersion']}';
        if (msg['protocolVersion'] != mdBrowserProtocolVersion) {
          _out({
            'type': 'mdContent',
            'content': '',
            'error':
                'The page speaks protocol version ${msg['protocolVersion']}, '
                'this host version $mdBrowserProtocolVersion.',
          });
          return;
        }
        _show(shown);
        _out({'type': 'assistOverlay', 'view': null});
        _out(_groups());
      case 'reload':
        _show(shown);
      case 'reconnect':
        _show(shown);
        _out({'type': 'reconnected', 'filePath': shown, 'liveMode': false});
      case 'setCrlf':
        _crlf = msg['value'] == true;
        _show(shown);
      case 'openInEditor' || 'openExternal' || 'openMarkdownPreview':
        log.add(type);
      case 'renderMarkdown':
        _out({
          'type': 'markdownHtml',
          'title': msg['title'] ?? '',
          'html': safeMarkdownHtml('${msg['markdown'] ?? ''}'),
        });
      case 'applyEdit':
        _applyEdit(msg);
      case 'editState':
        openEditors = (msg['openEditors'] as num?)?.toInt() ?? 0;
      case 'reviewMark':
        _reviewMark(msg);
      case 'reviewAllChanges':
        _decideMany(msg, author: null);
      case 'reviewAuthorChanges':
        _decideMany(msg, author: '${msg['author'] ?? ''}');
      case 'assistQuestion':
        await _assist(msg);
      case 'assistCancel':
        _out({'type': 'assistOverlay', 'view': null});
      case 'askAnswer':
        _out({
          'type': 'askBarClear',
          'requestId': msg['requestId'],
          'note': 'Answered: ${msg['button']}',
        });
      case 'askKeepFile':
        log.add('askKeepFile ${msg['keepFile']}');
      case 'navigateLink':
        _navigate(msg);
      case 'goBack' || 'goForward':
        _positions[shown] = msg['position'];
        final next = _at + (type == 'goBack' ? -1 : 1);
        if (next < 0 || next >= _history.length) return;
        _at = next;
        _show(shown, position: _positions[shown]);
        _navState();
      case 'readingPosition':
        _positions['${msg['filePath']}'] = msg['position'];
      case 'mdBrowserGetGroups':
        _out(_groups());
      case 'mdBrowserGetFiles':
        _out({
          'type': 'mdBrowserFiles',
          'files': documents.keys.toList(),
          'selectedFile': shown,
        });
      case 'mdBrowserLoadFile':
        final file = '${msg['file'] ?? ''}';
        if (documents.containsKey(file) && file != shown) _goTo(file);
      case 'mdBrowserBrowseFile':
        final file = documents.keys.first;
        _out({'type': 'mdBrowserBrowsedFile', 'file': file});
    }
  }

  Map<String, Object?> _groups() => {
    'type': 'mdBrowserGroups',
    'groups': [
      {'id': 'probe', 'label': 'Probe documents'},
    ],
    'projects': const <Object>[],
    'quests': const <Object>[],
  };

  void _applyEdit(Map<String, Object?> msg) {
    void reply(bool ok, [String? error]) => _out({
      'type': 'editResult',
      'ok': ok,
      'error': ?error,
      'editId': msg['editId'],
    });
    final path = '${msg['filePath']}';
    if (path != shown || !documents.containsKey(path)) {
      reply(false, 'The page shows another document.');
      return;
    }
    final result = applyMdLineEdit(
      documents[path]!,
      startLine: (msg['startLine'] as num).toInt(),
      endLine: (msg['endLine'] as num).toInt(),
      expected: '${msg['expected'] ?? ''}',
      replacement: '${msg['replacement'] ?? ''}',
    );
    if (!result.ok) {
      reply(false, result.reason);
      log.add('edit refused: ${result.reason}');
      return;
    }
    documents[path] = result.text!;
    // The reply first: the page patches its view and skips the refresh.
    reply(true);
    _show(path);
  }

  void _reviewMark(Map<String, Object?> msg) {
    final path = '${msg['filePath']}';
    final text = documents[path];
    if (text != null && path == shown) {
      const decisions = ['accept', 'reject', 'remove', 'comment', 'edit'];
      final decision = decisions.contains(msg['decision'])
          ? '${msg['decision']}'
          : 'accept';
      final result = reviewMarkEdit(
        text,
        startLine: (msg['startLine'] as num).toInt(),
        endLine: (msg['endLine'] as num).toInt(),
        expected: '${msg['expected'] ?? ''}',
        markup: '${msg['markup'] ?? ''}',
        occurrence: (msg['occurrence'] as num?)?.toInt() ?? 0,
        decision: decision,
        text: msg['text'] is String ? msg['text'] as String : null,
      );
      if (result.ok) {
        documents[path] = result.text!;
        _show(path);
      } else {
        log.add('mark refused: ${result.reason}');
      }
    }
    _out({'type': 'actionDone'});
  }

  void _decideMany(Map<String, Object?> msg, {required String? author}) {
    final path = '${msg['filePath']}';
    final text = documents[path];
    final accept = msg['decision'] != 'reject';
    if (text != null && path == shown && author != '') {
      final (next, decided) = author == null
          ? decideAllChanges(text, accept: accept)
          : decideAuthorChanges(text, author: author, accept: accept);
      if (decided > 0) {
        documents[path] = next;
        _show(path);
      }
      log.add('decided $decided');
    }
    _out({'type': 'actionDone'});
  }

  Future<void> _assist(Map<String, Object?> msg) async {
    final started = DateTime.now().toUtc().toIso8601String();
    final view = {
      'id': 'probe-assist',
      'label': msg['use'] == 'grillMe' ? 'Grill me' : 'Explain in detail',
      'questionId': msg['questionId'],
      'file': msg['filePath'],
      'phase': 'thinking',
      'startedAt': started,
      'phaseSince': started,
    };
    _out({'type': 'assistOverlay', 'view': view});
    await Future<void>.delayed(_assistStep);
    _out({'type': 'assistOverlay', 'view': null});
  }

  void _navigate(Map<String, Object?> msg) {
    _positions['${msg['filePath']}'] = msg['position'];
    final href = '${msg['href'] ?? ''}';
    if (href.startsWith('#')) {
      _out({'type': 'scrollToAnchor', 'anchor': href.substring(1)});
      return;
    }
    final hash = href.indexOf('#');
    final file = hash < 0 ? href : href.substring(0, hash);
    final anchor = hash < 0 ? null : href.substring(hash + 1);
    if (documents.containsKey(file)) {
      _goTo(file, anchor: anchor);
    } else {
      log.add('link $href');
    }
  }

  /// [markdown] as safe HTML (protocol § 4 `renderMarkdown`): GitHub's
  /// Markdown without raw HTML, which is shown as text.
  static String safeMarkdownHtml(String markdown) {
    final set = md.ExtensionSet.gitHubFlavored;
    final document = md.Document(
      blockSyntaxes: [
        for (final s in set.blockSyntaxes)
          if (s is! md.HtmlBlockSyntax) s,
      ],
      inlineSyntaxes: [
        for (final s in set.inlineSyntaxes)
          if (s is! md.InlineHtmlSyntax) s,
      ],
      // Without it the document adds CommonMark's set, raw HTML included.
      extensionSet: md.ExtensionSet.none,
      encodeHtml: true,
      withDefaultBlockSyntaxes: true,
      withDefaultInlineSyntaxes: true,
    );
    return '${md.renderToHtml(document.parseLines(markdown.split('\n')))}\n';
  }

  /// Closes [events].
  Future<void> dispose() => _events.close();
}
