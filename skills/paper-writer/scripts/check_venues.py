#!/usr/bin/env python3
"""Say which built-in venue profiles need re-reading against the venue's own pages.

    python3 check_venues.py                   # profiles whose rules were checked more than 60 days ago
    python3 check_venues.py --online          # also: has next year's call for papers been published?
    python3 check_venues.py --online --json   # the same as JSON (what the monthly workflow runs)

Each profile in references/venues/ starts with a dated header:

    > **Rules for:** NeurIPS 2026 · **Checked:** 2026-09-15 · **Source:** <https://neurips.cc/Conferences/2026/CallForPapers>

A profile is flagged when

  stale                  its Checked date is more than --max-age days ago (default 60)
  header                 the header is missing a field or the date is unreadable, so its age can't be known
  next_cycle_published   (--online) the Source URL with the year raised by one answers HTTP 200 and the page
                         mentions that year: a new call exists and the profile still describes the old one
  source_gone            (--online) the Source URL itself answers 404 or 410

A network error or any other status is reported under "notes" and flags nothing: a venue's site being down is
not a reason to re-read its rules. The script never edits a profile; re-reading the call is a person's (or
Claude's) job, and only that changes the Checked date.

Exit code 0, whatever it finds, unless --strict (then 1 when any profile is flagged).
--json prints
    {"today", "max_age_days", "online", "flagged": <number of flagged profiles>,
     "profiles": [{"file", "rules_for", "cycle_year", "checked", "age_days", "source",
                   "flags": [{"kind", "message"}], "notes": [str],
                   "source_status", "next_url", "next_status"}]}          # the last three are null offline
Standard library only, Python 3.9.
"""
import argparse
import datetime
import json
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_paper import parse_venue_header  # noqa: E402

VENUES = Path(__file__).resolve().parents[1] / "references" / "venues"
MAX_AGE_DAYS = 60
TIMEOUT_SECONDS = 15
USER_AGENT = "venue-check"
MAX_BYTES = 2000000


def fetch_url(url):
    """(HTTP status or None, page text or the error). Never raises for a network problem."""
    if not re.match(r"https?://", url):
        return None, "not an http(s) URL"
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(request, timeout=TIMEOUT_SECONDS) as response:
            return response.getcode(), response.read(MAX_BYTES).decode("utf-8", "replace")
    except urllib.error.HTTPError as error:
        return error.code, ""
    except Exception as error:  # DNS failure, timeout, TLS, a reset connection: all "couldn't tell"
        return None, "%s: %s" % (type(error).__name__, error)


def next_cycle_url(source, cycle_year):
    """The source URL for the following year, or None when the URL doesn't carry the year."""
    if not source or not cycle_year or str(cycle_year) not in source:
        return None
    return re.sub(r"(?<!\d)%d(?!\d)" % cycle_year, str(cycle_year + 1), source)


def check_profile(path, today, max_age_days=MAX_AGE_DAYS, fetch=None):
    """One profile's entry of the report. `fetch` is None offline, else a function like fetch_url."""
    header = parse_venue_header(path.read_text(encoding="utf-8"))
    checked = header["checked"]
    entry = {"file": path.name, "rules_for": header["rules_for"], "cycle_year": header["cycle_year"],
             "checked": checked.isoformat() if checked else None,
             "age_days": (today - checked).days if checked else None, "source": header["source"],
             "flags": [], "notes": [], "source_status": None, "next_url": None, "next_status": None}

    def flag(kind, message):
        entry["flags"].append({"kind": kind, "message": message})

    missing = [label for label, key in (("Rules for", "rules_for"), ("Checked", "checked"), ("Source", "source"))
               if not header[key]]
    if missing:
        flag("header", "the header has no readable %s (expected '> **Rules for:** <venue> <year> · **Checked:** "
                       "YYYY-MM-DD · **Source:** <official URL>')" % " / ".join(missing))
    if checked and entry["age_days"] > max_age_days:
        flag("stale", "rules for %s were last checked on %s, %d days ago (more than %d)"
             % (header["rules_for"] or path.stem, entry["checked"], entry["age_days"], max_age_days))
    if fetch is None or not header["source"]:
        return entry

    status, text = fetch(header["source"])
    entry["source_status"] = status
    if status in (404, 410):
        flag("source_gone", "the source page %s answers HTTP %d" % (header["source"], status))
    elif status != 200:
        entry["notes"].append("could not read %s (%s)" % (header["source"], "HTTP %d" % status if status else text))

    following = next_cycle_url(header["source"], header["cycle_year"])
    if following is None:
        entry["notes"].append("the source URL doesn't contain the cycle year, so next year's page can't be guessed")
        return entry
    entry["next_url"] = following
    status, text = fetch(following)
    entry["next_status"] = status
    year = str(header["cycle_year"] + 1)
    if status == 200 and year in text:
        flag("next_cycle_published", "the %s page is up: %s (the profile still has the %d rules)"
             % (year, following, header["cycle_year"]))
    elif status == 200:
        entry["notes"].append("%s answers 200 but never mentions %s (a placeholder or a redirect)" % (following, year))
    elif status not in (404, 410):
        entry["notes"].append("could not read %s (%s)" % (following, "HTTP %d" % status if status else text))
    return entry


