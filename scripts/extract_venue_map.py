#!/usr/bin/env python3
"""Extract course → venues map from room allotment PDF. Prints JSON to stdout."""

import argparse
import json
import os
import re
import ssl
import sys
import urllib.request
from collections import defaultdict
from datetime import datetime, timezone

try:
    from pypdf import PdfReader
except ImportError:
    try:
        from PyPDF2 import PdfReader
    except ImportError:
        print("Error: install pypdf or PyPDF2 (e.g. pacman -S python-pypdf).", file=sys.stderr)
        sys.exit(1)

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PDF_URL = os.environ.get(
    'ROOM_ALLOTMENT_PDF_URL',
    'https://roombooking.iitd.ac.in/allot/files/Room_Allotment_Chart.pdf',
)
LOCAL_PDF_PATH = os.path.join(SCRIPT_DIR, '../data/Room_Allotment_Chart.pdf')
SOURCE_PDF_NAME = os.path.basename(PDF_URL)
SOURCE_SEMESTER = os.environ.get('ROOM_ALLOTMENT_SOURCE_SEMESTER', '2601')

# Lecture/section codes. Tutorial markers like HUL231(T4) / MTL1001(T) are stripped
# before matching (including slash-groups: MTL106/MTL2006A(T4)).
COURSE_REGEX = re.compile(r"\b([A-Z]{3}\d{3,4}[A-Z]?)\b")
# Slash-linked group ending in (T…) — e.g. MTL106/MTL2006A(T4), CLL261(T1).
TUTORIAL_GROUP_RE = re.compile(
    r"\b(?:[A-Z]{3}\d{3,4}[A-Z]?/)*[A-Z]{3}\d{3,4}[A-Z]?\(T\d*\)",
    re.I,
)
# Capacity often prefixes Thursday: "(162) THU …"
DAY_START_RE = re.compile(r"^(?:\(\d+\)\s*)?(MON|TUE|WED|THU|FRI)\b", re.I)
# Non-capturing groups only — callers wrap these in one outer capture.
VENUE_PATTERNS = [
    r"LH\s?\d{3}(?:\.\d+)?",
    r"[IV]{1,3}\s?LT\s?\d",
    r"[IV]{1,3}\s?\d{3}",
    r"IIA\s?\d{3}",
    # Department / workshop rooms (Textile TX, Workshop WS, …)
    r"TX\s?\d{3}",
    r"WS\s?\d{3}",
    r"\bDH\b",
]
VENUE_REGEX = re.compile(r"(" + "|".join(VENUE_PATTERNS) + r")", re.I)
# Prefixes normalized as "XX NNN" (space after letters).
VENUE_SPACE_PREFIXES = ("LH", "TX", "WS", "IIA")


def normalize_venue(v):
    if not v:
        return None
    s = " ".join(v.split())
    for prefix in VENUE_SPACE_PREFIXES:
        m = re.match(rf"^({prefix})\s*(.+)$", s, re.I)
        if m:
            return f"{m.group(1).upper()} {m.group(2).strip()}"
    # Roman-numeral block rooms: "II336" → "II 336", "III LT1" → "III LT 1"
    m = re.match(r"^([IV]{1,3})\s*(LT\s*)?(\d+)$", s, re.I)
    if m:
        block = m.group(1).upper()
        if m.group(2):
            return f"{block} LT {m.group(3)}"
        return f"{block} {m.group(3)}"
    return s


