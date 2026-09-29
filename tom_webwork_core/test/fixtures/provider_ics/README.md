# Real-provider `.ics` corpus

The synthetic corpus in `test/woneprp1_icalendar_conformance_test.dart` pins
the six constructs swg4 measured. This directory holds the other half: **real
exports from real calendar services**, because the constructs a provider
actually emits are not the ones a spec reading predicts (Google folds
differently from Graph; iCloud ships `VTIMEZONE` blocks nobody asked for;
CalDAV servers pass through whatever the client wrote).

Any `*.ics` file dropped here is picked up automatically by the
`real-provider .ics corpus` group, which asserts, per file:

- the document yields at least one VEVENT or VTODO,
- every decoded event has a non-empty id and title and does not end before it
  starts,
- **encoding what was decoded is a fixed point** — a second pass may not
  drift, whatever the provider sent.

That group is deliberately generic, which also makes it shallow: it would stay
green against a fixture someone had quietly re-serialized into tidy,
spec-shaped bytes — the very thing the corpus exists to catch. So each landed
fixture *additionally* gets named assertions in the `landed fixtures` group,
about the construct it was collected for. Add a file here, add its assertions
there.

The suite stays green with this directory holding nothing but the three
committed fixtures: the remaining sources are gated on live accounts (see
`_ai/quests/webwork/testaccounts.webwork.md`), and the auto-discovery means an
absent fixture costs nothing rather than failing offline.

**Never hand-write a file here.** A fabricated export named after a provider
delivers the artifact and destroys the property — it would prove only that the
codec agrees with the same spec reading that produced the synthetic corpus.
Anything not obtainable stays absent and tracked.

## What is committed

| File | Source | How it was produced | What it proves |
| ---- | ------ | ------------------- | -------------- |
| `caldav_radicale.ics` | Generic CalDAV | A self-hosted Radicale 3.7.7, written through the `caldav` Python client with bodies serialized by `icalendar`, then read back with a collection `GET`. No third-party account. | Bare-**LF** line endings (a real server violating RFC 5545 §3.1); the two `VTIMEZONE` blocks the server hoisted above the events, one per distinct `TZID`; `TZID=` timed events; a floating (no-`Z`, no-`TZID`) event; `RRULE` + `EXDATE`; `VALARM`; an all-day span; a `VTODO` |
| `google_holidays_public.ics` | Google Calendar | The public *Holidays in United States* feed (`.../public/basic.ics`), trimmed to 10 whole `VEVENT` blocks. The trim only drops components; it never re-serializes a line it keeps. | Google's own CRLF serialization: mid-word folding at octet 75, `\,` and `\n` escaping, `@google.com` UIDs, `X-WR-*`, `VALUE=DATE` all-day events, and the `CLASS`/`CREATED`/`LAST-MODIFIED`/`SEQUENCE` metadata Webwork drops |

| `caldav_nextcloud_tasks.ics` | Generic CalDAV, a second server | A self-hosted Nextcloud 35.0.1 (`nextcloud:apache`, SQLite) in a container. Seven `VTODO`s written through the `caldav` Python client with bodies serialized by `icalendar`, then read back as one collection export (`GET …/calendars/<user>/<calendar>?export`). No third-party account. Committed byte-for-byte; the content is synthetic, so nothing was scrubbed. | **A server that re-serializes.** The stored objects were LF, folded at a word boundary and carried the writer's `PRODID`; the export is CRLF, folded mid-word at octet 75, under sabre/dav's own `PRODID`. `TZID=` on `DUE` with **no `VTIMEZONE`** to define it. All four `VTODO` statuses; `PRIORITY` 0, 1, 3, 5, 7 and 9; `DUE` as a date, as a UTC instant, with a `TZID`, and absent; `PERCENT-COMPLETE`; `COMPLETED`; `CATEGORIES`; a recurring task (`RRULE` + `DTSTART`) with a `VALARM` |

Together they exercise every construct in the codec's decode path except the
Microsoft and Apple serializations.

## Still outstanding

| File | Source | Why it is not here |
| ---- | ------ | ------------------ |
| `google_recurring.ics` | Google Calendar | Google's **public** feeds are recurrence-expanded and all-day — re-measured 2026-09-18 and the result is not marginal: **five** public calendars (US, UK and German holidays, Week Numbers, and a general public calendar) × **both** `basic.ics` and `full.ics` = 1,427 `VEVENT`s carrying **zero** `RRULE` and **zero** timed `DTSTART`. Neither `?singleevents=false`, `?singleEvents=false`, `?expand=false`, `?futureevents=true` nor the legacy `www.google.com` host changes it. The `RRULE`-bearing export is Settings → *Import & export* → *Export*, which needs a signed-in account (`woneprpc1`). |
| `graph_events.ics` | Microsoft 365 / Outlook | Graph `GET /me/events/{id}/$value`, or Outlook web → event → *Save to calendar*. `$value` returns Outlook's own MIME/iCalendar, so this one is a genuine provider serialization. Needs a tenant account (`woneprpc3`); none on this machine — no `az`, no `~/.azure`, nothing in the environment. |
| `apple_calendar_timezoned.ics` | Apple Calendar.app | Calendar.app → *File → Export → Export…* on a calendar **not** in UTC. Blocked on a **TCC grant, not an account** — re-checked 2026-09-18: `~/Library/Calendars` still answers `Operation not permitted`, as does `~/Library/Group Containers/group.com.apple.calendar`, and automating the app would raise a consent dialog. What *is* already in place is everything else: Calendar.app is configured, carries a **`Local`** (“On My Mac”) account, and runs in `Europe/Madrid` — so a purely local calendar produces the TZID events this fixture is for, and **no Apple ID is needed**. Renamed from `icloud_timezoned.ics` accordingly: the exporter is Calendar.app either way, and naming a local export after iCloud would misstate the one thing this directory is for. |

