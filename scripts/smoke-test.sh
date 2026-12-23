#!/bin/bash
# Installs the .dmg on a throwaway Mac and checks that the app changes the mouse. Usage: smoke-test.sh <file.dmg>
set -euo pipefail

# It installs an app and gives it a permission without asking.
if [ "${CI:-}" != true ]; then
  echo "Only for the machines of GitHub Actions." >&2
  exit 1
fi

id=io.github.hquan187-soict.MouseFixed
volume=$(mktemp -d)
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$volume" "$1"
ditto "$volume/Mouse Fixed.app" "/Applications/Mouse Fixed.app"
hdiutil detach -quiet "$volume"

sw_vers
uname -m
sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" \
  "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, flags)
   VALUES ('kTCCServiceAccessibility', '$id', 0, 2, 4, 1, 'UNUSED', 0);"

swiftc "$(dirname "$0")/smoke-test.swift" -o "$volume/smoke-test"
open "/Applications/Mouse Fixed.app"
sleep 5
"$volume/smoke-test"
pgrep -x "Mouse Fixed"
