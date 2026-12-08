#!/usr/bin/env bash
# Run the Mooneye test suite (acceptance + emulator-only) in headless mode.
#
# The prebuilt ROM archive is downloaded once into mooneye-tests/ (ignored by
# git). Known failures are tracked in tools/mooneye-known-failures.txt so CI
# only fails on new regressions.
#
# Usage:
#   tools/run-mooneye-tests.sh [options]
#
# Options:
#   --optimize MODE    Zig optimize mode (default: ReleaseFast)
#   --max-cycles N     Cycle limit per ROM (default: 100000000)
#   --timeout SECONDS  Wall-clock timeout per ROM (default: 20)
#   --suite-dir DIR    Use an existing extracted suite instead of downloading
#   --no-build         Use the existing zig-out/bin/gbemu
#   --strict           Also fail when a known failure unexpectedly passes
#   -h, --help         Show this help

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

MTS_VERSION="mts-20260714-0944-31510e1"
MTS_SHA256="18aa29462dfe1fcd32a2cb3621733abdc72410074918b9245aa99a6920f7d3f2"
MTS_URL="https://gekkio.fi/files/mooneye-test-suite/$MTS_VERSION/$MTS_VERSION.zip"

OPTIMIZE="ReleaseFast"
MAX_CYCLES="100000000"
TIMEOUT_SECONDS="20"
DO_BUILD=1
STRICT=0
SUITE_DIR=""

usage() {
    sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
    case "$1" in
        --optimize)
            [ $# -ge 2 ] || { echo "error: --optimize requires a value" >&2; exit 2; }
            OPTIMIZE="$2"
            shift 2
            ;;
        --max-cycles)
            [ $# -ge 2 ] || { echo "error: --max-cycles requires a value" >&2; exit 2; }
            MAX_CYCLES="$2"
            shift 2
            ;;
        --timeout)
            [ $# -ge 2 ] || { echo "error: --timeout requires a value" >&2; exit 2; }
            TIMEOUT_SECONDS="$2"
            shift 2
            ;;
        --suite-dir)
            [ $# -ge 2 ] || { echo "error: --suite-dir requires a value" >&2; exit 2; }
            SUITE_DIR="$2"
            shift 2
            ;;
        --no-build)
            DO_BUILD=0
            shift
            ;;
        --strict)
            STRICT=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

case "$OPTIMIZE" in
    Debug|ReleaseSafe|ReleaseFast|ReleaseSmall) ;;
    *)
        echo "error: invalid optimize mode: $OPTIMIZE" >&2
        exit 2
        ;;
esac

BIN="$ROOT/zig-out/bin/gbemu"
LOG_DIR="$ROOT/zig-out/mooneye-logs"
KNOWN_FILE="$ROOT/tools/mooneye-known-failures.txt"
MOONEYE_DIR="$ROOT/mooneye-tests"

if [ -z "$SUITE_DIR" ]; then
    SUITE_DIR="$MOONEYE_DIR/$MTS_VERSION"
    if [ ! -d "$SUITE_DIR/acceptance" ]; then
        mkdir -p "$MOONEYE_DIR"
        archive="$MOONEYE_DIR/$MTS_VERSION.zip"

        if [ ! -f "$archive" ]; then
            echo "==> Downloading Mooneye test suite $MTS_VERSION"
            if ! command -v curl >/dev/null 2>&1; then
                echo "error: curl is required to download the Mooneye suite" >&2
                exit 1
            fi
            curl -fL --retry 3 "$MTS_URL" -o "$archive.tmp" || {
                rm -f "$archive.tmp"
                echo "error: failed to download $MTS_URL" >&2
                exit 1
            }
            mv "$archive.tmp" "$archive"
        fi

        if command -v sha256sum >/dev/null 2>&1; then
            actual_sha256="$(sha256sum "$archive" | awk '{print $1}')"
        elif command -v shasum >/dev/null 2>&1; then
            actual_sha256="$(shasum -a 256 "$archive" | awk '{print $1}')"
        else
            echo "error: sha256sum or shasum is required" >&2
            exit 1
        fi

        if [ "$actual_sha256" != "$MTS_SHA256" ]; then
            echo "error: Mooneye archive checksum mismatch" >&2
            echo "       expected: $MTS_SHA256" >&2
            echo "       actual:   $actual_sha256" >&2
            rm -f "$archive"
            exit 1
        fi

        if ! command -v unzip >/dev/null 2>&1; then
            echo "error: unzip is required to extract the Mooneye suite" >&2
            exit 1
        fi

        echo "==> Extracting Mooneye test suite"
        unzip -q -o "$archive" -d "$MOONEYE_DIR" || exit 1
    fi
