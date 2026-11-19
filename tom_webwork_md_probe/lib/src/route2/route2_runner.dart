/// Route 2's measurements, the same as route 1's where they apply: render
/// and scrolling for a small and a large document, the latency of every
/// text-changing decision until it is on screen, the decisions answered
/// correctly, memory with several views, and on a phone touch, selection
/// and the keyboard over an answer field.
///
/// `--dart-define=PROBE_ONLY=memory,touch` runs only the steps named.
/// `PROBE_HOLD <json>` marks a few seconds in which tool/run_probe.py samples
/// from outside; `PROBE_TAP` / `PROBE_LONGPRESS` ask it for a touch (Android).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../decisions.dart';
import '../fixtures.dart';
import '../platform/web_support.dart';
import 'md_blocks.dart';
import 'md_browser_view.dart';
import 'md_inline.dart';
import 'md_review_engine.dart';
import 'md_spec_yaml.dart';
import 'md_spec_yaml_view.dart';
import 'route2_home.dart';

class Route2Runner {
  Route2Runner(this.surface, {this.log = _print});

  final Route2Surface surface;
  final void Function(String) log;

  static void _print(String line) {
    debugPrint(line, wrapWidth: 1 << 30);
    postLogLine(line);
  }

  final Map<String, Object?> result = {'route': 2};
  final List<String> errors = [];
  late final String _large = largeSomDocument();

  bool get _phone =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<Map<String, Object?>> run() async {
    result['platform'] = {
      'os': kIsWeb ? 'web' : defaultTargetPlatform.name,
      'largeLines': '\n'.allMatches(_large).length,
      'largeChars': _large.length,
      'release': kReleaseMode,
    };
    const only = String.fromEnvironment('PROBE_ONLY');
    final chosen = only.isEmpty ? null : only.split(',').toSet();
    Future<void> step(String name, Future<void> Function() body) async {
      if (chosen != null && !chosen.contains(name)) return;
      log('PROBE_STEP $name');
      try {
        await body();
      } on Object catch (e, s) {
        errors.add('$name: $e');
        log('PROBE_ERROR $name: $e\n$s');
      }
    }

    await step(
      'small',
      () => _render('small', '$smallDocument\n$reviewDocument'),
    );
    // Memory early, before the other steps leave garbage behind.
    await step('memory', _memory);
    await step('large', () => _render('large', _large));
    await step('scroll', _scroll);
    await step('edits', _edits);
    await step('decisions', _decisions);
    await step('yaml', _yaml);
    if (_phone) await step('touch', _touch);
    await surface.show(const []);
    result['errors'] = errors;
    final json = jsonEncode(result);
    const size = 800;
    final parts = (json.length + size - 1) ~/ size;
    for (var i = 0; i < parts; i++) {
      final end = math.min(json.length, (i + 1) * size);
      log('PROBE_RESULT_PART ${i + 1}/$parts ${json.substring(i * size, end)}');
    }
    return result;
  }

  static double _ms(Duration d) => d.inMicroseconds / 1000;

  static Map<String, Object?> _stats(List<double> ms) {
    if (ms.isEmpty) return {'n': 0};
    final s = [...ms]..sort();
    double at(double p) => s[math.min(s.length - 1, (p * s.length).floor())];
    double round(double v) => (v * 100).round() / 100;
    return {
      'n': s.length,
      'median': round(at(0.5)),
      'p95': round(at(0.95)),
      'max': round(s.last),
      'mean': round(s.reduce((a, b) => a + b) / s.length),
    };
  }

  /// Frame timings collected while [body] runs (and a little after, since
  /// the engine reports them in batches).
  Future<List<FrameTiming>> _frames(Future<void> Function() body) async {
    final frames = <FrameTiming>[];
    void collect(List<FrameTiming> t) => frames.addAll(t);
    SchedulerBinding.instance.addTimingsCallback(collect);
    try {
      await body();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    } finally {
      SchedulerBinding.instance.removeTimingsCallback(collect);
    }
    return frames;
  }

