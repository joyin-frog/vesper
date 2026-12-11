#!/usr/bin/env python3
"""Dependency-free checks shared by local development and CI."""
import json
import re
import sys
from pathlib import Path
from urllib.parse import unquote, urlsplit

root = Path(__file__).resolve().parent.parent
errors = []
for path in [*root.glob("*.md"), *root.joinpath("docs").rglob("*.md")]:
    for number, line in enumerate(path.read_text().splitlines(), 1):
        if "chatgpt-conversation://" in line:
            errors.append(f"{path.relative_to(root)}:{number}: private conversation link")
        for target in re.findall(r"\]\(([^)]+)\)", line):
            target = target.strip("<>")
            if urlsplit(target).scheme or target.startswith("#"):
                continue
            local = unquote(target.split("#")[0])
            if local and not (path.parent / local).exists():
                errors.append(f"{path.relative_to(root)}:{number}: missing link {target}")

config = root.joinpath("Config/Version.xcconfig").read_text()
for key, pattern in [("MARKETING_VERSION", r"\d+\.\d+\.\d+"), ("CURRENT_PROJECT_VERSION", r"[1-9]\d*")]:
    if not re.search(rf"^{key}\s*=\s*{pattern}\s*$", config, re.MULTILINE):
        errors.append(f"Config/Version.xcconfig: invalid {key}")
project = root.joinpath("PrivateCinema.xcodeproj/project.pbxproj").read_text()
if re.search(r"\b(?:MARKETING_VERSION|CURRENT_PROJECT_VERSION)\s*=", project):
    errors.append("project.pbxproj: version overrides must live in Config/Version.xcconfig")
if len(re.findall(r"baseConfigurationReference = .*?/\* Version.xcconfig \*/;", project)) != 2:
    errors.append("project.pbxproj: both app configurations must use Version.xcconfig")

lock = json.loads(root.joinpath("PrivateCinema.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved").read_text())
pins = lock["pins"]
if len(pins) != 1 or pins[0]["identity"] != "mpvkit":
    errors.append("Package.resolved: review dependency checks when adding packages")
else:
    state = pins[0]["state"]
    if not re.fullmatch(r"[0-9a-f]{40}", state["revision"]):
        errors.append("Package.resolved: dependency revision must be pinned")
    if not re.search(r"kind = exactVersion;\s*version = " + re.escape(state["version"]) + r";", project):
        errors.append("project.pbxproj and Package.resolved: exact versions disagree")

for path in sorted(root.joinpath("PrivateCinema/Features").rglob("*.swift")):
    rel = path.relative_to(root)
    lines = path.read_text().splitlines()
    for i, line in enumerate(lines):
        if re.search(r"\b(?:Color|NSColor)\s*\(\s*red:", line):
            errors.append(f"{rel}:{i + 1}: hardcoded RGB color; use Cinema.* token from VesperDesign.swift")
        if ".buttonStyle(.plain)" in line:
            window = "\n".join(lines[max(0, i - 2):min(len(lines), i + 7)])
            if ".focusEffectDisabled()" not in window:
                errors.append(f"{rel}:{i + 1}: .buttonStyle(.plain) must include .focusEffectDisabled()")
        if "ScrollView(.horizontal" in line:
            indent = len(line) - len(line.lstrip())
            end = i + 1
            while end < len(lines):
                stripped = lines[end].lstrip()
                cur_indent = len(lines[end]) - len(stripped)
                if stripped.startswith("}") and cur_indent <= indent:
                    break
                end += 1
            block = "\n".join(lines[i:min(len(lines), end + 8)])
            if ".hideHorizontalScrollBar" not in block:
                errors.append(f"{rel}:{i + 1}: horizontal ScrollView must include .hideHorizontalScrollBar")
            if ".fixedSize(horizontal: false, vertical: true)" not in block:
                errors.append(f"{rel}:{i + 1}: horizontal ScrollView must include .fixedSize(horizontal: false, vertical: true)")

for source_root in ["PrivateCinema", "PrivateCinemaTests"]:
    for path in root.joinpath(source_root).rglob("*.swift"):
        count = len(path.read_text().splitlines())
        if count > 800:
            errors.append(f"{path.relative_to(root)}: {count} lines; split Swift sources at 800 lines")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("Repository checks passed: local documentation links, version source, dependency lock, Swift file size and UI guardrails.")
