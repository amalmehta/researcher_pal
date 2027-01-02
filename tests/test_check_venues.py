"""Tests for paper-writer's check_venues.py. No network: every fetch is a function defined here."""
import datetime
import json
import re
from pathlib import Path

import pytest

import check_venues as cv

ROOT = Path(__file__).resolve().parents[1]
TODAY = "2027-01-01"
PROFILE = "# {name}\n\n> **Rules for:** {name} · **Checked:** {checked} · **Source:** <{source}>\n>\n> more\n\n## Rules\n"


@pytest.fixture
def venues(tmp_path):
    folder = tmp_path / "venues"
    folder.mkdir()
    for stem, name, checked in (("neurips", "NeurIPS 2026", "2026-09-15"), ("icml", "ICML 2027", "2026-12-31"),
                                ("iclr", "ICLR 2027", "2026-11-02")):
        year = name[-4:]
        (folder / (stem + ".md")).write_text(PROFILE.format(
            name=name, checked=checked, source="https://%s.cc/Conferences/%s/CallForPapers" % (stem, year)))
    return folder


def run(capsys, *argv, fetch=None):
    """(exit code, parsed JSON report)."""
    capsys.readouterr()
    with pytest.raises(SystemExit) as stop:
        cv.main(list(argv) + ["--json", "--today", TODAY], fetch=fetch or no_network)
    return stop.value.code, json.loads(capsys.readouterr().out)


def no_network(url):
    raise AssertionError("an offline run fetched %s" % url)


def site(pages):
    """A fetch function serving {url: (status, text)}; anything else is a 404. Records what was asked for."""
    asked = []

    def fetch(url):
        asked.append(url)
        return pages.get(url, (404, ""))
    fetch.asked = asked
    return fetch


def by_file(report):
    return {profile["file"]: profile for profile in report["profiles"]}


def kinds(profile):
    return [flag["kind"] for flag in profile["flags"]]


# ---------------------------------------------------------------- offline: age
def test_offline_flags_profiles_older_than_sixty_days(venues, capsys):
    code, report = run(capsys, "--venues", str(venues))
    assert code == 0, "flagging is not failing"
    assert (report["today"], report["max_age_days"], report["online"], report["flagged"]) == (TODAY, 60, False, 1)
    profiles = by_file(report)
    assert sorted(profiles) == ["iclr.md", "icml.md", "neurips.md"]
    assert profiles["neurips.md"]["age_days"] == 108 and kinds(profiles["neurips.md"]) == ["stale"]
    assert "108 days ago" in profiles["neurips.md"]["flags"][0]["message"]
    assert profiles["iclr.md"]["age_days"] == 60 and profiles["iclr.md"]["flags"] == []   # exactly 60 is not "more than"
    assert profiles["icml.md"] == {
        "file": "icml.md", "rules_for": "ICML 2027", "cycle_year": 2027, "checked": "2026-12-31", "age_days": 1,
        "source": "https://icml.cc/Conferences/2027/CallForPapers", "flags": [], "notes": [],
        "source_status": None, "next_url": None, "next_status": None}


def test_max_age_option(venues, capsys):
    assert run(capsys, "--venues", str(venues), "--max-age", "200")[1]["flagged"] == 0
    assert run(capsys, "--venues", str(venues), "--max-age", "0")[1]["flagged"] == 3


def test_strict_exits_one_only_when_something_is_flagged(venues, capsys):
    assert run(capsys, "--venues", str(venues), "--strict")[0] == 1
    assert run(capsys, "--venues", str(venues), "--strict", "--max-age", "200")[0] == 0


def test_an_unreadable_header_is_flagged_not_guessed(venues, capsys):
    (venues / "jmlr.md").write_text("# JMLR\n\n> **Rules for:** JMLR · **Checked:** last spring\n")
    profile = by_file(run(capsys, "--venues", str(venues))[1])["jmlr.md"]
    assert kinds(profile) == ["header"] and "Checked / Source" in profile["flags"][0]["message"]
    assert profile["checked"] is None and profile["age_days"] is None


def test_a_missing_folder_is_an_error(tmp_path):
    with pytest.raises(SystemExit) as stop:
        cv.main(["--venues", str(tmp_path / "nope")])
    assert "no such folder" in str(stop.value)


