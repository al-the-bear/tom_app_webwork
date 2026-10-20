/// woneqr57 — the D29 `web_embed` reservation: the block's model and
/// validation (§9.2), the sanitizer that runs on store and on render (§9.3)
/// with the D3 §1.2 `publishing.embedHosts` setting, the per-target
/// projection through the D5 §7 visitor (§9.4), and the publish-root refusal
/// of §11.
library;

import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

const idRoot = 'e5700000-0000-4000-8000-000000000001';
const idText = 'e5700000-0000-4000-8000-000000000002';
const idHost = 'e5700000-0000-4000-8000-000000000003';
const idSecret = 'e5700000-0000-4000-8000-000000000004';

const youtube = 'https://www.youtube.com/embed/abc';

Map<String, Object?> webEmbed(Map<String, Object?> data) => {
      'type': WebworkBlockType.webEmbed.wire,
      'data': data,
    };

Map<String, Object?> iframeEmbed({
  String src = youtube,
  String? caption = 'The talk',
}) =>
    webEmbed({'mode': 'iframe', 'src': src, 'caption': ?caption});

Map<String, Object?> htmlEmbed(String html, {String? caption}) =>
    webEmbed({'mode': 'html', 'html': html, 'caption': ?caption});

Map<String, Object?> paragraph(String text) => {
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

WebworkDocument documentWith(
  List<Object?> blocks, {
  List<Object?>? hostBlocks,
}) =>
    WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
      ),
      WebworkSection(
        id: idText,
        headline: 'Note',
        type: WebworkSectionType.text,
        content: {'format': webworkDocFormat, 'blocks': blocks},
      ),
      WebworkSection(
        id: idHost,
        headline: 'Host',
        type: WebworkSectionType.text,
        content: {
          'format': webworkDocFormat,
          'blocks': hostBlocks ?? const [],
        },
      ),
      WebworkSection(
        id: idSecret,
        headline: 'Bank',
        type: WebworkSectionType.password,
        content: {'username': 'u', 'password': TomProtectedValue.of('p')},
      ),
    ]);

/// Every tag and attribute in [html] is one the sanitizer may write, and no
/// URL in it carries a script or data scheme — the invariant every hostile
/// input is held to, whatever else its case asserts.
void expectSafe(String html) {
  const attributes = {
    'href', 'title', 'src', 'alt', 'width', 'height', 'allowfullscreen', //
    'rel', 'sandbox',
  };
  for (final tag in RegExp(r'<\/?([^\s>/]+)').allMatches(html)) {
    expect(webworkEmbedAllowedTags, contains(tag.group(1)),
        reason: 'tag <${tag.group(1)}> in $html');
  }
  for (final open in RegExp(r'<[a-z0-9]+([^>]*)>').allMatches(html)) {
    for (final attribute in RegExp(r'\s([^\s="]+)(="[^"]*")?')
        .allMatches(open.group(1)!)) {
      expect(attributes, contains(attribute.group(1)),
          reason: 'attribute ${attribute.group(1)} in $html');
    }
  }
  final lower = html.toLowerCase();
  expect(lower, isNot(contains('javascript:')));
  expect(lower, isNot(contains('="data:')));
  expect(lower, isNot(contains('expression(')));
  expect(lower, isNot(contains('srcdoc')));
}

