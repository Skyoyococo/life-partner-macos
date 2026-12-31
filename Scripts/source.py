#!/usr/bin/python3
"""Create an explicit, repeatable local review set without relying on git or home files."""
import argparse
import hashlib
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import stat
import sys
import tempfile
import unicodedata
from urllib.parse import unquote, urlsplit
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parent.parent
ROOT_FILES = (
    "AGENTS.md", "LICENSE", "README.md", "README.en.md", "PRIVACY.md", "PRIVACY.en.md",
    ".github/workflows/verify.yml", ".gitignore", ".swift-format", "Package.swift",
    "Resources/Info.plist", "Resources/Pets/制作要求.txt", "Widget/Info.plist",
    "Widget/TodayWidget.entitlements", "Widget/TodayWidget.swift", "Widget/ToolboxWidget.swift",
)
SCRIPTS = (
    "PartnerSignal.swift", "build.sh", "check-signal.sh", "check-tools.sh", "check-welcome.sh",
    "check-release.sh", "make-ember.swift", "make-little-qing.cjs", "measure.sh", "package.sh",
    "phone-cipher.sh", "preview.sh", "release.sh", "smoke.sh", "source.py", "update.command.in",
    "widget-check.sh",
)
NOTES = (
    "Start.md", "Codex.md", "Features.md", "Manual.md", "Release.md", "QA-4.0.md", "QA-5.0.md", "Tools-5.0.md", "LittleQing.html",
    *(kind + "-" + version + ".md" for kind in ("Tools", "QA") for version in ("2.0", "3.0", "3.1", "3.2")),
)
LINK = re.compile(r'(?:\]\(([^)]+)\)|(?:src|href)=["\x27]([^"\x27]+)["\x27])')
PRIVATE = re.compile(
    rb"/(?:Users/[^/\s]{1,100}|(?:private/)?var/folders/\w+)/"
    rb"|-----BEGIN (?:[A-Z ]+ )?PRIVATE KEY-----"
    rb"|(?:gh[pousr]_|github_pat_|sk-(?:proj-)?)[A-Za-z0-9_-]{25,}"
    rb"|(?:AKIA|ASIA)[A-Z0-9]{16}\b"
)


def fail(message):
    raise ValueError(message)


def clean(path):
    path = Path(os.path.normpath(str(path)))
    if path.is_absolute() or ".." in path.parts:
        fail(f"Path outside the project: {path}")
    current = ROOT
    for part in path.parts:
        current = current / part
        if current.is_symlink():
            fail(f"Link not allowed in sources: {path}")
    if not current.is_file():
        fail(f"Missing file: {path}")
    return path


def source_set():
    files = {clean(x) for x in ROOT_FILES}
    files.update(clean("Scripts/" + name) for name in SCRIPTS)
    files.update(clean("Docs/" + name) for name in NOTES)
    for pack in ("Ember", "LittleQing"):
        files.update(clean(f"Resources/Pets/{pack}/pet.{ext}") for ext in ("png", "json"))
    files.update(clean("Resources/Brand/" + name + ".png") for name in ("Qing", "QingIcon", "WelcomeQing"))
    files.update(clean("Resources/Phone/" + name) for name in ("index.html", "pad.css", "pad.js", "cipher.js", "LICENSE.txt"))
    for directory in ("Sources", "Tests"):
        for child in (ROOT / directory).rglob("*"):
            relative = child.relative_to(ROOT)
            if child.name == ".DS_Store":
                continue
            if child.is_symlink() or (not child.is_dir() and child.suffix != ".swift"):
                fail(f"Unexpected source entry: {relative}")
            if not child.is_dir():
                files.add(clean(relative))
    for doc in sorted(files):
        if doc.suffix != ".md":
            continue
        body = (ROOT / doc).read_text(encoding="utf-8")
        for md, html in LINK.findall(body):
            link = urlsplit(md or html)
            if link.scheme in ("https", "http"):
                continue
            if link.scheme or link.netloc:
                fail(f"Non-portable reference in {doc}")
            if not link.path:
                continue
            target = clean(doc.parent / unquote(link.path))
            if target.parts[0] == "Docs" and target.suffix in (".png", ".gif"):
                files.add(target)
            if target not in files:
                fail(f"Unexported reference in {doc}: {target}")
    for file in files:
        data = (ROOT / file).read_bytes()
        if PRIVATE.search(data):
            fail(f"Review local paths or credentials in {file}")
        if file.suffix == ".png" and data.startswith(b"\x89PNG\r\n\x1a\n"):
            continue
        if file.suffix == ".gif" and data.startswith((b"GIF87a", b"GIF89a")):
            continue
        if file.suffix in (".png", ".gif") or b"\x00" in data:
            fail(f"Review binary content in {file}")
        data.decode("utf-8")
        if file.suffix == ".sh" and not os.access(ROOT / file, os.X_OK):
            fail(f"Required script is not executable: {file}")
    return sorted(files)


def version():
    app, widget = (plistlib.loads((ROOT / path).read_bytes()) for path in ("Resources/Info.plist", "Widget/Info.plist"))
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        if app[key] != widget[key]:
            fail(f"Widget mismatch for {key}")
    number = app["CFBundleShortVersionString"]
    if not re.fullmatch(r"\d+\.\d+\.\d+", number) or not app["CFBundleVersion"].isdigit():
        fail("Invalid version")
    if app["CFBundleIdentifier"] != "local.wkbuddy.mac" or widget["CFBundleIdentifier"] != "local.wkbuddy.mac.TodayWidget":
        fail("Unexpected bundle identifiers")
    for doc in ("README.md", "README.en.md", "PRIVACY.md", "PRIVACY.en.md", "Sources/BuddyCore/CodexQuota.swift"):
        if number not in (ROOT / doc).read_text(encoding="utf-8"):
            fail(f"Stale version in {doc}")
    return number


def archive(files, path, prefix):
    if path.is_symlink() or path.suffix != ".zip":
        fail("Choose a regular ZIP file")
    path.parent.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
        zip_path = Path(tmp) / "archive.zip"
        with ZipFile(zip_path, "w") as z:
            for file in files:
                relative = unicodedata.normalize("NFC", file.as_posix())
                info = ZipInfo(str(PurePosixPath(prefix, relative)), (1980, 1, 1, 0, 0, 0))
                info.create_system = 3
                mode = 0o755 if file.suffix in (".sh", ".py") else 0o644
                info.external_attr = (stat.S_IFREG | mode) << 16
                z.writestr(info, (ROOT / file).read_bytes(), compress_type=ZIP_DEFLATED)
        with ZipFile(zip_path) as z:
            if z.testzip() or len(set(z.namelist())) != len(files):
                fail("Archive integrity failure")
        os.replace(zip_path, path)
    print(hashlib.sha256(path.read_bytes()).hexdigest(), path.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zip", type=Path, help="write the validated source set to this local ZIP")
    args = parser.parse_args()
    try:
        paths = source_set()
        release = version()
        if args.zip:
            archive(paths, args.zip, "Life Partner " + release + " Source")
        print(f"PASS source {release}, {len(paths)} files, version and local links")
    except (ValueError, OSError, KeyError) as error:
        sys.exit(str(error))
