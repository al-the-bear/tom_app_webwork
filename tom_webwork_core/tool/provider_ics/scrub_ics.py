#!/usr/bin/env python3
"""Trim and scrub a real calendar export into a provider fixture.

    scrub_ics.py --fold 73 --keep 34,35,36 EXPORT.ics OUT.ics
    scrub_ics.py --survey EXPORT.ics

A provider fixture is evidence of how a provider writes iCalendar, so the
bytes it keeps must be the provider's. This tool therefore only **drops** and
**replaces**; it never re-serializes a line it keeps:

* `--keep` names top-level components by their index in the export (the
  numbers `--survey` prints). The calendar header, the kept components and
  every `VTIMEZONE` a kept component references are written, in the export's
  order, with the export's line ending; everything else is dropped.
* A property that carries what a person wrote or who they are is replaced:
  SUMMARY, DESCRIPTION, LOCATION and COMMENT get neutral text (keeping one
  `\\,` and one `\\n` escape, which are constructs under test); ATTENDEE and
  ORGANIZER get `example.com` addresses and neutral names, consistently per
  original address; URL-valued properties get an `example.com` URL;
  X-WR-CALNAME and X-WR-CALDESC are always replaced. A replaced property is re-folded at `--fold` octets, which is
  the only line whose folding changes. UIDs are never touched.

`--survey` prints one line per VEVENT — index, line count, UID prefix, start
kind and the properties that matter for choosing — and never a value, so
choosing what to keep reads no one's calendar.

The tool refuses to write a fixture that still holds an `@` outside a UID or
an `example.com` address, or any word given to `--forbid` (the account
owner's names, say), so an unscrubbed property cannot slip through.
"""

import argparse
import re
import sys
from collections import Counter

SCRUB_TEXT = {
    "SUMMARY": "Scrubbed event {n}",
    "DESCRIPTION": "Scrubbed description\\, line one.\\nLine two.",
    "LOCATION": "Example room\\, 1 Example Street",
    "COMMENT": "Scrubbed comment.",
    "X-WR-CALDESC": "Scrubbed calendar description",
}
URL_PROPS = {"URL", "ATTACH", "CONFERENCE", "X-GOOGLE-CONFERENCE", "IMAGE"}
PERSON_PROPS = {"ATTENDEE", "ORGANIZER"}


def read(path):
    data = open(path, "rb").read().decode("utf-8")
    newline = "\r\n" if "\r\n" in data else "\n"
    physical = data.split(newline)
    if physical and physical[-1] == "":
        physical.pop()
    logical = []  # (unfolded text, [physical lines])
    for line in physical:
        if line.startswith((" ", "\t")) and logical:
            text, lines = logical[-1]
            logical[-1] = (text + line[1:], lines + [line])
        else:
            logical.append((line, [line]))
    return newline, logical


def split_components(logical):
    header, comps, footer = [], [], []
    current, depth, seen = None, 0, False
    for item in logical:
        text = item[0]
        if text == "END:VCALENDAR":
            footer.append(item)
            continue
        if text.startswith("BEGIN:") and text != "BEGIN:VCALENDAR":
            depth += 1
            if depth == 1:
                current, seen = [], True
        if current is not None:
            current.append(item)
        elif not seen:
            header.append(item)
        if text.startswith("END:") and text != "END:VCALENDAR":
            depth -= 1
            if depth == 0:
                comps.append(current)
                current = None
    return header, comps, footer


def name_of(text):
    return re.split("[;:]", text, maxsplit=1)[0]


def value_of(text):
    # The value starts at the first ':' outside a quoted parameter value.
    quoted = False
    for i, ch in enumerate(text):
        if ch == '"':
            quoted = not quoted
        elif ch == ":" and not quoted:
            return text[:i], text[i + 1:]
    return text, ""


def fold(text, width):
    out, raw = [], text.encode("utf-8")
    first = True
    while raw:
        limit = width if first else width - 1
        cut = min(limit, len(raw))
        while cut < len(raw) and (raw[cut] & 0xC0) == 0x80:
            cut -= 1  # never split a UTF-8 sequence
        piece = raw[:cut].decode("utf-8")
        out.append(piece if first else " " + piece)
        raw, first = raw[cut:], False
    return out


