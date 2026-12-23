#!/usr/bin/env python3
"""Weekly check for newer releases of the tools OpusTaxa pins.

Reads the version pins in Workflow/envs/*.yaml (conda and pip) and in
Workflow/containers/*.def, then for each tool:

  🟢 current   the pin is the newest release
  🟡 update    a newer release exists on Bioconda / conda-forge / PyPI
  🟠 mismatch  the conda env and the container pin different versions
  ⚪ unknown   the package index could not be reached

It writes a table to the run's summary page and to versions.json, and keeps
one GitHub issue per available update (label "tool-update"). An issue is
closed automatically once the pin is bumped. If you close an update issue
yourself, that version is not raised again; a later release opens a new one.

Usage:
  python .github/scripts/check_versions.py [--dry-run] [--no-issues] [--out versions.json]
"""

import argparse
import datetime as dt
import json
import os
import re
import subprocess
import sys
import urllib.request
from pathlib import Path

import yaml

try:
    from packaging.version import InvalidVersion, Version
except ImportError:  # the workflow installs packaging; this is a fallback
    Version, InvalidVersion = None, Exception

REPO = Path(__file__).resolve().parents[2]
USER_AGENT = "opustaxa-version-check/1.0 (+https://github.com/yenkaiC/OpusTaxa)"
LABEL = "tool-update"
MISMATCH_TITLE = "🟠 Conda envs and containers pin different versions"
EMOJI = {"current": "🟢", "update": "🟡", "mismatch": "🟠", "unknown": "⚪"}
UNPINNED = "unpinned"
PIN_RE = re.compile(r"^([A-Za-z0-9_.\-]+)\s*(==|=)\s*([A-Za-z0-9_.+\-]+)$")


# --------------------------------------------------------------------------
# Reading pins
# --------------------------------------------------------------------------

def read_envs(env_dir):
    """{name: {"pin", "source", "channels", "files"}} from conda env files."""
    tools = {}
    for path in sorted(env_dir.glob("*.yaml")):
        env = yaml.safe_load(path.read_text()) or {}
        channels = [c for c in env.get("channels", []) if c != "defaults"]
        for dep in env.get("dependencies", []):
            if isinstance(dep, dict) and "pip" in dep:
                for pip_dep in dep["pip"]:
                    add_pin(tools, pip_dep, "pypi", [], path)
            elif isinstance(dep, str):
                add_pin(tools, dep, "conda", channels, path)
    return tools


def add_pin(tools, spec, source, channels, path):
    m = PIN_RE.match(spec.strip())
    if not m:
        return  # unpinned or a range: nothing to compare
    name, _, version = m.groups()
    entry = tools.setdefault(name, {"pin": version, "source": source,
                                    "channels": channels, "files": [], "container_pins": {}})
    entry["files"].append(rel(path))
    if entry["pin"] != version:
        entry.setdefault("env_conflicts", {})[rel(path)] = version


def read_containers(def_dir):
    """{name: {def_file: version}} from mamba/conda/pip install lines."""
    pins = {}
    for path in sorted(def_dir.glob("*.def")):
        text = path.read_text().replace("\\\n", " ")
        for line in text.splitlines():
            line = line.strip()
            if not re.match(r"^(mamba|conda|micromamba|pip|pip3)\s+install\b", line):
                continue
            tokens = line.split()[2:]
            skip_next = False
            for token in tokens:
                if skip_next:
                    skip_next = False
                    continue
                if token in ("-c", "--channel", "-n", "--name", "-p", "--prefix"):
                    skip_next = True
                    continue
                if token.startswith("-") or token in ("&&", ";"):
                    continue
                m = PIN_RE.match(token)
                if m:
                    pins.setdefault(m.group(1), {})[rel(path)] = m.group(3)
                elif re.match(r"^[A-Za-z0-9_.\-]+$", token):
                    pins.setdefault(token, {})[rel(path)] = UNPINNED
    return pins


def rel(path):
    return str(Path(path).resolve().relative_to(REPO))


# --------------------------------------------------------------------------
# Latest versions
# --------------------------------------------------------------------------

def get_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read())


