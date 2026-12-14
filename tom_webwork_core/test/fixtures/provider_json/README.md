# Real-provider JSON captures

The `.ics` corpus beside this directory (`../provider_ics/README.md`) holds how
providers write iCalendar. Some services have no iCalendar form for what
Webwork maps: Google Tasks answers `tasks.list` in JSON and nothing else. Their
**field vocabulary** — which keys exist, which values a field takes, how a date
is written — is a JSON fact, and this directory holds it as the provider sent
it.

The same rules hold as for the `.ics` corpus:

- **Never hand-write a file here.** A capture is a provider's answer, saved
  byte for byte; anything not obtainable stays absent and tracked.
- **Scrub, never re-serialize.** Replace values that name real people,
  customers or addresses; keep the structure, the key order, the ids and the
  whitespace exactly as sent.
- Each capture gets **named assertions** about what it was collected for, next
  to the mapping that consumes it.

## What is committed

| File | Source | How it was produced | What it proves |
| ---- | ------ | ------------------- | -------------- |
| `google_tasks.json` | Google Tasks API v1 | `GET …/tasks/v1/lists/{list}/tasks?showCompleted=true&showHidden=true` (the OAuth Playground, `wave1.user-acts.webwork.md` step 4) with a `tasks.readonly` token, on 2026-12-14, for a test list of seven tasks written in Google Tasks for this capture. Saved as sent; the content is synthetic, so nothing was scrubbed. | The vocabulary the D16 §4.2 `google-tasks` mapping consumes: the two-value `status` (`needsAction`, `completed`), no priority field, `due` as an RFC 3339 instant at UTC midnight, `completed` as an instant with `hidden: true` beside it, multi-line `notes` with `\n`, one level of `parent` with `position` ordering within each parent, and the `etag`, `selfLink`, `webViewLink` and `links` metadata. Asserted in `test/qim_live4_google_tasks_fixture_test.dart`. |
