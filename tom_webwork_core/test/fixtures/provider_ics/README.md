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

The suite stays green with this directory holding nothing but the two committed
fixtures: the remaining sources are gated on live accounts (see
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

Together they exercise every construct in the codec's decode path except the
Microsoft and Apple serializations.

## Still outstanding

| File | Source | Why it is not here |
| ---- | ------ | ------------------ |
| `google_recurring.ics` | Google Calendar | Google's **public** feeds are recurrence-expanded and all-day: measured, `basic.ics` and `full.ics` on two public calendars carry zero `RRULE` and zero timed `DTSTART`. The `RRULE`-bearing export is Settings → *Import & export* → *Export*, which needs a signed-in account. |
| `google_tasks.ics` | Google Tasks | No `.ics` export at all; needs the Tasks API `tasks.list` under OAuth, converted to VTODO. |
| `graph_events.ics` | Microsoft 365 / Outlook | Graph `GET /me/events/{id}/$value`, or Outlook web → event → *Save to calendar*. Needs a tenant account. |
| `graph_todo.ics` | Microsoft To Do | Graph `GET /me/todo/lists/{id}/tasks`, converted to VTODO. Needs a tenant account. |
| `icloud_timezoned.ics` | Apple iCloud Calendar | Calendar.app → *File → Export → Export…* on a calendar **not** in UTC. The local store (`~/Library/Calendars`) is TCC-protected and unreadable without a Full Disk Access grant, and a public *published* URL is per-user, so this needs an Apple account. |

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