def latest_version(name, source, channels):
    """(version, where) or (None, error)."""
    if source == "pypi":
        try:
            return get_json(f"https://pypi.org/pypi/{name}/json")["info"]["version"], "PyPI"
        except Exception as e:
            return None, f"PyPI: {e}"
    errors = []
    for channel in channels or ["bioconda", "conda-forge"]:
        try:
            data = get_json(f"https://api.anaconda.org/package/{channel}/{name}")
            if data.get("latest_version"):
                return data["latest_version"], channel
        except Exception as e:
            errors.append(f"{channel}: {e}")
    return None, "; ".join(errors) or "not found"


def is_newer(latest, pin):
    if latest == pin or latest.startswith(pin + "."):  # conda "=2.2" accepts 2.2.x
        return False
    if Version:
        try:
            return Version(latest) > Version(pin)
        except InvalidVersion:
            pass
    def parts(v):
        return [int(p) if p.isdigit() else p for p in re.split(r"[.\-+_]", v)]
    try:
        return parts(latest) > parts(pin)
    except TypeError:
        return latest != pin


# --------------------------------------------------------------------------
# Issues
# --------------------------------------------------------------------------

def gh(*args, dry_run=False):
    if dry_run:
        print("[dry-run] gh", " ".join(a if len(a) < 80 else a[:77] + "..." for a in args))
        return "[]" if args[:2] == ("issue", "list") else ""
    out = subprocess.run(["gh", *args], capture_output=True, text=True)
    if out.returncode != 0:
        print(f"warning: gh {' '.join(args[:2])} failed: {out.stderr.strip()}", file=sys.stderr)
    return out.stdout


def title_for(t):
    return f"⬆️ {t['name']} {t['pin']} → {t['latest']}"


def update_body(t):
    files = "\n".join(f"- `{f}`" for f in t["files"] + list(t["container_pins"]))
    return (f"**{t['name']}** {t['latest']} is available on {t['where']}. "
            f"OpusTaxa pins **{t['pin']}** in:\n\n{files}\n\n"
            "Before bumping: check the release notes for changed outputs or a new "
            "database format, update the pin in both the conda env and the container, "
            "rebuild the container, and note the change in CHANGELOG.md.\n\n"
            "This issue closes itself once the pin is updated. If you decide not to "
            "upgrade, close it: this version will not be raised again.")


def sync_issues(tools, mismatches, dry_run):
    gh("label", "create", LABEL, "--color", "fbca04", "--force",
       "--description", "A newer release of a pinned tool is available", dry_run=dry_run)
    issues = json.loads(gh("issue", "list", "--label", LABEL, "--state", "all",
                           "--json", "number,title,state", "--limit", "500",
                           dry_run=dry_run) or "[]")
    open_by_tool, closed_titles = {}, set()
    for issue in issues:
        m = re.match(r"^⬆️ (\S+) ", issue["title"])
        if issue["state"] == "OPEN" and m:
            open_by_tool[m.group(1)] = issue
        elif issue["state"] != "OPEN":
            closed_titles.add(issue["title"])

    for t in tools:
        existing = open_by_tool.get(t["name"])
        if t["state"] == "update" or (t["state"] == "mismatch" and t.get("latest_newer")):
            title = title_for(t)
            if existing and existing["title"] == title:
                continue
            if existing:
                gh("issue", "edit", str(existing["number"]), "--title", title,
                   "--body", update_body(t), dry_run=dry_run)
                gh("issue", "comment", str(existing["number"]), "--body",
                   f"{t['name']} {t['latest']} has since been released.", dry_run=dry_run)
            elif title not in closed_titles:
                gh("issue", "create", "--title", title, "--label", LABEL,
                   "--body", update_body(t), dry_run=dry_run)
        elif t["state"] == "current" and existing:
            gh("issue", "close", str(existing["number"]), "--comment",
               f"🟢 OpusTaxa now pins {t['name']} {t['pin']}, the latest release.", dry_run=dry_run)

    # One issue lists every env/container disagreement
    open_mismatch = next((i for i in issues if i["title"] == MISMATCH_TITLE and i["state"] == "OPEN"), None)
    if mismatches:
        body = ("The conda env and the container should pin the same version, otherwise "
                "results depend on whether OpusTaxa runs with conda or containers.\n\n"
                "| Tool | Pins |\n|---|---|\n"
                + "\n".join(f"| {m['name']} | {m['detail']} |" for m in mismatches))
        if open_mismatch:
            gh("issue", "edit", str(open_mismatch["number"]), "--body", body, dry_run=dry_run)
        else:
            gh("issue", "create", "--title", MISMATCH_TITLE, "--label", LABEL,
               "--body", body, dry_run=dry_run)
    elif open_mismatch:
        gh("issue", "close", str(open_mismatch["number"]), "--comment",
           "🟢 Envs and containers now agree.", dry_run=dry_run)


