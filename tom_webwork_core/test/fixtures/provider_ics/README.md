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
| `apple_calendar_timezoned.ics` | Apple Calendar.app (macOS 15.7.7) | *File → Export → Export…* of one calendar of the user's Calendar.app, on 2026-10-11, trimmed and scrubbed with `tool/provider_ics/scrub_ics.py --fold 73`: 11 whole `VEVENT`s and the three `VTIMEZONE` blocks they reference, dropped and kept as Apple wrote them. Every `SUMMARY`/`DESCRIPTION`/`LOCATION` and `X-WR-CALNAME` is replaced, every `ATTENDEE`/`ORGANIZER` is an `example.com` person; those replaced lines are the only ones re-folded (the folded lines in the file are therefore ours, not Apple's). | **Apple's serialization**: CRLF; the `VCALENDAR` header and every component's properties in **alphabetical order** (as Radicale did); `VTIMEZONE` blocks before the events; `TZID=` times in three zones; a monthly (`BYDAY=1WE`) and two weekly series with `EXDATE`s; six `RECURRENCE-ID` overrides of three series; Apple's yearly rule `FREQ=YEARLY;UNTIL=<date>;BYMONTH=…;BYMONTHDAY=…`, which is outside the §4.1 subset; Apple's placeholder alarm (`ACTION:NONE`, `TRIGGER;VALUE=DATE-TIME:19760401…`); `X-WR-ALARMUID` and `ACKNOWLEDGED` inside `VALARM` |
| `google_recurring.ics` | Google Calendar | Settings → *Import & export* → *Export* of a signed-in account, on 2026-10-11: the export's one-event calendar, whole, scrubbed with `scrub_ics.py`. | The `RRULE` the public feeds never carry: a yearly all-day series, `@google.com` UID, `CLASS:PRIVATE`, a `VALARM` with a relative `TRIGGER` |
| `google_calendar_export.ics` | Google Calendar | The same export's main calendar (730 `VEVENT`s), trimmed to 4 whole ones and scrubbed with `scrub_ics.py`. | A timed event as a UTC `Z` value (no `TZID`, so nothing is reinterpreted); all-day events; a non-Google UID kept from an event imported into Google; `ORGANIZER`/`ATTENDEE` with Google's `X-NUM-GUESTS` parameter; `X-GOOGLE-CONFERENCE`; a `VALARM` |

Together they exercise every construct in the codec's decode path except the
Microsoft serialization.

## Still outstanding

| File | Source | Why it is not here |
| ---- | ------ | ------------------ |
| `graph_events.ics` | Microsoft 365 / Outlook | Graph `GET /me/events/{id}/$value`, or Outlook web → event → *Save to calendar*. `$value` returns Outlook's own MIME/iCalendar, so this one is a genuine provider serialization. The user could not export the Outlook calendar (2026-10-13), so it is set aside for now (`woneprpc3`). |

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
actually answer it: a real `tasks.list` answer, committed as
`../provider_json/google_tasks.json` with the D16 §4.2 mapping asserted
against it (`test/qim_live4_google_tasks_fixture_test.dart`).

**The route that does work needs no account at all.** `caldav_radicale.ics` came
from a self-hosted Radicale with no third party involved; a *second* self-hosted
CalDAV server — Baïkal, Nextcloud, SOGo, DAViCal — serves real `VTODO` written
by someone else's code, which is the property that was actually wanted. That
is `caldav_nextcloud_tasks.ics`, above.

### What Google's signed-in export still does not answer

The account's export had one recurring event, yearly and all-day, and no
weekly series, no `EXDATE` and no `RECURRENCE-ID` among its 730 events. So
Google's spelling of an exception — a `TZID` on `EXDATE`, `VALUE=DATE-TIME`,
one line or several — is still unmeasured; `caldav_radicale.ics` and
`apple_calendar_timezoned.ics` carry the construct from other writers. A
fixture is never edited to add it: an export of a calendar that has one is.

## Before committing a fixture

These are real calendar exports, so **scrub them**:

- replace `ATTENDEE` / `ORGANIZER` addresses with `example.com` ones,
- replace `SUMMARY` / `DESCRIPTION` / `LOCATION` text that names real people,
  customers or addresses,
- keep the **structure** untouched — parameters, folding, property order and
  `VTIMEZONE` blocks are the entire point of the fixture.

`tool/provider_ics/scrub_ics.py` does both for a real export: `--survey` lists
the export's events by structure only (never a value), and `--keep` writes the
chosen components, the `VTIMEZONE` blocks they use and the calendar header
with every personal value replaced and nothing else re-serialized. It refuses
to write a file that still holds an address outside a `UID` or `example.com`,
or any word given to `--forbid`. Read the result before committing it.

Leave `UID`s alone: preserving a foreign UID verbatim is one of the properties
under test.

`.gitattributes` marks `*.ics` as binary (`-text`) so no checkout or commit ever
rewrites the line endings. `caldav_radicale.ics` is LF and
`google_holidays_public.ics` is CRLF **on purpose**; normalising either would
delete the property it was collected for.