def normalize_cell(text):
    """
    Repair PDF extraction wraps before tutorial stripping.

    Examples:
      MTL106/MTL200 6A(T4)           → MTL106/MTL2006A(T4)
      MTL106/MTL200 MCL104/6A(T4)    → MTL106/MTL2006A(T4) MCL104/
      MTL106/MTL200ELL1205(T3) 6A(T4)→ MTL106/MTL2006A(T4) ELL1205(T3)
    """
    # Accidentally glued full courses: MTL200ELL1205 → MTL200 ELL1205
    text = re.sub(r"([A-Z]{3}\d{2,4})([A-Z]{3}\d{3,4})", r"\1 \2", text)
    # False join of a short section fragment onto the wrong code: MCL104/6A(T4)
    text = re.sub(
        r"([A-Z]{3}\d{3,4})/(\d{1,2}[A-Z]\(T\d*\))",
        r"\1/ \2",
        text,
    )
    # False join onto slash-alias: /MTL5056A(T1) → /MTL505 6A(T1)
    # (only when a CODE/BASE pair earlier still needs the fragment)
    text = re.sub(
        r"(?<![A-Z0-9])(/[A-Z]{3}\d{3})(\d[A-Z]\(T\d*\))",
        r"\1 \2",
        text,
    )

    orphan_re = re.compile(r"(?<![A-Z0-9])(\d{1,2}[A-Z]?)(\(T\d*\))")
    # Non-tutorial wrapped pair/section RHS:
    #   COL3680/COL76 ... 80/COL780, ELL365/ELL728 ... 3/ELL787,
    #   MTL1002/MTL10 ... 1(III)
    rhs_orphan_re = re.compile(
        r"(?<![A-Z0-9/])(\d{1,2}[A-Z]?)(/[A-Z]{3}\d{2,4}|\([IVX]+\))"
    )
    pair_incomplete_2_re = re.compile(
        r"[A-Z]{3}\d{3,4}[A-Z]?/([A-Z]{3}\d{2})(?![0-9A-Z])"
    )
    # Only attach a 1-digit orphan to a 3-digit RHS that ended at a line wrap
    # (so e.g. mid-line ELL8284/ELL884 is not corrupted into ELL8843).
    pair_incomplete_3_eol_re = re.compile(
        r"[A-Z]{3}\d{3,4}[A-Z]?/([A-Z]{3}\d{3})(?=[ \t]*\n)"
    )
    # Prefer RHS of CODE/BASE pairs (MTL106/MTL200) over bare /MTL505 aliases.
    pair_incomplete_re = re.compile(
        r"[A-Z]{3}\d{3,4}[A-Z]?/([A-Z]{3}\d{2,4})(?![0-9A-Z])"
    )
    bare_incomplete_re = re.compile(r"/([A-Z]{3}\d{2,4})(?![0-9A-Z])")

    for _ in range(12):
        m = orphan_re.search(text)
        if not m:
            break
        frag, tut = m.group(1), m.group(2)
        before, after = text[: m.start()], text[m.end() :]
        cands = (
            list(pair_incomplete_2_re.finditer(before))
            or list(pair_incomplete_re.finditer(before))
            or list(bare_incomplete_re.finditer(before))
        )
        if not cands:
            text = before + " " + after
            continue
        c = cands[-1]
        base = c.group(1)
        # pair_incomplete_re captures BASE only; bare captures after slash.
        base_start = c.start(1)
        mid = before[c.end(1) :]
        text = before[: base_start] + base + frag + tut + mid + after

    for _ in range(12):
        m = rhs_orphan_re.search(text)
        if not m:
            break
        frag, suffix = m.group(1), m.group(2)
        before, after = text[: m.start()], text[m.end() :]
        cands = list(pair_incomplete_2_re.finditer(before))
        if not cands and len(re.match(r"\d+", frag).group(0)) == 1:
            cands = list(pair_incomplete_3_eol_re.finditer(before))
        if not cands:
            break
        c = cands[-1]
        base = c.group(1)
        base_start = c.start(1)
        mid = before[c.end(1) :]
        text = before[: base_start] + base + frag + suffix + mid + after

    return text.replace("\n", " ")


def strip_tutorial_groups(text):
    """Remove tutorial codes and slash-groups that end in (T…)."""
    return TUTORIAL_GROUP_RE.sub(" ", normalize_cell(text))


def lecture_courses_on_line(line):
    """Course codes on a schedule cell, excluding tutorial markers / groups."""
    cleaned = strip_tutorial_groups(line)
    courses = []
    for m in COURSE_REGEX.finditer(cleaned):
        code = m.group(1)
        if VENUE_REGEX.fullmatch(code):
            continue
        courses.append(code)
    return courses


def _is_room_header_line(line):
    return line.startswith("Room") and ("8-9" in line or "Day" in line)