  /// Opens a view on [text] and measures until its first frame is on screen.
  Future<void> _render(String name, String text) async {
    await surface.show(const []);
    final c = MdBrowserController();
    final out = <String, Object?>{};
    late List<FrameTiming> frames;
    final total = Stopwatch()..start();
    frames = await _frames(() async {
      final parse = Stopwatch()..start();
      c.load(text);
      out['parseMs'] = _ms(parse.elapsed);
      await surface.show([c]);
      await WidgetsBinding.instance.endOfFrame;
      out['firstFrameMs'] = _ms(total.elapsed);
    });
    out['blocks'] = c.blocks.length;
    if (frames.isNotEmpty) {
      out['firstFrameBuildMs'] = _ms(frames.first.buildDuration);
      out['firstFrameRasterMs'] = _ms(frames.first.rasterDuration);
      out['firstFrameTotalMs'] = _ms(frames.first.totalSpan);
    }
    // Rendered again in the open view (a reload of the document).
    final again = Stopwatch()..start();
    c.load(text);
    await WidgetsBinding.instance.endOfFrame;
    out['againMs'] = _ms(again.elapsed);
    // Following a link to a heading far down (the list builds lazily, so the
    // jump estimates the offset, then lays out the target).
    final far = c.blocks.lastWhere((b) => b.kind == MdBlockKind.heading);
    final jump = Stopwatch()..start();
    final link = c.follow('#${far.anchor}');
    for (var i = 0; i < 10; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (_visible(c, far)) break;
    }
    out['followLinkMs'] = _ms(jump.elapsed);
    out['followLinkAction'] = link.action.name;
    out['followLinkReached'] = _visible(c, far);
    result[name] = out;
  }

  /// Whether [block]'s view is laid out within the viewport.
  bool _visible(MdBrowserController c, MdBlock block) {
    final ctx = c.contextOf(block);
    final box = ctx?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return false;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return false;
    final reveal = viewport.getOffsetToReveal(box, 0).offset;
    final pos = Scrollable.maybeOf(ctx!)?.position;
    return pos != null && (reveal - pos.pixels).abs() < pos.viewportDimension;
  }

  Future<Map<String, Object?>> _scrollOne(String text) async {
    final c = MdBrowserController()..load(text);
    final scroll = (await surface.show([c])).single;
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final position = scroll.position;
    // 240 frames at 60 Hz, as route 1: four seconds of steady scrolling.
    final distance = math.min(position.maxScrollExtent, 60000.0);
    if (distance <= 0) return {'scrollable': false};
    final frames = await _frames(
      () => scroll.animateTo(
        distance,
        duration: const Duration(seconds: 4),
        curve: Curves.linear,
      ),
    );
    // The first and the last interval border on idle time before and after
    // the animation; they are not frames of the scroll.
    final intervals = <double>[];
    for (var i = 2; i < frames.length - 1; i++) {
      final a = frames[i - 1].timestampInMicroseconds(FramePhase.vsyncStart);
      final b = frames[i].timestampInMicroseconds(FramePhase.vsyncStart);
      intervals.add((b - a) / 1000);
    }
    return {
      'scrollable': true,
      'distancePx': distance.round(),
      'frames': frames.length,
      'interval': _stats(intervals),
      'over33': intervals.where((v) => v > 33).length,
      'build': _stats([for (final f in frames) _ms(f.buildDuration)]),
      'raster': _stats([for (final f in frames) _ms(f.rasterDuration)]),
    };
  }

  Future<void> _scroll() async {
    // The small document repeated until it scrolls: alone it fits a screen.
    final small = List.filled(4, '$smallDocument\n$reviewDocument').join('\n');
    result['scroll'] = {
      'large': await _scrollOne(_large),
      'small': await _scrollOne(small),
    };
  }

