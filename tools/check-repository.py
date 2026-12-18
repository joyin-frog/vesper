#!/usr/bin/env python3
"""Dependency-free high-signal guardrails shared by local development and CI."""
import json
import re
import sys
from pathlib import Path
from urllib.parse import unquote, urlsplit

root = Path(__file__).resolve().parent.parent
errors = []

# 1. Documentation link & privacy checks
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

# 2. Version single source of truth & dependency lock integrity
config = root.joinpath("Config/Version.xcconfig").read_text()
for key, pattern in [("MARKETING_VERSION", r"\d+\.\d+\.\d+"), ("CURRENT_PROJECT_VERSION", r"[1-9]\d*")]:
    if not re.search(rf"^{key}\s*=\s*{pattern}\s*$", config, re.MULTILINE):
        errors.append(f"Config/Version.xcconfig: invalid {key}")
project = root.joinpath("PrivateCinema.xcodeproj/project.pbxproj").read_text()
if re.search(r"\b(?:MARKETING_VERSION|CURRENT_PROJECT_VERSION)\s*=", project):
    errors.append("project.pbxproj: version overrides must live in Config/Version.xcconfig")
if len(re.findall(r"baseConfigurationReference = .*?/\* (?:Config/)?Version\.xcconfig \*/;", project)) != 4:
    errors.append("project.pbxproj: all four app configurations (macOS + iOS) must use Version.xcconfig")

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

# 3. High-signal UI guardrails (semantic tokens & focus ring hygiene)
for path in sorted(root.joinpath("PrivateCinema/Features").rglob("*.swift")):
    rel = str(path.relative_to(root))
    lines = path.read_text().splitlines()
    for i, line in enumerate(lines):
        if re.search(r"\b(?:Color|NSColor|UIColor)\s*\(\s*red:", line):
            errors.append(f"{rel}:{i + 1}: hardcoded RGB color; use Cinema.* token from VesperDesign.swift")
        if ".preferredColorScheme(.dark)" in line:
            errors.append(f"{rel}:{i + 1}: .preferredColorScheme(.dark) leaks dark popover in Light Mode; use adaptive Cinema tokens")
        if ".buttonStyle(.plain)" in line:
            window = "\n".join(lines[max(0, i - 2):min(len(lines), i + 7)])
            if ".focusEffectDisabled()" not in window:
                errors.append(f"{rel}:{i + 1}: .buttonStyle(.plain) must include .focusEffectDisabled()")

# 4. Cross-platform purity for Domain/ and Providers/
for pure_dir in ["PrivateCinema/Domain", "PrivateCinema/Providers"]:
    pure_root = root.joinpath(pure_dir)
    if not pure_root.exists():
        continue
    for path in sorted(pure_root.rglob("*.swift")):
        rel = str(path.relative_to(root))
        for i, line in enumerate(path.read_text().splitlines()):
            if re.match(r"^\s*import\s+(?:AppKit|UIKit)\b", line):
                errors.append(f"{rel}:{i + 1}: {pure_dir} must stay platform-agnostic (no AppKit/UIKit import)")
            if re.match(r"^\s*#(?:if|elseif)\b.*\bos\s*\(", line):
                errors.append(f"{rel}:{i + 1}: {pure_dir} must avoid #if os(...); inject PlatformCapabilities instead")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("Repository checks passed: links, version source, dependency lock, domain purity, and high-signal UI guardrails.")