# --------------------------------------------------------------------------

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--dry-run", action="store_true", help="print issue actions, do not run them")
    ap.add_argument("--no-issues", action="store_true")
    ap.add_argument("--out", type=Path, default=Path("versions.json"))
    args = ap.parse_args()

    settings = yaml.safe_load((REPO / ".github" / "version-check.yaml").read_text()) or {}
    ignore = set(settings.get("ignore", []))

    tools = read_envs(REPO / "Workflow" / "envs")
    containers = read_containers(REPO / "Workflow" / "containers")
    for name, pins in containers.items():
        if name in tools:
            tools[name]["container_pins"] = pins
        elif all(v == UNPINNED for v in pins.values()):
            continue  # unpinned everywhere: nothing to compare
        else:  # pinned only in a container
            tools[name] = {"pin": next(v for v in pins.values() if v != UNPINNED), "source": "conda",
                           "channels": ["conda-forge", "bioconda"], "files": [],
                           "container_pins": pins}

    results, mismatches = [], []
    for name in sorted(tools):
        if name in ignore:
            continue
        t = tools[name]
        latest, where = latest_version(name, t["source"], t["channels"])
        files = t["files"] + list(t["container_pins"])
        row = {"name": name, "pin": t["pin"], "latest": latest, "where": where,
               "files": t["files"], "container_pins": t["container_pins"]}

        disagree = {f: v for f, v in t["container_pins"].items() if v != t["pin"]}
        disagree.update(t.get("env_conflicts", {}))
        if latest is None:
            row["state"] = "unknown"
        else:
            row["latest_newer"] = is_newer(latest, t["pin"])
            row["state"] = "update" if row["latest_newer"] else "current"
        if disagree:
            row["state"] = "mismatch"
            detail = ", ".join(f"`{f}` {v}" for f, v in
                               [(t["files"][0] if t["files"] else "env", t["pin"])] + list(disagree.items()))
            mismatches.append({"name": name, "detail": detail})
            row["detail"] = detail
        row["in"] = ", ".join(Path(f).name for f in files)
        results.append(row)
        print(f"{EMOJI[row['state']]} {name:<20} pinned {t['pin']:<10} latest {latest or '?'} ({where})")

    order = {"mismatch": 0, "update": 1, "unknown": 2, "current": 3}
    results.sort(key=lambda r: (order[r["state"]], r["name"]))

    # Summary page of the run
    lines = [f"**{sum(r['state'] == 'update' for r in results)} updates available** · "
             f"{sum(r['state'] == 'current' for r in results)} current · "
             f"{len(mismatches)} env/container mismatches", "",
             "| | Tool | Pinned | Latest | Where | Pinned in |", "|---|---|---|---|---|---|"]
    for r in results:
        extra = f"<br>🟠 {r['detail']}" if r.get("detail") else ""
        where = r["where"] if r["latest"] else "unreachable"
        lines.append(f"| {EMOJI[r['state']]} | {r['name']} | {r['pin']} | {r['latest'] or '—'} "
                     f"| {where} | {r['in']}{extra} |")
    summary = "\n".join(lines) + "\n"
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as fh:
            fh.write(summary)

    # For the status page in the status repo
    now = dt.datetime.now(dt.timezone.utc)
    args.out.write_text(json.dumps({
        "checked": f"{now:%Y-%m-%d}",
        "tools": [{"name": r["name"], "pinned": r["pin"], "latest": r["latest"],
                   "state": r["state"], "where": r["in"]} for r in results],
    }, indent=2) + "\n")
    updates = sum(r["state"] == "update" for r in results)
    badge = {"schemaVersion": 1, "label": "tool versions",
             "message": f"{updates} update{'s' if updates != 1 else ''}" if updates else "up to date",
             "color": "yellow" if updates else "brightgreen"}
    args.out.with_name("badge.json").write_text(json.dumps(badge, indent=2) + "\n")

    if not args.no_issues:
        sync_issues(results, mismatches, args.dry_run)


if __name__ == "__main__":
    sys.exit(main())