class Scrubber:
    def __init__(self, width):
        self.width = width
        self.people = {}
        self.event = 0

    def person(self, address):
        key = address.lower()
        if key not in self.people:
            self.people[key] = len(self.people) + 1
        return self.people[key]

    def line(self, item, in_alarm):
        text, lines = item
        name = name_of(text)
        params, value = value_of(text)
        new = None
        if name == "SUMMARY" and not in_alarm:
            self.event += 1
            new = params + ":" + SCRUB_TEXT[name].format(n=self.event)
        elif name in SCRUB_TEXT and name != "SUMMARY":
            new = params + ":" + SCRUB_TEXT[name]
        elif name == "SUMMARY":
            new = params + ":Reminder"
        elif name == "X-WR-CALNAME":
            new = params + ":Scrubbed calendar"
        elif name in PERSON_PROPS:
            address = re.sub("(?i)^mailto:", "", value)
            k = self.person(address)
            params = re.sub(r'CN="[^"]*"|CN=[^;:]*', f"CN=Person {k}", params)
            params = re.sub(r'EMAIL="[^"]*"|EMAIL=[^;:]*',
                            f"EMAIL=person{k}@example.com", params)
            params = re.sub(r'SENT-BY="[^"]*"|SENT-BY=[^;:]*',
                            'SENT-BY="mailto:assistant@example.com"', params)
            scheme = "mailto:" if value.lower().startswith("mailto:") else ""
            new = f"{params}:{scheme}person{k}@example.com"
        elif name in URL_PROPS:
            params = re.sub(r'(FILENAME|LABEL|X-[A-Z-]*NAME)="[^"]*"',
                            r'\1="scrubbed"', params)
            new = params + ":https://example.com/scrubbed"
        if new is None:
            return lines
        return fold(new, self.width)


def survey(path):
    _, logical = read(path)
    _, comps, _ = split_components(logical)
    for i, comp in enumerate(comps):
        texts = [t for t, _ in comp]
        if texts[0] != "BEGIN:VEVENT":
            continue
        names = Counter(name_of(t) for t in texts)
        start = next(t for t in texts if t.startswith("DTSTART"))
        if "VALUE=DATE" in start:
            kind = "allday"
        elif "TZID=" in start:
            kind = "tz=" + re.search("TZID=([^:;]*)", start).group(1)
        else:
            kind = "utc" if start.endswith("Z") else "float"
        feats = [kind]
        for key in ["RRULE", "RDATE", "EXDATE", "RECURRENCE-ID", "ATTENDEE",
                    "ORGANIZER", "DESCRIPTION", "LOCATION", "ATTACH",
                    "CONFERENCE", "URL", "X-GOOGLE-CONFERENCE",
                    "X-APPLE-STRUCTURED-LOCATION"]:
            if names[key]:
                feats.append(f"{key}:{names[key]}")
        alarms = texts.count("BEGIN:VALARM")
        if alarms:
            feats.append(f"VALARM:{alarms}")
        uid = next(t for t in texts if t.startswith("UID"))[4:]
        print(i, len(texts), uid[:12], " ".join(feats))


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("export")
    parser.add_argument("out", nargs="?")
    parser.add_argument("--survey", action="store_true")
    parser.add_argument("--keep", default="")
    parser.add_argument("--fold", type=int, default=75)
    parser.add_argument("--forbid", default="",
                        help="comma-separated words the output must not contain")
    args = parser.parse_args()
    if args.survey:
        survey(args.export)
        return 0
    if not args.out or not args.keep:
        parser.error("give OUT and --keep, or --survey")
    keep = {int(i) for i in args.keep.split(",")}
    newline, logical = read(args.export)
    header, comps, footer = split_components(logical)
    kept = [c for i, c in enumerate(comps) if i in keep]
    tzids = set()
    for comp in kept:
        for text, _ in comp:
            tzids.update(re.findall(r"TZID=([^:;]*)", text))
    scrubber = Scrubber(args.fold)
    out = []
    for item in header:
        out += scrubber.line(item, False)
    for i, comp in enumerate(comps):
        is_tz = comp[0][0] == "BEGIN:VTIMEZONE"
        if is_tz:
            tzid = next(t for t, _ in comp if t.startswith("TZID:"))[5:]
            if tzid not in tzids:
                continue
        elif i not in keep:
            continue
        in_alarm = False
        for item in comp:
            if item[0] == "BEGIN:VALARM":
                in_alarm = True
            out += scrubber.line(item, in_alarm)
            if item[0] == "END:VALARM":
                in_alarm = False
    for item in footer:
        out += item[1]
    text = newline.join(out) + newline
    leaks = [t for t in text.replace(newline + " ", "").split(newline)
             if "@" in t and not t.startswith("UID:")
             and not re.fullmatch(r"[^@]*(@example\.com[^@]*)+", t)]
    forbidden = [w for w in args.forbid.split(",")
                 if w and w.lower() in text.lower()]
    if forbidden:
        print(f"refusing: {len(forbidden)} forbidden word(s) still present",
              file=sys.stderr)
        return 1
    if leaks:
        print(f"refusing: {len(leaks)} line(s) still carry an address, "
              f"first property: {name_of(leaks[0])}", file=sys.stderr)
        return 1
    open(args.out, "wb").write(text.encode("utf-8"))
    print(f"{len(kept)} component(s), {len(tzids)} TZID(s) -> {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
