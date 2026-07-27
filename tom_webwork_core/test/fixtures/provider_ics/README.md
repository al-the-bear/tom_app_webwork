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

The suite is **green with this directory empty**: the fixture tests are simply
skipped. That is deliberate — the corpus is gated on live accounts (see
`_ai/quests/webwork/testaccounts.webwork.md`), and a test that cannot run
offline must not fail offline.

## Producing the fixtures

One file per source, named `<provider>_<what-it-covers>.ics`:

| File | Source | Export path |
| ---- | ------ | ----------- |
| `google_recurring.ics` | Google Calendar | Settings → *Import & export* → *Export*, from a calendar containing a weekly recurring event with at least one deleted occurrence (`EXDATE`) and one all-day event |
| `google_tasks.ics` | Google Tasks | via the Tasks API `tasks.list`, converted to VTODO — Tasks has no direct `.ics` export |
| `graph_events.ics` | Microsoft 365 / Outlook | Graph `GET /me/events/{id}/$value`, or Outlook web → event → *Save to calendar* |
| `graph_todo.ics` | Microsoft To Do | Graph `GET /me/todo/lists/{id}/tasks` converted to VTODO |
| `icloud_timezoned.ics` | Apple iCloud Calendar | Calendar.app → *File → Export → Export…* on a calendar whose events are **not** in UTC (this is the `TZID` case) |
| `caldav_radicale.ics` | Generic CalDAV | `GET` the collection from a self-hosted Radicale (see `testaccounts.webwork.md` — no third-party account needed) |

## Before committing a fixture

These are real calendar exports, so **scrub them**:

- replace `ATTENDEE` / `ORGANIZER` addresses with `example.com` ones,
- replace `SUMMARY` / `DESCRIPTION` / `LOCATION` text that names real people,
  customers or addresses,
- keep the **structure** untouched — parameters, folding, property order and
  `VTIMEZONE` blocks are the entire point of the fixture.

Leave `UID`s alone: preserving a foreign UID verbatim is one of the properties
under test.
