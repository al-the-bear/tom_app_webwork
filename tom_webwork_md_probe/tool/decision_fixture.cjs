#!/usr/bin/env node
/*
 * The extension's own answers to the text-changing decisions
 * (doc/md_browser_page_protocol.md § 6), written to
 * test/fixtures/decisions.json: test/decisions_test.dart requires the Dart
 * host (lib/src/decisions.dart, over tom_som_dart_runtime) to give the same
 * text for every case. Run `npm run compile` in the extension first.
 *
 *   node tool/decision_fixture.cjs [<extension folder>]
 */
'use strict';
const fs = require('fs');
const path = require('path');

const here = path.resolve(__dirname, '..');
const ext = path.resolve(process.argv[2] || path.join(here, '..', '..', 'tom_ai', 'vscode', 'tom_vscode_extension'));
const marks = require(path.join(ext, 'out', 'services', 'review-marks.js'));
const edits = require(path.join(ext, 'out', 'utils', 'markdownBrowserEdits.js'));

const review = [
  '# Review fixture',
  '',
  'Line one {++added++} here.',
  '',
  'Line two {--removed--} here.',
  '',
  'Line three {~~old~>new~~} here.',
  '',
  'A comment {>>a note<<} here.',
  '',
  'A highlight {==text==}{>>why<<} here.',
  '',
  "By Bob {++bob's text++}{@bob} and by Ann {++ann's text++}{@ann} here.",
  '',
].join('\n');
const line = (n) => review.split('\n')[n];

const cases = [];
function edit(name, file, args) {
  cases.push({ name, fn: 'applyMdLineEdit', file, args, result: edits.applyMdLineEdit(file, args) });
}
function mark(name, args) {
  cases.push({ name, fn: 'reviewMarkEdit', file: review, args, result: marks.reviewMarkEdit(review, args) });
}

edit('edit: an answer written', review, { startLine: 2, endLine: 3, expected: line(2), replacement: 'Line one, rewritten.' });
edit('edit: a block inserted', review, { startLine: 3, endLine: 3, expected: '', replacement: 'An inserted line.\n' });
edit('edit: refused, the text changed', review, { startLine: 2, endLine: 3, expected: 'Not what is there.', replacement: 'x' });
edit('edit: refused, out of range', review, { startLine: 90, endLine: 91, expected: '', replacement: 'x' });
edit('edit: a CRLF file keeps CRLF', review.replace(/\n/g, '\r\n'), { startLine: 4, endLine: 5, expected: line(4), replacement: 'Line two\nin two lines.' });

mark('mark: accept an insertion', { startLine: 2, endLine: 3, expected: line(2), markup: '{++added++}', occurrence: 0, decision: 'accept' });
mark('mark: reject an insertion', { startLine: 2, endLine: 3, expected: line(2), markup: '{++added++}', occurrence: 0, decision: 'reject' });
mark('mark: accept a deletion', { startLine: 4, endLine: 5, expected: line(4), markup: '{--removed--}', occurrence: 0, decision: 'accept' });
mark('mark: reject a deletion', { startLine: 4, endLine: 5, expected: line(4), markup: '{--removed--}', occurrence: 0, decision: 'reject' });
mark('mark: accept a substitution', { startLine: 6, endLine: 7, expected: line(6), markup: '{~~old~>new~~}', occurrence: 0, decision: 'accept' });
mark('mark: reject a substitution', { startLine: 6, endLine: 7, expected: line(6), markup: '{~~old~>new~~}', occurrence: 0, decision: 'reject' });
mark('mark: remove a comment', { startLine: 8, endLine: 9, expected: line(8), markup: '{>>a note<<}', occurrence: 0, decision: 'remove' });
mark('mark: remove a highlight', { startLine: 10, endLine: 11, expected: line(10), markup: '{==text==}{>>why<<}', occurrence: 0, decision: 'remove' });
mark('mark: comment on a change', { startLine: 6, endLine: 7, expected: line(6), markup: '{~~old~>new~~}', occurrence: 0, decision: 'comment', text: 'Why the new word?' });
mark('mark: edit a comment', { startLine: 8, endLine: 9, expected: line(8), markup: '{>>a note<<}', occurrence: 0, decision: 'edit', text: 'a better note' });
mark('mark: refused, an empty comment', { startLine: 6, endLine: 7, expected: line(6), markup: '{~~old~>new~~}', occurrence: 0, decision: 'comment', text: '   ' });
mark('mark: refused, a mark not there', { startLine: 2, endLine: 3, expected: line(2), markup: '{++gone++}', occurrence: 0, decision: 'accept' });
mark('mark: refused, the text changed', { startLine: 2, endLine: 3, expected: 'Not what is there.', markup: '{++added++}', occurrence: 0, decision: 'accept' });

for (const decision of ['accept', 'reject']) {
  cases.push({ name: `all changes: ${decision}`, fn: 'decideAllChanges', file: review, args: { decision }, result: marks.decideAllChanges(review, decision) });
  cases.push({ name: `bob's changes: ${decision}`, fn: 'decideAuthorChanges', file: review, args: { author: 'bob', decision }, result: marks.decideAuthorChanges(review, 'bob', decision) });
}
cases.push({ name: 'a member with no changes', fn: 'decideAuthorChanges', file: review, args: { author: 'carl', decision: 'accept' }, result: marks.decideAuthorChanges(review, 'carl', 'accept') });

const target = path.join(here, 'test', 'fixtures', 'decisions.json');
fs.mkdirSync(path.dirname(target), { recursive: true });
fs.writeFileSync(target, JSON.stringify({ source: 'tom_vscode extension out/ (review-marks.js, markdownBrowserEdits.js)', cases }, null, 2) + '\n');
console.log(`${cases.length} cases -> ${path.relative(here, target)}`);