  /// Each decision on the large document: the engine (runtime + splice) and
  /// until the changed block is on screen.
  Future<void> _edits() async {
    final c = MdBrowserController(author: 'probe')..load(_large);
    await surface.show([c]);
    await WidgetsBinding.instance.endOfFrame;
    final ops = <String, (List<double>, List<double>)>{
      for (final k in ['decide', 'comment', 'trackedEdit', 'answer'])
        k: ([], []),
    };
    Future<void> timed(
      String op,
      int index,
      DecisionResult Function() body,
    ) async {
      c.scrollToBlock(index);
      for (var i = 0; i < 6; i++) {
        await WidgetsBinding.instance.endOfFrame;
      }
      final sw = Stopwatch()..start();
      final r = body();
      final engine = _ms(sw.elapsed);
      await WidgetsBinding.instance.endOfFrame;
      final shown = _ms(sw.elapsed);
      if (!r.ok) throw StateError('$op refused: ${r.reason}');
      ops[op]!.$1.add(engine);
      ops[op]!.$2.add(shown);
    }

    for (var round = 0; round < 20; round++) {
      // Spread over the document: round r works near r/20 of it.
      int near(bool Function(MdBlock b) test) {
        final from = (c.blocks.length * round / 20).floor();
        for (var i = from; i < c.blocks.length; i++) {
          if (test(c.blocks[i])) return i;
        }
        return c.blocks.indexWhere(test);
      }

      final markAt = near(
        (b) => b.kind == MdBlockKind.paragraph && b.text.contains('{++'),
      );
      final markBlock = c.blocks[markAt];
      final mark = c.inline(markBlock).firstWhere((s) => s.mark != null).mark!;
      await timed(
        'decide',
        markAt,
        () => c.decide(markBlock, mark, MdMarkDecision.accept),
      );
      final plainAt = near(
        (b) =>
            b.kind == MdBlockKind.paragraph &&
            !b.text.contains('{') &&
            b.text.startsWith('Paragraph 0'),
      );
      final plain = c.blocks[plainAt];
      final w = plain.text.indexOf('store');
      await timed(
        'comment',
        plainAt,
        () => c.commentPassage(plain, w, w + 5, 'Which store?'),
      );
      final editAt = near(
        (b) =>
            b.kind == MdBlockKind.paragraph &&
            !b.text.contains('{') &&
            b.text.startsWith('Paragraph 3'),
      );
      final edit = c.blocks[editAt];
      await timed(
        'trackedEdit',
        editAt,
        () => c.trackedEdit(
          edit,
          edit.text.replaceFirst('within the bound', 'within one second'),
        ),
      );
      final qAt = near(
        (b) => b.kind == MdBlockKind.question && b.question!.open,
      );
      if (qAt >= 0) {
        final q = c.blocks[qAt];
        await timed('answer', qAt, () => c.answer(q, '(a) yes'));
      }
    }
    result['edits'] = {
      for (final e in ops.entries)
        e.key: {
          'engineMs': _stats(e.value.$1),
          'untilShownMs': _stats(e.value.$2),
        },
    };
  }

