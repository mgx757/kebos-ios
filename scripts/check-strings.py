#!/usr/bin/env python3
"""Both languages hold the same keys, every key the screens use is there, and
every file is well formed. Run from the repository root."""
import re, sys, pathlib

root = pathlib.Path(__file__).resolve().parent.parent
line = re.compile(r'^"((?:[^"\\]|\\.)+)" = "((?:[^"\\]|\\.)*)";$')

def load(lang):
    keys = {}
    path = root / "IShell/Resources" / f"{lang}.lproj/Localizable.strings"
    for number, text in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not text.strip():
            continue
        match = line.match(text)
        if not match:
            sys.exit(f"{path}:{number}: not a valid line")
        if match.group(1) in keys:
            sys.exit(f"{path}:{number}: {match.group(1)} twice")
        keys[match.group(1)] = match.group(2)
    return keys

en, ar = load("en"), load("ar")
errors = []
for key in sorted(en.keys() ^ ar.keys()):
    errors.append(f"{key}: in only one language")
# Keys the Swift files use: Text("a.b"), Label("a.b", ...), Section("a.b"), "key" strings.
used = set()
for path in (root / "IShell").rglob("*.swift"):
    used |= set(re.findall(r'"((?:pair|dashboard|state|link|terminal|terminals|tab|kpi|settings|servers|monitor|control|quick|activity|applock|check|approval)(?:\.[A-Za-z]+)+)"', path.read_text(encoding="utf-8")))
for key in sorted(used - en.keys()):
    errors.append(f"{key}: used in the code, missing from the strings")
for key in sorted(en.keys() - used):
    errors.append(f"{key}: not used by any screen")
if errors:
    sys.exit("\n".join(errors))
print(f"{len(en)} strings, both languages complete")