def _iter_room_day_cells(lines):
    """
    Yield (venue, day_cell_text) for each day row in the PDF.

    Rejoins wrapped fragments ('MTL106/MTL200' + '6A(T4)' → one cell).
    Room charts list MON/TUE before the venue (on WED); those rows are
    buffered until the venue label appears, then attributed to that room.
    """
    glued_re = re.compile(
        r"^(" + "|".join(VENUE_PATTERNS) + r")\s*(MON|TUE|WED|THU|FRI)\b(.*)$",
        re.I,
    )

    current_venue = None
    pending_cells = []  # day cells before venue is known in this room
    cell = None

    def flush_cell():
        nonlocal cell
        if cell is not None and cell.strip():
            pending_cells.append(cell)
        cell = None

    def emit_pending():
        nonlocal pending_cells
        if not current_venue:
            pending_cells = []
            return
        for text in pending_cells:
            yield current_venue, text
        pending_cells = []

    def reset_room():
        nonlocal current_venue, pending_cells, cell
        flush_cell()
        # Drop orphans if a room block ended without a venue label.
        pending_cells = []
        cell = None
        current_venue = None

    for raw in lines:
        line = raw.strip()
        if not line:
            if cell is not None:
                cell += " "
            continue

        if _is_room_header_line(line):
            flush_cell()
            yield from emit_pending()
            reset_room()
            continue

        glued = glued_re.match(line)
        if glued:
            flush_cell()
            current_venue = normalize_venue(glued.group(1))
            cell = f"{glued.group(2)} {glued.group(3).strip()}"
            flush_cell()
            yield from emit_pending()
            continue

        if DAY_START_RE.match(line):
            flush_cell()
            cell = line
            continue

        venue_match = VENUE_REGEX.search(line)
        if venue_match and not DAY_START_RE.match(line):
            rest = (line[: venue_match.start()] + " " + line[venue_match.end():]).strip()
            current_venue = normalize_venue(venue_match.group(0))
            if cell is not None and rest:
                cell += " " + rest
            elif cell is None and rest and DAY_START_RE.match(rest):
                cell = rest
            flush_cell()
            yield from emit_pending()
            continue

        # Wrapped continuation — preserve newline so normalize_cell() can
        # prefer line-end incomplete CODE/BASE pairs when reattaching orphans.
        if cell is not None:
            cell += "\n" + line
        else:
            cell = line

    flush_cell()
    yield from emit_pending()


def parse_pdf(pdf_path):
    """
    Map course → lecture venues.

    Day-row wraps are rejoined, then tutorial codes / slash-groups ending in
    (T…) are stripped so MTL106 is not attributed to MTL2006A(T4) rooms.
    Remaining codes on the cell are treated as lecture allotments.
    """
    pdf_courses = defaultdict(set)

    with open(pdf_path, "rb") as f:
        reader = PdfReader(f)
        for page in reader.pages:
            text = page.extract_text()
            if not text:
                continue
            for venue, cell in _iter_room_day_cells(text.split("\n")):
                for c in lecture_courses_on_line(cell):
                    pdf_courses[c].add(venue)

    return {k: sorted(v) for k, v in pdf_courses.items()}


def expand_section_venues(pdf_courses):
    """Fold section-letter codes into base (CVL100A/B → CVL100)."""
    out = defaultdict(set)
    section_re = re.compile(r"^([A-Z]+\d+)[A-Z]$")
    for code, venues in pdf_courses.items():
        out[code].update(venues)
        m = section_re.match(code)
        if m:
            out[m.group(1)].update(venues)
    return {k: sorted(v) for k, v in out.items()}


def unique_rooms(pdf_courses):
    rooms = set()
    for venues in pdf_courses.values():
        for v in venues:
            n = normalize_venue(v)
            if n:
                rooms.add(n)
    return sorted(rooms, key=_room_sort_key)


def _room_sort_key(name):
    prefix = re.match(r"^(\w+)", name)
    p = prefix.group(1) if prefix else "Other"
    nums = re.findall(r"[\d.]+", name)
    num = float(nums[0]) if nums else 0.0
    return (p, num, name)


def download_pdf(url, local_path):
    context = ssl._create_unverified_context()
    with urllib.request.urlopen(url, context=context) as response, open(local_path, 'wb') as out:
        out.write(response.read())


def ensure_pdf(pdf_path):
    if not os.path.exists(pdf_path):
        try:
            download_pdf(PDF_URL, pdf_path)
        except Exception as e:
            print(f"PDF download failed: {e}", file=sys.stderr)
            sys.exit(1)


def main():
    parser = argparse.ArgumentParser(description="Extract venues from room allotment PDF")
    parser.add_argument(
        '--rooms-list',
        action='store_true',
        help='Emit unique campus room names (for client fallback list)',
    )
    args = parser.parse_args()

    pdf_path = LOCAL_PDF_PATH
    ensure_pdf(pdf_path)
    data = parse_pdf(pdf_path)
    # Keep raw keys for rooms-list; fold A/B sections for course→venue map.
    course_map = expand_section_venues(data)

    if args.rooms_list:
        payload = {
            'sourcePdf': SOURCE_PDF_NAME,
            'sourceSemester': SOURCE_SEMESTER,
            'generatedAt': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
            'rooms': unique_rooms(data),
        }
        json.dump(payload, sys.stdout, indent=2)
        sys.stdout.write('\n')
    else:
        json.dump(course_map, sys.stdout)


if __name__ == '__main__':
    main()
