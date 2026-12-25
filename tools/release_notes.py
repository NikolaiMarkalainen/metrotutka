#!/usr/bin/env python3
"""Write the notes for an app release, in Finnish and English: what changed
since the previous app release, then how to install and update.

The changes come from RELEASE_NOTES.md (a "## Suomeksi" and a "## In English"
section of bullets), written for each release before it is shipped. If that
file has not changed since the previous `app-*` tag, it would describe an
older release, so the commit subjects since that tag are listed instead (in
English only).

Usage: tools/release_notes.py VERSION BUILD [COMMIT]   (prints the notes)
"""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NOTES = "RELEASE_NOTES.md"


def git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], check=True, capture_output=True, text=True).stdout


def previous_tag(commit):
    """The newest app release tag already in [commit]'s history."""
    # Skip a tag on [commit] itself (notes rebuilt for a release already out).
    start = f"{commit}^" if git("tag", "--points-at", commit, "--list", "app-*").strip() else commit
    try:
        return git("describe", "--tags", "--abbrev=0", "--match", "app-*", start).strip()
    except subprocess.CalledProcessError:
        return None


def written_notes(since, commit):
    """{'fi': [...], 'en': [...]} from RELEASE_NOTES.md, or None if it was not
    updated for this release."""
    if since and not git("diff", "--name-only", f"{since}..{commit}", "--", NOTES).strip():
        return None
    try:
        text = git("show", f"{commit}:{NOTES}")
    except subprocess.CalledProcessError:
        return None
    sections, current = {"fi": [], "en": []}, None
    for line in text.splitlines():
        head = line.strip().lower()
        if head.startswith("## "):
            current = "fi" if "suomeksi" in head else "en" if "english" in head else None
        elif current and line.strip():
            sections[current].append(line.rstrip())
    return sections if sections["fi"] and sections["en"] else None


def commit_subjects(since, commit):
    span = f"{since}..{commit}" if since else commit
    return [f"- {s}" for s in git("log", "--no-merges", "--format=%s", span).splitlines() if s.strip()]


def main():
    version, build = sys.argv[1], sys.argv[2]
    commit = sys.argv[3] if len(sys.argv) > 3 else "HEAD"
    short = git("rev-parse", "--short=7", commit).strip()
    since = previous_tag(commit)
    prev = since.removeprefix("app-") if since else None
    notes = written_notes(since, commit)
    fi_changes = notes["fi"] if notes else []
    en_changes = notes["en"] if notes else commit_subjects(since, commit)
    apk = f"metrotutka-{version}-{build}.apk"

    out = [f"Metrotutka {version} ({build})", "", "## Suomeksi", ""]
    if fi_changes:
        out += [f"**Muutokset edelliseen versioon ({prev})**" if prev else "**Muutokset**", *fi_changes, ""]
    out += [
        "**Asennus**",
        f"1. Lataa Android-puhelimella **{apk}** alta kohdasta *Assets*.",
        "2. Avaa ladattu tiedosto. Ensimmäisellä kerralla Android pyytää sallimaan sovellusten asennuksen "
        "tästä lähteestä (selain tai tiedostonhallinta): salli se, palaa takaisin ja napauta *Asenna*.",
        "3. Avaa Metrotutka. Jos haluat nähdä lähimmän asemasi seuraavat junat, napauta sijaintipainiketta "
        "ja salli sijainti. Sijaintisi pysyy puhelimessa.",
        "",
        "**Päivitys**: asenna uudempi versio samalla tavalla. Se korvaa vanhan ja säilyttää asetuksesi. "
        "Sovelluksessa Asetukset → Tarkista päivitykset avaa uusimman version.",
        "",
        "## In English",
        "",
    ]
    if en_changes:
        out += [f"**Changes since {prev}**" if prev else "**Changes**", *en_changes, ""]
    out += [
        "**Install**",
        f"1. On your Android phone, download **{apk}** from *Assets* below.",
        "2. Open the downloaded file. The first time, Android asks you to allow installing apps from this "
        "source (your browser or file manager): allow it, then go back and tap *Install*.",
        "3. Open Metrotutka. To see the next trains at your nearest station, tap the location button and "
        "allow location. Your location stays on your phone.",
        "",
        "**Update**: install a newer release the same way. It replaces the old version and keeps your "
        "settings. In the app, Asetukset → Tarkista päivitykset opens the newest release.",
        "",
        f"The app itself is in Finnish. Built from commit {short}.",
    ]
    print("\n".join(out))


main()
