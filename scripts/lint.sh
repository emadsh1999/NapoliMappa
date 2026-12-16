#!/usr/bin/env bash
# House rules that the compiler cannot enforce. SwiftLint is intentionally
# configured with a small opt-in rule set so this stays fast and reviewable.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v swiftlint >/dev/null 2>&1; then
  echo "swiftlint is not installed; run 'brew install swiftlint' to lint locally." >&2
  exit 0
fi

# SwiftLint's embedded SourceKitten may not find the framework that ships in
# the selected Xcode toolchain. Pointing DYLD at the toolchain is harmless
# when the default search path already contains it.
DEVELOPER="${DEVELOPER_DIR:-$(xcode-select -p)}"
TOOLCHAIN_LIB="${DEVELOPER}/Toolchains/XcodeDefault.xctoolchain/usr/lib"
if [[ ! -d "${TOOLCHAIN_LIB}/sourcekitdInProc.framework"       && -d "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/sourcekitdInProc.framework" ]]; then
  TOOLCHAIN_LIB="/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib"
fi
export DYLD_FRAMEWORK_PATH="${TOOLCHAIN_LIB}${DYLD_FRAMEWORK_PATH:+:${DYLD_FRAMEWORK_PATH}}"

exec swiftlint lint --quiet --strict
