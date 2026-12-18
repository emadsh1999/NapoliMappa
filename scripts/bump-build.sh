#!/usr/bin/env bash
# Raise only the build number (CURRENT_PROJECT_VERSION) for every target.
# Usage: scripts/bump-build.sh [--dry-run] [--no-generate]
set -euo pipefail
cd "$(dirname "$0")/.."

python3 - "$@" <<'PY'
import re, sys
from pathlib import Path

args = sys.argv[1:]
dry_run = "--dry-run" in args
generate = "--no-generate" not in args and not dry_run
path = Path("project.yml")
text = path.read_text()
matches = list(re.finditer(r'(CURRENT_PROJECT_VERSION:\s*")(\d+)(")', text))
if not matches:
    sys.exit("CURRENT_PROJECT_VERSION not found in project.yml")
values = {m.group(2) for m in matches}
if len(values) != 1:
    sys.exit(f"CURRENT_PROJECT_VERSION must match across targets, found: {sorted(values)}")
next_value = str(int(values.pop()) + 1)
updated = re.sub(
    r'(CURRENT_PROJECT_VERSION:\s*")(\d+)(")',
    lambda m: f"{m.group(1)}{next_value}{m.group(3)}",
    text,
)
# Guard: only the build number may change.
if updated.replace(f'CURRENT_PROJECT_VERSION: "{next_value}"', 'CURRENT_PROJECT_VERSION: "X"') != text.replace(
    re.search(r'CURRENT_PROJECT_VERSION:\s*"\d+"', text).group(0), 'CURRENT_PROJECT_VERSION: "X"'
):
    sys.exit("refusing to write: unexpected edit")
if dry_run:
    print(f"build number {next_value} (dry run, {len(matches)} targets)")
else:
    path.write_text(updated)
    print(f"build number -> {next_value} ({len(matches)} targets)")
PY

if [[ " $* " != *" --dry-run "* && " $* " != *" --no-generate "* ]]; then
  xcodegen generate >/dev/null
  echo "regenerated HowToGo.xcodeproj"
fi
