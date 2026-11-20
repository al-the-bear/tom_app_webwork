#!/usr/bin/env python3
"""How long the MD Browser page takes to render the probe's large SOM
document in WebKit (a visible WKWebView) and in Chrome, and where the time
goes: the page's task runner is instrumented (time per task, the gaps between
tasks), the probe's own render check times the whole render, and afterwards
one lexer part is timed with and without the page's `marked` extensions.

  python3 tool/lex_timing/lex_timing.py [--main <main.js>] [--lex-part <chars>]
                                        [--engine webkit|chrome|both]

--main: the page script (default: the probe's copy, assets/page/markdownBrowser/
main.js; pass the extension's media/markdownBrowser/main.js to measure it);
--lex-part: replace the page's LEX_PART_CHARS. macOS only (swiftc, Chrome).
Everything is written under build/lex_timing/. Found and used by webwork
mdprobe3 (md_browser_probe.webwork.md, Route 1 > Findings, item 2).
"""
import argparse, json, os, re, subprocess, time

HERE = os.path.dirname(os.path.abspath(__file__))
PROBE = os.path.dirname(os.path.dirname(HERE))
P = os.path.join(PROBE, 'assets', 'page') + os.sep
OUT = os.path.join(PROBE, 'build', 'lex_timing')
CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'


def compose(main_js, out, lex_part, doc_path):
    html = open(P + 'index.html').read()
    def asset(name):
        if name == 'markdownBrowser/main.js':
            t = open(main_js).read()
            # instrumentation
            t = t.replace("""            function run() {
                if (gen !== renderGen) { return; }
                var started = Date.now();""", """            function run() {
                if (gen !== renderGen) { return; }
                var __P = window.__mdbProf; var __s = performance.now();
                __P.slices.push({ gap: __P.sched ? __s - __P.sched : 0, at: __s });
                var started = Date.now();""", 1)
            t = t.replace("""                        tasks[i++]();""", """                        var __t0 = performance.now(); var __n = tasks[i].name || 'anon'; tasks[i++]();
                        window.__mdbProf.tasks.push([__n, performance.now() - __t0]);""", 1)
            t = t.replace("""                            setTimeout(run, 0);
                            return;""", """                            window.__mdbProf.sched = performance.now(); window.__mdbProf.slices[window.__mdbProf.slices.length - 1].end = window.__mdbProf.sched;
                            setTimeout(run, 0);
                            return;""", 1)
            t = t.replace("""            if (sliced) { setTimeout(run, 0); } else { run(); }""", """            if (sliced) { window.__mdbProf.sched = performance.now(); setTimeout(run, 0); } else { run(); }""", 1)
            t = t.replace("""                scheduleLinePos();
            }
            contentArea.setAttribute('aria-busy', 'true');""", """                scheduleLinePos();
                window.__mdbProf.finish = performance.now();
            }
            contentArea.setAttribute('aria-busy', 'true');""", 1)
            t = t.replace("""        /** The render pieces of a lexed part (see buildPieces). */""", """        window.__mdbExp = { markedOptions: markedOptions, split: mdbSplitForLexing, LEX_PART_CHARS: LEX_PART_CHARS };
        /** The render pieces of a lexed part (see buildPieces). */""", 1)
            assert t.count('__mdbProf') >= 6, 'instrumentation did not apply'
            if lex_part:
                t = re.sub(r'var LEX_PART_CHARS = \d+;', 'var LEX_PART_CHARS = %d;' % lex_part, t, count=1)
            return t
        return open(P + name).read()
    html = re.sub(r'<link href="tomasset:([^"]+)" rel="stylesheet" ?/?>',
                  lambda m: '<style>\n' + asset(m.group(1)) + '\n</style>', html)
    html = re.sub(r'<script src="tomasset:([^"]+)"([^>]*)></script>',
                  lambda m: '<script' + m.group(2) + '>\n' + asset(m.group(1)).replace('</script', '<\\/script') + '\n</script>', html)
    html = html.replace('{"__tomProbeInit":true}', json.dumps({'protocolVersion': 1, 'capabilities': ['editing', 'reviewMarks', 'teamReview', 'assists', 'askBar', 'navigation']}))
    doc = open(doc_path).read()
    content = {'type': 'mdContent', 'content': doc, 'filePath': 'large.md', 'relativePath': 'large.md', 'fileName': 'large.md', 'author': 'probe', 'memberId': 'probe', 'liveMode': False, 'crlf': False, 'lineMap': None}
    head = """<script>
window.__mdbProf = { tasks: [], slices: [] };
window.__tomVscodeApi = { postMessage: function () {}, getState: function () { return {}; }, setState: function (s) { return s || {}; } };
window.__harnessContent = %s;
function __harnessDone(r) {
  var json = JSON.stringify(r); console.log('HARNESS_RESULT ' + json);
  var pre = document.createElement('pre'); pre.id = 'harnessResult'; pre.textContent = json; document.body.appendChild(pre);
  if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.done) { window.webkit.messageHandlers.done.postMessage(json); }
}
window.addEventListener('load', function () {
  setTimeout(function () {
    var P = window.__mdbProf; P.post = performance.now();
    window.postMessage(window.__harnessContent, '*');
    // the probe's render check (bridge_script.dart)
    var last = -1, stable = 0, checks = 0, checkMs = 0;
    setTimeout(function check() {
      var c0 = performance.now(); checks++;
      var area = document.querySelector('.content-area');
      var path = document.getElementById('filePath');
      var blocks = area ? area.querySelectorAll('.mdb-block').length : 0;
      var busy = path && path.hasAttribute('data-progress');
      if (!busy && blocks > 0 && blocks === last) { stable++; } else { stable = 0; }
      last = blocks;
      checkMs += performance.now() - c0;
      if (stable >= 2) {
        var renderedMs = performance.now() - P.post;
        var sh = area.scrollHeight;
        var byName = {};
        P.tasks.forEach(function (t) { var k = t[0]; byName[k] = byName[k] || [0, 0]; byName[k][0]++; byName[k][1] += t[1]; });
        var gaps = P.slices.map(function (s) { return s.gap; });
        var work = P.tasks.reduce(function (a, t) { return a + t[1]; }, 0);
        var E = window.__mdbExp, part = E.split(window.__harnessContent.content, E.LEX_PART_CHARS)[1].text, exp = {};
        function time(f) { var t = performance.now(); var r = f(); return [Math.round(performance.now() - t), r]; }
        var withExt = time(function () { return marked.lexer(part, E.markedOptions()); });
        exp.lexWithExtensionsMs = withExt[0]; exp.tokens = withExt[1].length;
        var plain = new marked.Marked();
        exp.lexNoExtensionsMs = time(function () { return plain.lexer(part, {}); })[0];
        exp.mdbBlocksMs = time(function () { return mdbBlocks(part, withExt[1]); })[0];
        exp.partChars = part.length;
        __harnessDone({ exp: exp, ua: navigator.userAgent, blocks: blocks, renderedMs: renderedMs,
          finishMs: P.finish - P.post, taskWorkMs: work, slices: P.slices.length,
          gapTotalMs: gaps.reduce(function (a, g) { return a + g; }, 0), gapMax: Math.max.apply(null, gaps),
          gapMedian: gaps.slice().sort(function (a, b) { return a - b; })[gaps.length >> 1],
          tasks: P.tasks.map(function (t) { return Math.round(t[1]); }), byTask: byName, checks: checks, checkMs: checkMs, scrollHeight: sh });
        return;
      }
      requestAnimationFrame(function () { setTimeout(check, 0); });
    }, 0);
  }, 1000);
});
</script>""" % json.dumps(content).replace('</', '<\\/')
    html = re.sub(r'<head[^>]*>', lambda m: m.group(0) + '\n' + head, html, count=1, flags=re.I)
    open(out, 'w').write(html)