fi

if [ ! -d "$SUITE_DIR/acceptance" ]; then
    echo "error: invalid Mooneye suite directory: $SUITE_DIR" >&2
    exit 1
fi

if [ "$DO_BUILD" -eq 1 ]; then
    echo "==> Building gbemu ($OPTIMIZE)"
    zig build -Doptimize="$OPTIMIZE" || exit 1
fi

if [ ! -x "$BIN" ]; then
    echo "error: $BIN not found; run without --no-build" >&2
    exit 1
fi

rm -rf "$LOG_DIR"
mkdir -p "$LOG_DIR"

KNOWN_CLEAN="$LOG_DIR/known-failures.txt"
: > "$KNOWN_CLEAN"
if [ -f "$KNOWN_FILE" ]; then
    sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$KNOWN_FILE" | grep -v '^$' > "$KNOWN_CLEAN"
fi

ROM_LIST="$LOG_DIR/roms.txt"
find "$SUITE_DIR/acceptance" "$SUITE_DIR/emulator-only" -name '*.gb' | sort > "$ROM_LIST"
rom_count="$(wc -l < "$ROM_LIST" | tr -d ' ')"
if [ "$rom_count" -eq 0 ]; then
    echo "error: no .gb files found in $SUITE_DIR" >&2
    exit 1
fi

TIMEOUT_CMD=()
if command -v timeout >/dev/null 2>&1; then
    TIMEOUT_CMD=(timeout "$TIMEOUT_SECONDS")
elif command -v gtimeout >/dev/null 2>&1; then
    TIMEOUT_CMD=(gtimeout "$TIMEOUT_SECONDS")
fi

is_known_failure() {
    grep -qxF -- "$1" "$KNOWN_CLEAN"
}

PASS=0
XFAIL=0
XPASS=0
UNEXPECTED=0
UNEXPECTED_FILE="$LOG_DIR/unexpected-failures.txt"
XPASS_FILE="$LOG_DIR/unexpected-passes.txt"
: > "$UNEXPECTED_FILE"
: > "$XPASS_FILE"

echo "==> Running $rom_count Mooneye ROMs (max $MAX_CYCLES cycles each)"

while IFS= read -r rom; do
    rel="${rom#"$SUITE_DIR"/}"
    safe_name="${rel//\//_}"
    log="$LOG_DIR/$safe_name.log"

    printf '  %-55s ' "$rel"

    if [ ${#TIMEOUT_CMD[@]} -gt 0 ]; then
        "${TIMEOUT_CMD[@]}" "$BIN" --headless --max-cycles "$MAX_CYCLES" "$rom" >"$log" 2>&1
        code=$?
    else
        "$BIN" --headless --max-cycles "$MAX_CYCLES" "$rom" >"$log" 2>&1
        code=$?
    fi

    if grep -q 'Mooneye test: PASSED' "$log"; then
        status=PASS
    elif grep -q 'Mooneye test: FAILED' "$log"; then
        status=FAIL
    elif [ "$code" -eq 124 ]; then
        status=TIMEOUT
    else
        status=NORESULT
    fi

    if is_known_failure "$rel"; then
        if [ "$status" = "PASS" ]; then
            echo "XPASS"
            XPASS=$((XPASS + 1))
            echo "$rel" >> "$XPASS_FILE"
        else
            echo "xfail"
            XFAIL=$((XFAIL + 1))
        fi
    elif [ "$status" = "PASS" ]; then
        echo "ok"
        PASS=$((PASS + 1))
    else
        echo "$status (unexpected)"
        UNEXPECTED=$((UNEXPECTED + 1))
        echo "$rel ($status)" >> "$UNEXPECTED_FILE"
    fi
done < "$ROM_LIST"

echo
echo "==> Summary: $PASS passed, $XFAIL known failures, $XPASS unexpected passes, $UNEXPECTED unexpected failures"
echo "    Logs: $LOG_DIR"

if [ -s "$XPASS_FILE" ]; then
    echo
    echo "Known failures that now pass (update tools/mooneye-known-failures.txt):"
    sed 's/^/  - /' "$XPASS_FILE"
fi

if [ -s "$UNEXPECTED_FILE" ]; then
    echo
    echo "Unexpected failures:"
    sed 's/^/  - /' "$UNEXPECTED_FILE"
    exit 1
fi

if [ "$STRICT" -eq 1 ] && [ "$XPASS" -ne 0 ]; then
    exit 1
fi
