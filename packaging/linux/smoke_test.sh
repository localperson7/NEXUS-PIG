#!/usr/bin/env bash
# NEXUS PIG Linux AppImage launch smoke test with an isolated data directory.
# Requires: a display (real or xvfb-run), python3. Usage:
#   packaging/linux/smoke_test.sh dist/NEXUS-PIG-<ver>-linux-x86_64.AppImage [seconds]
# Passes when the app is still running after the startup window and created
# its SQLite database with the expected schema (the database is opened only
# after RustLib.init() succeeds, so this also proves the Rust FFI library loaded).
set -euo pipefail
APPIMAGE="$(readlink -f "$1")"
WAIT="${2:-20}"
EXPECTED_SCHEMA="${EXPECTED_SCHEMA:-8}"
SANDBOX="$(mktemp -d)"
trap 'kill "${PID:-0}" 2>/dev/null || true; rm -rf "$SANDBOX"' EXIT

export HOME="$SANDBOX/home" XDG_DATA_HOME="$SANDBOX/data" XDG_CONFIG_HOME="$SANDBOX/config" XDG_CACHE_HOME="$SANDBOX/cache"
mkdir -p "$HOME" "$XDG_DATA_HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"

[ -x "$APPIMAGE" ] || { echo "FAIL: $APPIMAGE is not executable" >&2; exit 1; }
"$APPIMAGE" --appimage-extract-and-run >"$SANDBOX/app.log" 2>&1 &
PID=$!
sleep "$WAIT"
if ! kill -0 "$PID" 2>/dev/null; then
  echo "FAIL: app exited early"; cat "$SANDBOX/app.log"; exit 1
fi
DB="$(find "$XDG_DATA_HOME" -name nexus_pig_goals.db | head -1)"
[ -n "$DB" ] || { echo "FAIL: database not created under $XDG_DATA_HOME"; cat "$SANDBOX/app.log"; exit 1; }
SCHEMA="$(python3 -I -c 'import sqlite3,sys; print(sqlite3.connect("file:"+sys.argv[1]+"?mode=ro", uri=True).execute("PRAGMA user_version").fetchone()[0])' "$DB")"
echo "running pid=$PID db=${DB#"$SANDBOX"/} user_version=$SCHEMA"
[ "$SCHEMA" = "$EXPECTED_SCHEMA" ] || { echo "FAIL: schema $SCHEMA != $EXPECTED_SCHEMA"; exit 1; }
echo "PASS"