# ---------------------------------------------------------------- online: next year's page
def test_online_reports_a_published_next_cycle(venues, capsys):
    fetch = site({
        "https://neurips.cc/Conferences/2026/CallForPapers": (200, "NeurIPS 2026 call"),
        "https://neurips.cc/Conferences/2027/CallForPapers": (200, "<h1>NeurIPS 2027 Call for Papers</h1>"),
        "https://icml.cc/Conferences/2027/CallForPapers": (200, "ICML 2027"),
        "https://iclr.cc/Conferences/2027/CallForPapers": (200, "ICLR 2027"),
        "https://iclr.cc/Conferences/2028/CallForPapers": (200, "Page not found. Back to ICLR 2027."),  # soft 404
    })
    code, report = run(capsys, "--venues", str(venues), "--online", fetch=fetch)
    assert code == 0 and report["online"] is True and report["flagged"] == 1
    profiles = by_file(report)
    neurips = profiles["neurips.md"]
    assert kinds(neurips) == ["stale", "next_cycle_published"]
    assert (neurips["source_status"], neurips["next_url"], neurips["next_status"]) == (
        200, "https://neurips.cc/Conferences/2027/CallForPapers", 200)
    assert "https://neurips.cc/Conferences/2027/CallForPapers" in neurips["flags"][1]["message"]
    icml = profiles["icml.md"]
    assert icml["flags"] == [] and icml["notes"] == [] and icml["next_status"] == 404
    assert icml["next_url"] == "https://icml.cc/Conferences/2028/CallForPapers"
    iclr = profiles["iclr.md"]
    assert iclr["flags"] == [] and "never mentions 2028" in iclr["notes"][0]
    assert len(fetch.asked) == 6 and len(set(fetch.asked)) == 6


def test_network_trouble_is_a_note_never_a_flag(venues, capsys):
    def down(url):
        return (None, "URLError: timed out") if "icml" in url else (503, "")
    _, report = run(capsys, "--venues", str(venues), "--online", "--max-age", "200", fetch=down)
    assert report["flagged"] == 0
    profiles = by_file(report)
    assert len(profiles["icml.md"]["notes"]) == 2 and "timed out" in profiles["icml.md"]["notes"][0]
    assert "HTTP 503" in profiles["iclr.md"]["notes"][0]


def test_a_source_page_that_is_gone_is_flagged(venues, capsys):
    _, report = run(capsys, "--venues", str(venues), "--online", "--max-age", "200", fetch=site({}))
    assert report["flagged"] == 3
    assert all(kinds(profile) == ["source_gone"] for profile in report["profiles"])


def test_a_source_without_the_year_cannot_be_bumped(venues, capsys):
    (venues / "tmlr.md").write_text(PROFILE.format(name="TMLR 2026", checked="2026-12-30", source="https://jmlr.org/tmlr/"))
    fetch = site({"https://jmlr.org/tmlr/": (200, "TMLR")})
    profile = by_file(run(capsys, "--venues", str(venues), "--online", fetch=fetch)[1])["tmlr.md"]
    assert profile["flags"] == [] and profile["next_url"] is None and "can't be guessed" in profile["notes"][0]
    assert cv.next_cycle_url("https://x.org/2026/cfp-2026?id=120261", 2026) == "https://x.org/2027/cfp-2027?id=120261"


def test_fetch_url_refuses_anything_but_http():
    assert cv.fetch_url("file:///etc/passwd") == (None, "not an http(s) URL")


# ---------------------------------------------------------------- output
def test_readable_output_and_markdown_report(venues, tmp_path, capsys):
    report_file = tmp_path / "report.md"
    with pytest.raises(SystemExit) as stop:
        cv.main(["--venues", str(venues), "--today", TODAY, "--report", str(report_file)], fetch=no_network)
    out = capsys.readouterr().out
    assert stop.value.code == 0
    assert "FLAG  NeurIPS 2026 (neurips.md): checked 2026-09-15, 108 days ago" in out
    assert "ok    ICML 2027 (icml.md)" in out and out.rstrip().endswith("1 of 3 profile(s) need a re-read")
    body = report_file.read_text()
    assert "flagged 1 of 3" in body and "- **NeurIPS 2026** (`neurips.md`)" in body and "ICML" not in body


def test_the_built_in_profiles_have_readable_headers(capsys):
    capsys.readouterr()
    with pytest.raises(SystemExit):
        cv.main(["--json", "--today", "2026-12-31"], fetch=no_network)
    report = json.loads(capsys.readouterr().out)
    assert sorted(by_file(report)) == ["iclr.md", "icml.md", "neurips.md"]
    for profile in report["profiles"]:
        assert "header" not in kinds(profile), profile
        assert cv.next_cycle_url(profile["source"], profile["cycle_year"]), profile


# ---------------------------------------------------------------- the monthly workflow
def test_workflow_runs_the_script_monthly_and_can_open_an_issue():
    text = (ROOT / ".github/workflows/venues.yml").read_text()
    assert "\t" not in text
    assert re.search(r"cron:\s*[\"']0 \d+ 1 \* \*[\"']", text) and "workflow_dispatch:" in text
    assert "check_venues.py --online --json" in text
    assert re.search(r"permissions:\n\s+issues: write\n\s+contents: read", text)
    assert "GH_TOKEN: ${{ github.token }}" in text
    assert text.count("Venue profiles need a re-read") >= 1 and "gh issue create" in text and "gh issue comment" in text