### The two task fixtures are not outstanding — they are not obtainable

`graph_todo.ics` and `google_tasks.ics` were listed above as waiting on an
account. They are not waiting on anything, and removing them from that table is
the honest correction: **neither service has an `.ics` representation of a
task.** Graph's `todoTask` and Google's `tasks.list` both answer JSON, which is
why both rows said "converted to VTODO" — and the converter would be *ours*.

A file this directory holds is evidence about how a **provider** writes
iCalendar. A file we generate from JSON is evidence about how *we* write it,
wearing a provider's name.

For `graph_todo.ics` that is the end of it, and the reason is its own: it was
wanted (`woneprpc3`) to test the VTODO ↔ D8 mapping "against something other
than our own client", which conversion defeats exactly.

`google_tasks.ics` deserves the longer answer, because its own todo
(`woneprpc4`) *conceded* the serialization point up front and claimed a
different value: Google's **field values and vocabulary** — due-date semantics,
the two-value status enum, notes, parent/child hierarchy — with the assertions
deliberately scoped away from folding and property order. That value is real.
It is still the wrong file, for three reasons that survive the concession:

1. The generic group above asserts that **encoding what was decoded is a fixed
   point**. Over bytes our own writer produced, that is very nearly a tautology
   — a green assertion that proves nothing, in the one directory built to stop
   exactly that.
2. A caveat in a row does not travel. Both task rows *already* said "converted
   to VTODO", and that wording sat here unread until `woneprpc3` traced it. A
   sixth file among five real exports reads as a sixth provider covered.
3. Google's field vocabulary is a **JSON** fact. A JSON capture answers it
   directly, and the assertions belong next to the mapping that consumes it —
   which, in wave 1, does not exist: the `google-tasks` connector is D16, wave 3.

So the values question is kept rather than discarded, in the form that can
actually answer it: `woneprpd2`.

**The route that does work needs no account at all.** `caldav_radicale.ics` came
from a self-hosted Radicale with no third party involved; a *second* self-hosted
CalDAV server — Baïkal, Nextcloud, SOGo, DAViCal — serves real `VTODO` written
by someone else's code, which is the property that was actually wanted. That
is `caldav_nextcloud_tasks.ics`, above.

### What the absence of `apple_calendar_timezoned.ics` actually costs

`caldav_radicale.ics` already carries `TZID=` timed events, so the codec's
TZID → `assumedUtc` path is exercised against a real server. What is missing is
**Apple's serialization** of the same thing, and the axes on which it is
expected to differ are specific rather than vague: Radicale/vobject reordered
properties alphabetically, emitted bare LF, and hoisted one `VTIMEZONE` per
`TZID` above the events. Apple is predicted to differ on all three — and the
quest overview's "iCloud ships `VTIMEZONE` blocks nobody asked for" is exactly
the kind of prediction this corpus exists to test rather than repeat.

A **local** Calendar.app export tests that serialization fully, because the
exporter is the same code whatever account the calendar belongs to. What it
would *not* carry is anything iCloud's server adds on top — foreign UID forms,
`X-APPLE-*` properties a synced calendar picks up. If an iCloud calendar is
available, prefer it and say so in the row; if not, the local export is worth
having and is honest about what it is.

### What the absence of `google_recurring.ics` actually costs

Worth stating precisely, because "we have no recurrence fixture" would be
wrong. `caldav_radicale.ics` carries a **VEVENT-level** `RRULE` and `EXDATE`
from a real server (checked: one of each in a `VCALENDAR/VEVENT`, alongside the
six `RRULE`s that belong to the two `VTIMEZONE` blocks' `STANDARD`/`DAYLIGHT`
rules). So the codec's recurrence decode path *is* exercised against a real
export.

What is missing is **Google's spelling** of it, and that is a narrower and more
specific question: does Google put a `TZID` parameter on `EXDATE`? Does it write
`VALUE=DATE-TIME`? One `EXDATE` line or several? Does a timed `DTSTART` come
back as `Z`, or as a `TZID` with a `VTIMEZONE` to match? Every one of those is a
thing a provider chooses, and none of them can be answered by a spec reading —
which is the entire reason this directory exists.

## Before committing a fixture

These are real calendar exports, so **scrub them**:

- replace `ATTENDEE` / `ORGANIZER` addresses with `example.com` ones,
- replace `SUMMARY` / `DESCRIPTION` / `LOCATION` text that names real people,
  customers or addresses,
- keep the **structure** untouched — parameters, folding, property order and
  `VTIMEZONE` blocks are the entire point of the fixture.

Leave `UID`s alone: preserving a foreign UID verbatim is one of the properties
under test.

`.gitattributes` marks `*.ics` as binary (`-text`) so no checkout or commit ever
rewrites the line endings. `caldav_radicale.ics` is LF and
`google_holidays_public.ics` is CRLF **on purpose**; normalising either would
delete the property it was collected for.