void main() {
  // ───────────────────────────────────────────────────────────────────────
  group('1 — §9.2 the block model and its validation', () {
    test('WONEQR57-1a: an html block and an iframe block on the host list '
        'are valid [1005]', () {
      expect(webworkWebEmbedBlockProblem(htmlEmbed('<p>x</p>')['data'] as Map),
          isNull);
      expect(webworkWebEmbedBlockProblem(iframeEmbed()['data'] as Map),
          isNull);
      expect(
          webworkWebEmbedBlockProblem(
              iframeEmbed(caption: null)['data'] as Map),
          isNull);
    });

    test('WONEQR57-1b: mode is html or iframe with exactly the matching one '
        'of html/src [1005]', () {
      String? problem(Map<String, Object?> data) =>
          webworkWebEmbedBlockProblem(data);
      expect(problem({'html': '<p>x</p>'}), 'it has no mode');
      expect(problem({'mode': 'video', 'src': youtube}),
          contains('neither html nor iframe'));
      expect(problem({'mode': 'html', 'html': '<p>x</p>', 'src': youtube}),
          'an html embed carries a src');
      expect(problem({'mode': 'html'}), 'an html embed carries no html');
      expect(problem({'mode': 'html', 'html': ''}),
          'an html embed carries no html');
      expect(problem({'mode': 'iframe', 'src': youtube, 'html': '<p>'}),
          'an iframe embed carries html');
      expect(problem({'mode': 'iframe'}), 'an iframe embed carries no src');
      expect(problem({'mode': 'iframe', 'src': youtube, 'caption': 3}),
          'its caption is not text');
    });

    test('WONEQR57-1c: an iframe src must be https, carry no user info or '
        'port, and name a listed host exactly [1005]', () {
      String? src(String value) =>
          webworkWebEmbedBlockProblem({'mode': 'iframe', 'src': value});
      expect(src('http://www.youtube.com/embed/x'), contains('https'));
      expect(src('javascript:alert(1)'), contains('https'));
      expect(src('https://evil.example/x'), contains('not on'));
      expect(src('https://www.youtube.com.evil.example/x'), contains('not on'));
      expect(src('https://evil.youtube.com/x'), contains('not on'));
      expect(src('https://www.youtube.com@evil.example/'),
          contains('user info'));
      expect(src('https://www.youtube.com:8443/x'), contains('port'));
      expect(src(r'https://evil.example\@www.youtube.com/'),
          contains('well-formed'));
      expect(src('HTTPS://WWW.YOUTUBE.COM/embed/x'), isNull);
    });

    test('WONEQR57-1d: an invalid block is kept verbatim by the write and '
        'shown as a marker that does not echo its html [1005]', () {
      final invalid = webEmbed({
        'mode': 'html',
        'html': '<script>alert(1)</script>',
        'src': youtube,
        'later': {'kept': true},
      });
      final stored = webworkNormalizeTextBlocks([invalid]);
      expect(stored.single, invalid);

      final warnings = <String>[];
      final blocks = const WebworkRichTextCodec().project(
        {'blocks': stored},
        warn: warnings.add,
      );
      final marker = blocks.single as WebworkMarkerBlock;
      expect(marker.kind, WebworkMarkerKind.invalidWebEmbed);
      expect(marker.text, contains('an html embed carries a src'));
      expect(marker.text, isNot(contains('script')));
      expect(warnings.single, contains('not shown'));
      expect(const WebworkHtmlEmitter().emit(blocks),
          isNot(contains('<script')));
    });

    test('WONEQR57-1e: an iframe off the host list is an invalid block — kept, '
        'and valid on a device whose setting lists the host [1005]', () {
      final block = iframeEmbed(src: 'https://maps.example.org/embed');
      expect(webworkNormalizeTextBlocks([block]).single, block);
      const codec = WebworkRichTextCodec();
      expect(codec.project({'blocks': [block]}).single,
          isA<WebworkMarkerBlock>());
      expect(
          codec.project({'blocks': [block]},
              embedHosts: ['maps.example.org']).single,
          isA<WebworkWebEmbedBlock>());
    });

    test('WONEQR57-1f: a valid block reaches the IR as a sanitized '
        'WebworkWebEmbedBlock, and the block cannot be built unsanitized '
        '[1005]', () {
      final embed = const WebworkRichTextCodec()
          .project({'blocks': [iframeEmbed()]}).single as WebworkWebEmbedBlock;
      expect(embed.mode, WebworkWebEmbedMode.iframe);
      expect(embed.src, youtube);
      expect(embed.caption, 'The talk');
      expect(embed.html, startsWith('<iframe src="$youtube"'));
      expect(embed.html, contains('sandbox="$webworkEmbedIframeSandbox"'));
      expect(
          () => WebworkWebEmbedBlock.sanitize(
              mode: WebworkWebEmbedMode.iframe, src: 'https://evil.example/'),
          throwsArgumentError);
      expect(
          WebworkWebEmbedBlock.sanitize(
                  mode: WebworkWebEmbedMode.html,
                  html: '<p onclick="x">Hi</p><script>bad()</script>')
              .html,
          '<p>Hi</p>');
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('2 — §9.3 the sanitizer', () {
    /// Hostile input → what must come out.
    const hostile = <String, String>{
      // Script tags, any case, any spelling.
      '<script>alert(1)</script>hi': 'hi',
      '<SCRIPT SRC=//evil.example/x.js></SCRIPT>ok': 'ok',
      '<ScRiPt>alert(1)</sCrIpT>ok': 'ok',
      '<script/xss src="//evil.example"></script>ok': 'ok',
      // The stray `<` is a character; the `<script>` after it swallows
      // everything to its end tag, as a browser's raw-text rule does.
      '<<script>script>alert(1)<</script>/script>': '&lt;/script&gt;',
      '<script>alert(1)': '',
      '<!--<script>alert(1)</script>-->ok': 'ok',
      // Event handlers.
      '<p onclick="alert(1)">x</p>': '<p>x</p>',
      '<P OnMouseOver="alert(1)">x</P>': '<p>x</p>',
      '<img src="https://ok.example/a.png" onerror="alert(1)">':
          '<img src="https://ok.example/a.png">',
      '<IMG SRC="https://ok.example/a.png" ONLOAD=alert(1)>':
          '<img src="https://ok.example/a.png">',
      '<img src=x onerror=alert(1)>': '',
      '<div onclick="alert(1)">t</div>': 't',
      // javascript: and data: URLs, encoded or not.
      '<a href="javascript:alert(1)">x</a>': '<a>x</a>',
      '<a href="JaVaScRiPt:alert(1)">x</a>': '<a>x</a>',
      '<a href="jav&#x61;script:alert(1)">x</a>': '<a>x</a>',
      '<a href="jav&#97;script&colon;alert(1)">x</a>': '<a>x</a>',
      '<a href="java&Tab;script:alert(1)">x</a>': '<a>x</a>',
      '<a href="java\tscript:alert(1)">x</a>': '<a>x</a>',
      '<a href=" &#14;javascript:alert(1)">x</a>': '<a>x</a>',
      '<a href="&#0000106&#0000097vascript:alert(1)">x</a>': '<a>x</a>',
      '<a href="data:text/html;base64,PHNjcmlwdD4=">x</a>': '<a>x</a>',
      '<img src="data:image/svg+xml,&lt;svg onload=alert(1)&gt;">': '',
      '<a href="vbscript:msgbox(1)">x</a>': '<a>x</a>',
      // Nested iframes, srcdoc, disallowed hosts.
      '<iframe src="$youtube"><iframe src="https://evil.example/"></iframe>'
              '</iframe>':
          '<iframe src="$youtube" sandbox="$webworkEmbedIframeSandbox">'
              '</iframe>',
      '<iframe srcdoc="<script>alert(1)</script>" src="$youtube"></iframe>':
          '<iframe src="$youtube" sandbox="$webworkEmbedIframeSandbox">'
              '</iframe>',
      '<iframe srcdoc="<script>alert(1)</script>"></iframe>': '',
      '<iframe src="https://evil.example/x"></iframe>': '',
      '<iframe src="javascript:alert(1)"></iframe>': '',
      '<IFRAME SRC="https://www.youtube.com@evil.example/"></IFRAME>': '',
      '<iframe src="$youtube" sandbox="allow-top-navigation"></iframe>':
          '<iframe src="$youtube" sandbox="$webworkEmbedIframeSandbox">'
              '</iframe>',
      // SVG, MathML and other plugin/foreign content.
      '<svg onload=alert(1)><circle r="4"/></svg>after': 'after',
      '<svg><script>alert(1)</script></svg>after': 'after',
      '<SVG/ONLOAD=alert(1)>': '',
      '<math><mtext><script>alert(1)</script></mtext></math>x': 'x',
      '<object data="https://evil.example/x.swf"></object>x': 'x',
      '<embed src="https://evil.example/x.swf">x': 'x',
      '<form action="javascript:alert(1)"><input value="x"></form>y': 'y',
      // Style expressions.
      '<p style="width:expression(alert(1))">x</p>': '<p>x</p>',
      '<style>p{background:url(javascript:alert(1))}</style>x': 'x',
      '<STYLE>@import "https://evil.example/x.css";</STYLE>x': 'x',
      // Entity tricks in text stay text.
      '&lt;script&gt;alert(1)&lt;/script&gt;':
          '&lt;script&gt;alert(1)&lt;/script&gt;',
      '<p title="&quot;&gt;&lt;script&gt;alert(1)&lt;/script&gt;">x</p>':
          '<p>x</p>',
      '<a title="&quot; onmouseover=&quot;alert(1)" href="https://ok.example">'
              'x</a>':
          '<a href="https://ok.example" '
              'title="&quot; onmouseover=&quot;alert(1)" '
              'rel="noopener noreferrer">x</a>',
      // An unterminated tag swallows the rest.
      '<img src="https://ok.example/a.png" onerror="alert(1)': '',
    };

    for (final (index, entry) in hostile.entries.indexed) {
      test('WONEQR57-2a.${index + 1}: hostile input is neutralized — '
          '${entry.key.replaceAll('\t', r'\t')} [1005]', () {
        final result = webworkSanitizeEmbedHtml(entry.key);
        expectSafe(result.html);
        // The attribute order of the expected output is the input's.
        if (entry.key.startsWith('<a title=')) {
          expect(result.html, contains('title="&quot; onmouseover='));
          expect(result.html, contains('href="https://ok.example"'));
          expect(result.html, isNot(contains(' onmouseover="')));
        } else {
          expect(result.html, entry.value);
        }
        // Idempotent: the output is already its own sanitized form.
        final again = webworkSanitizeEmbedHtml(result.html);
        expect(again.html, result.html);
        expect(again.report.isClean, isTrue,
            reason: again.report.toString());
      });
    }

    test('WONEQR57-2b: the allowlisted tags survive with their allowed '
        'attributes, and a clean fragment reports nothing [1005]', () {
      const clean = '<h2>Title</h2><p><strong>b</strong> <em>i</em> <u>u</u> '
          '<s>s</s> <code>c</code></p><ul><li>one</li></ul><ol><li>two</li>'
          '</ol><blockquote>q</blockquote><pre>p  re</pre><figure>'
          '<img src="https://ok.example/a.png" alt="A" width="40">'
          '<figcaption>cap</figcaption></figure><p>a<br>b</p>';
      final result = webworkSanitizeEmbedHtml(clean);
      expect(result.html, clean);
      expect(result.report.isClean, isTrue);
      expect(result.text, 'Title\nb i u s c\none\ntwo\nq\np re\ncap\na\nb');
    });

    test('WONEQR57-2c: every drop is in the report, by kind [1005]', () {
      final report = webworkSanitizeEmbedHtml(
        '<script>x</script><div class="c">t</div>'
        '<p onclick="y" style="z">p</p>'
        '<a href="javascript:x">a</a>'
        '<iframe src="https://evil.example/"></iframe>',
      ).report;
      expect(report.isClean, isFalse);
      expect(report.drops, [
        const WebworkSanitizationDrop(
            WebworkSanitizationDropKind.elementWithContent, 'script'),
        const WebworkSanitizationDrop(
            WebworkSanitizationDropKind.element, 'div'),
        const WebworkSanitizationDrop(
            WebworkSanitizationDropKind.eventHandler, 'p',
            attribute: 'onclick'),
        const WebworkSanitizationDrop(
            WebworkSanitizationDropKind.attribute, 'p',
            attribute: 'style'),
        const WebworkSanitizationDrop(WebworkSanitizationDropKind.url, 'a',
            attribute: 'href',
            detail: 'the scheme "javascript:" is not allowed'),
        const WebworkSanitizationDrop(
            WebworkSanitizationDropKind.iframeHost, 'iframe',
            detail: 'its host "evil.example" is not on publishing.embedHosts'),
      ]);
      expect(report.messages.first,
          'removed <script> and everything inside it');
    });

    test('WONEQR57-2d: the write sanitizes a valid html block and reports '
        'what it removed; a clean or iframe block is written as it was '
        '[1005]', () {
      final reports = <WebworkSanitizationReport>[];
      final stored = webworkNormalizeTextBlocks([
        htmlEmbed('<p onclick="x">Hi</p><script>bad()</script>',
            caption: 'c'),
        htmlEmbed('<p>Clean</p>'),
        iframeEmbed(),
      ], onSanitized: reports.add);
      expect((stored[0] as Map)['data'],
          {'mode': 'html', 'html': '<p>Hi</p>', 'caption': 'c'});
      expect(stored[1], htmlEmbed('<p>Clean</p>'));
      expect(stored[2], iframeEmbed());
      expect(reports, hasLength(1));
      expect(reports.single.kinds, {
        WebworkSanitizationDropKind.eventHandler,
        WebworkSanitizationDropKind.elementWithContent,
      });
    });

    test('WONEQR57-2e: a body changed outside the app is sanitized again on '
        'render, with a warning on the stream [1005]', () {
      final document =
          documentWith([htmlEmbed('<p>ok</p><img src=x onerror=alert(1)>')]);
      final stream = webworkRenderBackendStream(
        document: document,
        rootId: idText,
        target: WebworkBackendTarget.htmlSite,
      );
      final embed =
          stream.blocks.whereType<WebworkWebEmbedBlock>().single;
      expect(embed.html, '<p>ok</p>');
      expect(embed.report.isClean, isFalse);
      expect(stream.warnings.single, contains('sanitized again'));
    });

    test('WONEQR57-2f: publishing.embedHosts — absent is the default list, '
        'a list replaces it, and a non-host is refused [1005]', () {
      expect(WebworkPublishingSettings.decode(null).embedHosts,
          webworkDefaultEmbedHosts);
      expect(WebworkPublishingSettings.defaults.encode(), '');
      final custom = WebworkPublishingSettings.decode(
          'embedHosts:\n  - Maps.Example.org\n  - www.youtube.com\n');
      expect(custom.embedHosts, ['maps.example.org', 'www.youtube.com']);
      expect(WebworkPublishingSettings.decode(custom.encode()), custom);
      expect(
          WebworkPublishingSettings.decode('embedHosts: []\n').embedHosts,
          isEmpty);
      for (final bad in [
        'embedHosts: ["*.youtube.com"]',
        'embedHosts: ["https://youtube.com"]',
        'embedHosts: ["youtube.com:443"]',
        'embedHosts: ["localhost"]',
        'embedHosts: youtube.com',
        'hosts: []',
      ]) {
        expect(() => WebworkPublishingSettings.decode(bad),
            throwsA(isA<WebworkFormatException>()),
            reason: bad);
      }
    });

    test('WONEQR57-2g: the publishing group lives in the settings container '
        'and an empty list admits no iframe [1005]', () async {
      final credentials = Credentials(ProtectedValue.fromString('pw'));
      final store =
          TomKdbxSettingsStore(KdbxFormat().create(credentials, 's'),
            namespace: webworkSettingsNamespace)
            ..markAsSettings();
      expect(store.publishingSettings, WebworkPublishingSettings.defaults);
      store.publishingSettings =
          const WebworkPublishingSettings(embedHosts: []);
      final reopened = TomKdbxSettingsStore(await KdbxFormat()
          .read(Uint8List.fromList(await store.saveBytes()), credentials),
            namespace: webworkSettingsNamespace);
      final hosts = reopened.publishingSettings.embedHosts;
      expect(hosts, isEmpty);
      expect(
          webworkSanitizeEmbedHtml('<iframe src="$youtube"></iframe>',
                  embedHosts: hosts)
              .html,
          '');
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('3 — §9.4 per-target projection through the one walk', () {
    final iframeDoc = documentWith([iframeEmbed()]);
    final htmlDoc = documentWith(
        [htmlEmbed('<p>Hello <strong>web</strong></p>', caption: 'Snippet')]);

    test('WONEQR57-3a: the print HTML renders the sanitized iframe with its '
        'caption [1005]', () {
      final html = webworkRenderPrint(
        document: iframeDoc,
        rootId: idText,
        request: const WebworkPrintRequest(),
      ).html;
      expect(
          html,
          contains('<figure class="webwork-web-embed" data-mode="iframe">'
              '<iframe src="$youtube" sandbox="$webworkEmbedIframeSandbox">'
              '</iframe><figcaption>The talk</figcaption></figure>'));
      expect(html, isNot(contains('<script')));
      expect(html, isNot(contains(webworkWebEmbedOfflineNote)));
    });

    test('WONEQR57-3b: the htmlSite stream carries the embed itself, the '
        'office stream its degrade form [1005]', () {
      List<WebworkSerializedBlock> body(WebworkBackendTarget target) =>
          webworkRenderBackendStream(
            document: iframeDoc,
            rootId: idText,
            target: target,
          ).blocks;
      expect(body(WebworkBackendTarget.htmlSite).whereType<WebworkWebEmbedBlock>(),
          hasLength(1));
      final office = body(WebworkBackendTarget.office);
      expect(office.whereType<WebworkWebEmbedBlock>(), isEmpty);
      expect(const WebworkPlainTextEmitter().emit(office), [
        '# Note',
        'The talk',
        '[$youtube]($youtube)',
        webworkWebEmbedOfflineNote,
      ]);
    });

    test('WONEQR57-3c: the clipboard gets the degrade form in both flavors — '
        'no live iframe even in its HTML [1005]', () {
      final copy = webworkRenderClipboard(document: iframeDoc, rootId: idText);
      expect(copy.text,
          '# Note\nThe talk\n[$youtube]($youtube)\n$webworkWebEmbedOfflineNote');
      expect(copy.html, isNot(contains('<iframe')));
      expect(copy.html, contains('<a href="$youtube">$youtube</a>'));
      expect(copy.html, contains(webworkWebEmbedOfflineNote));
    });

    test('WONEQR57-3d: an html embed degrades to its caption and its words; '
        'the model context gets the same [1005]', () {
      final text = webworkRenderText(document: htmlDoc, rootId: idText).lines;
      expect(text, ['Snippet', 'Hello web', webworkWebEmbedOfflineNote]);
      final context = webworkRenderContext(document: htmlDoc, rootId: idText)
          .pages
          .map((page) => page.text)
          .join('\n');
      expect(context, contains('Hello web'));
      expect(context, isNot(contains('<strong>')));
      final site = webworkRenderBackendStream(
        document: htmlDoc,
        rootId: idText,
        target: WebworkBackendTarget.htmlSite,
      );
      expect(const WebworkHtmlEmitter().emit(site.blocks),
          contains('<p>Hello <strong>web</strong></p>'));
    });

    test('WONEQR57-3e: a web embed inside a transcluded section takes the '
        'form of the target the host is rendered for [1005]', () {
      final document = documentWith(
        [iframeEmbed()],
        hostBlocks: [
          paragraph('Before'),
          {
            'type': webworkEmbedBlockType,
            'data': {webworkEmbedRefKey: '#$idText'},
          },
        ],
      );
      final printed = webworkRenderPrint(
        document: document,
        rootId: idHost,
        request: const WebworkPrintRequest(),
      ).html;
      expect(printed, contains('<iframe src="$youtube"'));
      final copied = webworkRenderClipboard(document: document, rootId: idHost);
      expect(copied.html, isNot(contains('<iframe')));
      expect(copied.text, contains(webworkWebEmbedOfflineNote));
    });

    test('WONEQR57-3f: a host added to publishing.embedHosts reaches the '
        'render through the profile [1005]', () {
      final document =
          documentWith([iframeEmbed(src: 'https://maps.example.org/m')]);
      List<WebworkSerializedBlock> site(List<String> hosts) =>
          webworkRenderBackendStream(
            document: document,
            rootId: idText,
            target: WebworkBackendTarget.htmlSite,
            embedHosts: hosts,
          ).blocks;
      expect(site(webworkDefaultEmbedHosts).whereType<WebworkMarkerBlock>(),
          hasLength(1));
      expect(site(['maps.example.org']).whereType<WebworkWebEmbedBlock>(),
          hasLength(1));
    });

    test('WONEQR57-3g: the HTML targets are exactly print, presentation and '
        'htmlSite; the projection itself is target-free [1005]', () {
      expect({
        for (final target in WebworkSerializeTarget.values)
          if (target.rendersLiveEmbeds) target,
      }, {
        WebworkSerializeTarget.print,
        WebworkSerializeTarget.presentation,
        WebworkSerializeTarget.htmlSite,
      });
      // The undecorated words of the block — search reads these.
      final words = const WebworkRichTextCodec()
          .textLines({'blocks': [iframeEmbed()]});
      expect(words, ['The talk $youtube']);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('4 — §11 the publish root', () {
    test('WONEQR57-4a: a password section is refused as a publish root '
        '[1005]', () {
      final document = documentWith(const []);
      expect(webworkPublishRootRefusal(document.sections[idSecret]!),
          contains('password section cannot be published'));
    });

    test('WONEQR57-4b: any other section may be one [1005]', () {
      final document = documentWith(const []);
      for (final id in [idRoot, idText, idHost]) {
        expect(webworkPublishRootRefusal(document.sections[id]!), isNull);
      }
    });
  });
}