  /// Every text-changing decision the prototype offers, through the
  /// controller (what its buttons call), held to the runtime's own result.
  Future<void> _decisions() async {
    final checks = <String, bool>{};
    const author = 'probe';
    MdBrowserController fresh(String text) =>
        MdBrowserController(author: author)..load(text);
    MdBlock firstWith(MdBrowserController c, String s) =>
        c.blocks.firstWhere((b) => b.text.contains(s));
    MdInlineMark markOf(MdBrowserController c, MdBlock b, MdMarkKind k) =>
        c.inline(b).firstWhere((s) => s.mark?.kind == k).mark!;

    void decide(
      String name,
      String fixture,
      String find,
      MdMarkKind kind,
      MdMarkDecision d,
      bool accept,
    ) {
      final c = fresh(fixture);
      final b = firstWith(c, find);
      final m = markOf(c, b, kind);
      final want = decideMark(
        b.text,
        markup: mdRuntimeMarks(b.text)[m.index].markup,
        occurrence: mdRuntimeMarks(b.text)
            .take(m.index)
            .where((x) => x.markup == mdRuntimeMarks(b.text)[m.index].markup)
            .length,
        accept: accept,
      ).text;
      final r = c.decide(b, m, d);
      checks[name] = r.ok && c.text.contains(want!);
    }

    decide(
      'acceptInsertion',
      reviewDocument,
      '{++',
      MdMarkKind.insertion,
      MdMarkDecision.accept,
      true,
    );
    decide(
      'rejectInsertion',
      reviewDocument,
      '{++',
      MdMarkKind.insertion,
      MdMarkDecision.reject,
      false,
    );
    decide(
      'acceptDeletion',
      reviewDocument,
      '{--',
      MdMarkKind.deletion,
      MdMarkDecision.accept,
      true,
    );
    decide(
      'rejectSubstitution',
      reviewDocument,
      '{~~',
      MdMarkKind.substitution,
      MdMarkDecision.reject,
      false,
    );
    decide(
      'removeHighlight',
      reviewDocument,
      '{==',
      MdMarkKind.highlight,
      MdMarkDecision.accept,
      true,
    );
    decide(
      'removeComment',
      reviewDocument,
      '{>>',
      MdMarkKind.comment,
      MdMarkDecision.accept,
      true,
    );

    // A passage commented: read back by the runtime as a highlight with the
    // comment and the author.
    {
      final c = fresh(smallDocument);
      final b = firstWith(c, 'Dart host');
      final at = b.text.indexOf('Dart host');
      final r = c.commentPassage(b, at, at + 9, 'Which host?');
      final m = r.ok
          ? mdRuntimeMarks(firstWith(c, '{==Dart host==}').text)
          : const [];
      checks['commentPassage'] = m.any(
        (x) => x.comment == 'Which host?' && x.authors.contains(author),
      );
    }
    // A typed edit: tracked as marks by the author; accepting them gives the
    // edit, rejecting them the original.
    {
      final c = fresh(smallDocument);
      final b = firstWith(c, 'Dart host');
      final original = b.text;
      final edited = original.replaceFirst('a Dart host', 'the Dart host');
      final r = c.trackedEdit(b, edited);
      final now = firstWith(c, 'Dart host').text;
      checks['trackedEdit'] =
          r.ok &&
          mdRuntimeMarks(now).every((m) => m.authors.contains(author)) &&
          decideAllChanges(now, accept: true).$1 == edited &&
          decideAllChanges(now, accept: false).$1 == original;
    }
    // A second edit of the same passage updates its mark instead of nesting.
    {
      final c = fresh(smallDocument);
      var b = firstWith(c, 'Dart host');
      final original = b.text;
      c.trackedEdit(b, original.replaceFirst('a Dart host', 'the Dart host'));
      b = firstWith(c, 'Dart host');
      final r = c.trackedEdit(
        b,
        original.replaceFirst('a Dart host', 'one Dart host'),
      );
      final now = firstWith(c, 'Dart host').text;
      checks['trackedEditAgain'] =
          r.ok && decideAllChanges(now, accept: false).$1 == original;
    }
    // An answer.
    {
      final c = fresh(smallDocument);
      final b = c.blocks.firstWhere((x) => x.kind == MdBlockKind.question);
      final r = c.answer(b, '(a) callHandler');
      final q = c.blocks.firstWhere((x) => x.kind == MdBlockKind.question);
      checks['answer'] =
          r.ok && q.question!.answer.startsWith('(a) callHandler');
    }
    // A mark that is gone: refused, nothing written.
    {
      final c = fresh(reviewDocument);
      final b = firstWith(c, '{++');
      final m = markOf(c, b, MdMarkKind.insertion);
      c.decide(b, m, MdMarkDecision.accept);
      final before = c.text;
      final stale = c.blocks.firstWhere((x) => x.startLine == b.startLine);
      final r = mdDecideMark(stale.text, m, MdMarkDecision.accept);
      checks['refusedStale'] = !r.ok && c.text == before;
    }
    // A comment across a mark: refused.
    {
      final c = fresh(reviewDocument);
      final b = firstWith(c, '{++');
      final r = c.commentPassage(b, 0, b.text.length, 'x');
      checks['refusedAcrossMark'] = !r.ok;
    }
    result['decisions'] = {
      'checks': checks,
      'passed': checks.values.where((v) => v).length,
      'of': checks.length,
    };
  }