def run_webkit(page):
    runner = os.path.join(OUT, 'wkwebview_runner')
    src = os.path.join(HERE, 'wkwebview_runner.swift')
    if not os.path.exists(runner) or os.path.getmtime(runner) < os.path.getmtime(src):
        subprocess.run(['swiftc', '-O', src, '-o', runner], check=True, capture_output=True)
    out = subprocess.run([runner, page], capture_output=True, text=True, timeout=400).stdout
    i = out.find('RESULT ')
    return json.loads(out[i + 7:].strip()) if i >= 0 else None


def run_chrome(page):
    p = subprocess.Popen([CHROME, '--headless=new', '--user-data-dir=' + os.path.join(OUT, 'chrome_profile'),
                          '--enable-logging=stderr', '--v=0', '--window-size=1200,900', '--remote-debugging-port=0',
                          'file://' + page], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, errors='replace')
    t0 = time.time(); result = None
    for line in p.stderr:
        i = line.find('HARNESS_RESULT ')
        if i >= 0:
            s = line[i + 15:]; result = json.loads(s[:s.rfind('}') + 1]); break
        if time.time() - t0 > 400: break
    p.kill(); p.wait()
    return result


def main():
    a = argparse.ArgumentParser()
    a.add_argument('--main', default=P + 'markdownBrowser/main.js')
    a.add_argument('--lex-part', type=int, default=0)
    a.add_argument('--engine', default='both', choices=['webkit', 'chrome', 'both'])
    o = a.parse_args()
    os.makedirs(OUT, exist_ok=True)
    doc = os.path.join(OUT, 'large.md')
    if not os.path.exists(doc):
        subprocess.run(['dart', 'run', os.path.join(HERE, 'gen_large.dart'), doc], check=True, cwd=PROBE)
    page = os.path.join(OUT, 'harness.html')
    compose(os.path.abspath(o.main), page, o.lex_part, doc)
    for engine, run in (('webkit', run_webkit), ('chrome', run_chrome)):
        if o.engine not in (engine, 'both'):
            continue
        r = run(page)
        if not r:
            print(engine, 'no result'); continue
        print('%s: rendered %d ms (page %d ms), task work %d ms, %d slices, yield gaps %d ms' % (
            engine, r['renderedMs'], r['finishMs'], r['taskWorkMs'], r['slices'], r['gapTotalMs']))
        print('  by task:', {k: [v[0], round(v[1])] for k, v in r['byTask'].items()})
        print('  one lexer part:', r['exp'])


if __name__ == '__main__':
    main()
