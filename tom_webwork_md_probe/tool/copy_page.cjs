#!/usr/bin/env node
/*
 * Copies the MD Browser page out of the Tom AI extension's checkout into this
 * probe's assets (assets/page/), until the page is published as a bundle
 * (vscode_extension 04c_woneb2).
 *
 * The page's own files are copied as they are. index.html is rendered once
 * with the extension's own composition (out/utils/mdBrowserPage.js and the
 * document picker of out/handlers/documentPicker.js, so run `npm run compile`
 * in the extension first), with `tomasset:<path>` for every file location and
 * a sentinel for the first-paint data. The Dart host (lib/src/page_assets.dart)
 * inlines the files and fills the first-paint data at run time.
 *
 *   node tool/copy_page.cjs [<extension folder>]
 */
'use strict';
const fs = require('fs');
const path = require('path');

const here = path.resolve(__dirname, '..');
const ext = path.resolve(process.argv[2] || path.join(here, '..', '..', 'tom_ai', 'vscode', 'tom_vscode_extension'));
const out = path.join(here, 'assets', 'page');

const { renderMdBrowserPage } = require(path.join(ext, 'out', 'utils', 'mdBrowserPage.js'));
const picker = require(path.join(ext, 'out', 'handlers', 'documentPicker.js'));
const { MD_BROWSER_PICKER_PREFIX } = require(path.join(ext, 'out', 'utils', 'mdBrowserProtocol.js'));

const files = {
  'markdownBrowser/style.css': 'media/markdownBrowser/style.css',
  'markdownBrowser/blocks.js': 'media/markdownBrowser/blocks.js',
  'markdownBrowser/teamReview.js': 'media/markdownBrowser/teamReview.js',
  'markdownBrowser/main.js': 'media/markdownBrowser/main.js',
  'markdownBrowser/askBar.js': 'media/markdownBrowser/askBar.js',
  'shared/mdOverlay.css': 'media/shared/mdOverlay.css',
  'shared/mdOverlay.js': 'media/shared/mdOverlay.js',
  'shared/mdQuestions.js': 'media/shared/mdQuestions.js',
  'shared/assistOverlay.css': 'media/shared/assistOverlay.css',
  'shared/assistOverlay.js': 'media/shared/assistOverlay.js',
  'vendor/marked.umd.js': 'node_modules/marked/lib/marked.umd.js',
  'vendor/mermaid.min.js': 'node_modules/mermaid/dist/mermaid.min.js',
  'vendor/codicon.css': 'node_modules/@vscode/codicons/dist/codicon.css',
  'vendor/codicon.ttf': 'node_modules/@vscode/codicons/dist/codicon.ttf',
};

fs.rmSync(out, { recursive: true, force: true });
for (const [to, from] of Object.entries(files)) {
  const target = path.join(out, to);
  fs.mkdirSync(path.dirname(target), { recursive: true });
  fs.copyFileSync(path.join(ext, from), target);
}

const options = { idPrefix: MD_BROWSER_PICKER_PREFIX, allowOtherFile: true, showGroupSelector: true };
const page = renderMdBrowserPage(fs.readFileSync(path.join(ext, 'media', 'markdownBrowser', 'index.html'), 'utf8'), {
  cspSource: "'self' data: blob:",
  nonce: 'tom-md-probe',
  baseUri: 'tomasset:markdownBrowser',
  sharedUri: 'tomasset:shared',
  markedUri: 'tomasset:vendor/marked.umd.js',
  mermaidUri: 'tomasset:vendor/mermaid.min.js',
  codiconsUri: 'tomasset:vendor/codicon.css',
  pickerHtml: picker.getDocumentPickerHtml({ ...options, groupLabel: 'Type:', fileLabel: 'File:' }),
  pickerCss: picker.getDocumentPickerCss(),
  pickerScript: picker.getDocumentPickerScript(options),
  init: { __tomProbeInit: true },
});
fs.writeFileSync(path.join(out, 'index.html'), page);

const { execSync } = require('child_process');
let commit = 'unknown';
try { commit = execSync('git rev-parse --short HEAD', { cwd: ext }).toString().trim(); } catch (_) { /* not a checkout */ }
fs.writeFileSync(path.join(out, 'SOURCE.txt'),
  `Copied by tool/copy_page.cjs from the Tom AI extension (tom_vscode ${commit}).\n` +
  'Do not edit: run the tool again after the page changes.\n');
console.log(`assets/page/ from ${ext} (tom_vscode ${commit})`);