  /// Probe 3: a `*.tomspecs.yaml` reviewed through its rendition — load,
  /// render, and a mark decision, a comment and an answer written back into
  /// the YAML in memory.
  Future<void> _yaml() async {
    final out = <String, Object?>{};
    var sw = Stopwatch()..start();
    final assets = await mdLoadSpecAssets();
    if (assets == null) {
      result['yaml'] = {'skipped': 'no assets/spec (run tool/copy_spec.sh)'};
      return;
    }
    out['modelAndFixtureMs'] = _ms(sw.elapsed);
    final (model, fixture) = assets;
    out['yamlChars'] = fixture.length;
    sw = Stopwatch()..start();
    final doc = MdSpecYamlDocument.load(model, fixture);
    out['decodeMs'] = _ms(sw.elapsed);
    sw = Stopwatch()..start();
    final session = MdSpecYamlSession(doc, author: 'probe');
    out['renderAndEncodeMs'] = _ms(sw.elapsed);
    final c = session.controller;
    out['renditionLines'] = c.lineCount;
    out['blocks'] = c.blocks.length;
    sw = Stopwatch()..start();
    await surface.show([c]);
    await WidgetsBinding.instance.endOfFrame;
    out['firstFrameMs'] = _ms(sw.elapsed);

    final ops = <String, Object?>{};
    Future<void> timed(
      String name,
      int index,
      DecisionResult Function() body,
    ) async {
      c.scrollToBlock(index);
      for (var i = 0; i < 4; i++) {
        await WidgetsBinding.instance.endOfFrame;
      }
      final sw = Stopwatch()..start();
      final r = body();
      final engine = _ms(sw.elapsed);
      await WidgetsBinding.instance.endOfFrame;
      ops[name] = {
        'ok': r.ok,
        if (!r.ok) 'reason': r.reason,
        'totalMs': engine,
        'untilShownMs': _ms(sw.elapsed),
        ...session.last.toJson(),
      };
    }

    final markAt = c.blocks.indexWhere(
      (b) => b.kind == MdBlockKind.paragraph && b.text.contains('{@bob '),
    );
    final markBlock = c.blocks[markAt];
    final mark = c
        .inline(markBlock)
        .firstWhere((s) => s.mark?.isChange ?? false)
        .mark!;
    await timed(
      'decide',
      markAt,
      () => c.decide(markBlock, mark, MdMarkDecision.accept),
    );
    final plainAt = c.blocks.indexWhere(
      (b) =>
          b.kind == MdBlockKind.paragraph &&
          !b.text.contains('{') &&
          b.text.length > 80 &&
          doc.valueOf(b.text, section: session.sectionAt(b.startLine)) != null,
    );
    final plain = c.blocks[plainAt];
    final passage = plain.text.split(' ').take(3).join(' ');
    await timed(
      'comment',
      plainAt,
      () => c.commentPassage(plain, 0, passage.length, 'Too vague.'),
    );
    final qAt = c.blocks.indexWhere((b) => b.kind == MdBlockKind.question);
    final q = c.blocks[qAt];
    await timed('answer', qAt, () => c.answer(q, '(a) yes'));

    // What the YAML holds now, read back by the runtime.
    final back = MdSpecYamlDocument.load(model, session.yaml).annotations;
    out['ops'] = ops;
    out['writtenBack'] = {
      'markDecided': !session.yaml.contains('{@bob '),
      'comment': back.listMarks().any(
        (m) => m.comment == 'Too vague.' && m.authors.contains('probe'),
      ),
      'answer': back.list().any((a) => a.id == 'PQ-1' && a.answer == '(a) yes'),
    };
    result['yaml'] = out;
  }

  Future<void> _memory() async {
    final samples = <Map<String, Object?>>[];
    for (final views in [0, 1, 3, 5]) {
      final cs = [
        for (var i = 0; i < views; i++) MdBrowserController()..load(_large),
      ];
      await surface.show(cs);
      for (var i = 0; i < 10; i++) {
        await WidgetsBinding.instance.endOfFrame;
      }
      log('PROBE_HOLD ${jsonEncode({'panels': views})}');
      await Future<void>.delayed(const Duration(seconds: 5));
      final rss = processRss();
      final heap = jsHeapBytes();
      samples.add({
        'views': views,
        if (rss != null) 'appRssMb': (rss / 1048576).round(),
        if (heap != null) 'jsHeapMb': (heap / 1048576).round(),
      });
    }
    await surface.show(const []);
    result['memory'] = samples;
  }