def check_all(folder=VENUES, today=None, max_age_days=MAX_AGE_DAYS, online=False, fetch=fetch_url):
    today = today or datetime.date.today()
    profiles = [check_profile(path, today, max_age_days, fetch if online else None)
                for path in sorted(Path(folder).glob("*.md"))]
    return {"today": today.isoformat(), "max_age_days": max_age_days, "online": bool(online),
            "flagged": sum(1 for profile in profiles if profile["flags"]), "profiles": profiles}


def readable(report, markdown=False):
    """The report as text; with markdown=True, as the body of the GitHub issue the workflow opens."""
    lines = []
    if markdown:
        lines += ["`check_venues.py%s` on %s flagged %d of %d venue profile(s) in "
                  "`skills/paper-writer/references/venues/`. For each one: re-read the official call, update the "
                  "rules that changed, and set the header's **Checked** date (and **Rules for** / **Source** when "
                  "the cycle changed)." % (" --online" if report["online"] else "", report["today"], report["flagged"],
                                           len(report["profiles"])), ""]
    for profile in report["profiles"]:
        name = profile["rules_for"] or profile["file"]
        if markdown:
            if profile["flags"]:
                lines.append("- **%s** (`%s`)" % (name, profile["file"]))
                lines += ["  - %s" % item["message"] for item in profile["flags"]]
            continue
        age = "checked %s, %d days ago" % (profile["checked"], profile["age_days"]) if profile["checked"] else "no checked date"
        lines.append("%-5s %s (%s): %s" % ("FLAG" if profile["flags"] else "ok", name, profile["file"], age))
        lines += ["      %s: %s" % (item["kind"], item["message"]) for item in profile["flags"]]
        lines += ["      note: %s" % note for note in profile["notes"]]
    if not markdown:
        lines.append("%d of %d profile(s) need a re-read" % (report["flagged"], len(report["profiles"])))
    return "\n".join(lines) + "\n"


def parse_date(text):
    try:
        return datetime.datetime.strptime(text, "%Y-%m-%d").date()
    except ValueError:
        raise argparse.ArgumentTypeError("dates are YYYY-MM-DD, got %r" % text)


def main(argv=None, fetch=fetch_url):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--venues", type=Path, default=VENUES, help="the folder of profiles (default: the built-in ones)")
    parser.add_argument("--max-age", type=int, default=MAX_AGE_DAYS, metavar="DAYS",
                        help="flag a profile checked more than this many days ago (default %d)" % MAX_AGE_DAYS)
    parser.add_argument("--online", action="store_true", help="fetch each Source URL and next year's version of it")
    parser.add_argument("--json", action="store_true", help="print the report as JSON")
    parser.add_argument("--report", type=Path, metavar="FILE.md",
                        help="also write the flagged profiles as Markdown (the body of the workflow's issue)")
    parser.add_argument("--strict", action="store_true", help="exit 1 when any profile is flagged")
    parser.add_argument("--today", type=parse_date, help="YYYY-MM-DD to measure ages from (default: today)")
    args = parser.parse_args(argv)
    if not args.venues.is_dir():
        sys.exit("check_venues: no such folder: %s" % args.venues)
    report = check_all(args.venues, args.today, args.max_age, args.online, fetch)
    if args.report:
        args.report.write_text(readable(report, markdown=True), encoding="utf-8")
    sys.stdout.write(json.dumps(report, ensure_ascii=False, indent=2) + "\n" if args.json else readable(report))
    sys.exit(1 if args.strict and report["flagged"] else 0)


if __name__ == "__main__":
    main()