  Future<void> _touch() async {
    final c = MdBrowserController()..load('$smallDocument\n$reviewDocument');
    await surface.show([c]);
    for (var i = 0; i < 5; i++) {
      await WidgetsBinding.instance.endOfFrame;
    }
    final out = <String, Object?>{};
    final (dpr, inset0) = surface.metrics();
    out['dpr'] = dpr;
    out['insetBefore'] = inset0;
    Future<Map<String, Object?>?> next(String event) => c.events.stream
        .firstWhere((e) => e['event'] == event)
        .timeout(const Duration(seconds: 60))
        .then<Map<String, Object?>?>((e) => e, onError: (_) => null);
    Rect? rectOf(GlobalKey key) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) return null;
      return box.localToGlobal(Offset.zero) & box.size;
    }

    // Where a screen pixel lands in the view: the view may not start at the
    // screen's top (the status bar), so a calibration tap measures it.
    final downs = StreamController<Offset>.broadcast();
    void route(PointerEvent e) {
      if (e is PointerDownEvent) downs.add(e.position);
    }

    GestureBinding.instance.pointerRouter.addGlobalRoute(route);
    Future<Offset?> down() => downs.stream.first
        .timeout(const Duration(seconds: 30))
        .then<Offset?>((o) => o, onError: (_) => null);
    var shift = Offset.zero;
    try {
      final size =
          View.of(c.firstAnswerField.currentContext!).physicalSize / dpr;
      final aim = Offset(size.width / 2, size.height / 2);
      final seen = down();
      log(
        'PROBE_TAP ${jsonEncode({'x': (aim.dx * dpr).round(), 'y': (aim.dy * dpr).round(), 'what': 'calibrate'})}',
      );
      final at = await seen;
      if (at != null) shift = aim - at;
      out['calibration'] = at == null
          ? null
          : {
              'aim': [aim.dx, aim.dy],
              'seen': [at.dx, at.dy],
            };
      FocusManager.instance.primaryFocus?.unfocus();
      await Future<void>.delayed(const Duration(seconds: 2));

      /// Touches [key]'s view at [frac] of its box until it lands inside.
      Future<Offset?> touch(
        GlobalKey key,
        String kind,
        String what,
        Offset frac,
      ) async {
        for (var attempt = 0; attempt < 3; attempt++) {
          final r = rectOf(key);
          if (r == null) return null;
          final target =
              r.topLeft + Offset(r.width * frac.dx, r.height * frac.dy);
          final p = target + shift;
          final seen = down();
          log(
            '$kind ${jsonEncode({'x': (p.dx * dpr).round(), 'y': (p.dy * dpr).round(), 'what': what})}',
          );
          final at = await seen;
          out['${what}Attempts'] = attempt + 1;
          if (at == null) return null;
          if (r.contains(at)) return at;
          shift += target - at;
          await Future<void>.delayed(const Duration(seconds: 2));
        }
        return null;
      }

      // A tap into the first question's answer field: focus, keyboard.
      final field = rectOf(c.firstAnswerField);
      out['fieldRect'] = field == null
          ? null
          : [field.left, field.top, field.width, field.height];
      final focus = next('focus');
      final hit = await touch(
        c.firstAnswerField,
        'PROBE_TAP',
        'answerField',
        const Offset(0.5, 0.5),
      );
      out['fieldTouch'] = hit == null ? null : [hit.dx, hit.dy];
      out['focus'] = await focus;
      double inset = 0;
      for (var i = 0; i < 20 && inset == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        inset = surface.metrics().$2;
      }
      out['keyboardInset'] = inset;
      FocusManager.instance.primaryFocus?.unfocus();
      await Future<void>.delayed(const Duration(seconds: 2));

      // A long press on the first paragraph: a selection. First the
      // keyboard down and the list back at the top (the field scrolled it).
      for (var i = 0; i < 20 && surface.metrics().$2 > 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      c.scrollToBlock(0);
      await Future<void>.delayed(const Duration(seconds: 1));
      final para = rectOf(c.firstParagraph);
      out['paragraphRect'] = para == null
          ? null
          : [para.left, para.top, para.width, para.height];
      final selection = next('selection');
      final pressed = await touch(
        c.firstParagraph,
        'PROBE_LONGPRESS',
        'paragraph',
        const Offset(0.2, 0.25),
      );
      out['paragraphTouch'] = pressed == null ? null : [pressed.dx, pressed.dy];
      out['selection'] = await selection;
    } finally {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(route);
      await downs.close();
    }
    result['touch'] = out;
  }
}
