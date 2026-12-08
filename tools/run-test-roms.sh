#!/usr/bin/env bash
# Run the Blargg test ROM suite in headless mode.
#
# Usage:
#   tools/run-test-roms.sh [options]
#
# Options:
#   --optimize MODE    Zig optimize mode (default: ReleaseFast)
#   --max-cycles N     Cycle limit per ROM (default: 500000000)
#   --timeout SECONDS  Wall-clock timeout per ROM (default: 120)
#   --no-build         Use the existing zig-out/bin/gbemu
#   --all              Also run the individual cpu_instrs ROMs
#   -h, --help         Show this help

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

OPTIMIZE="ReleaseFast"
MAX_CYCLES="500000000"
TIMEOUT_SECONDS="120"
DO_BUILD=1
RUN_ALL=0

usage() {
    sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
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
        --no-build)
            DO_BUILD=0
            shift
            ;;
        --all)
            RUN_ALL=1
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
        echo "       expected Debug, ReleaseSafe, ReleaseFast, or ReleaseSmall" >&2
        exit 2
        ;;
esac

ROM_ROOT="$ROOT/gb-test-roms"
BIN="$ROOT/zig-out/bin/gbemu"
LOG_DIR="$ROOT/zig-out/test-logs"

if [ ! -f "$ROM_ROOT/cpu_instrs/cpu_instrs.gb" ]; then
    echo "error: gb-test-roms submodule is missing or empty." >&2
    echo "       run: git submodule update --init --recursive" >&2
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

TIMEOUT_CMD=()
if command -v timeout >/dev/null 2>&1; then
    TIMEOUT_CMD=(timeout "$TIMEOUT_SECONDS")
elif command -v gtimeout >/dev/null 2>&1; then
    TIMEOUT_CMD=(gtimeout "$TIMEOUT_SECONDS")
fi

PASSED=0
FAILED=0
FAILED_NAMES=()

run_rom() {
    local label="$1"
    local rom="$2"
    shift 2

    local safe_name="${label//\//_}"
    safe_name="${safe_name// /_}"
    local log="$LOG_DIR/$safe_name.log"

    printf '  %-22s ' "$label"

    local code
    if [ ${#TIMEOUT_CMD[@]} -gt 0 ]; then
        "${TIMEOUT_CMD[@]}" "$BIN" --headless "$@" \
            --max-cycles "$MAX_CYCLES" "$rom" >"$log" 2>&1
        code=$?
    else
        "$BIN" --headless "$@" \
            --max-cycles "$MAX_CYCLES" "$rom" >"$log" 2>&1
        code=$?
    fi

    if [ "$code" -eq 124 ]; then
        echo "TIMEOUT"
        FAILED=$((FAILED + 1))
        FAILED_NAMES+=("$label (timeout)")
        return
    fi

    if [ "$code" -ne 0 ]; then
        echo "ERROR (exit $code)"
        FAILED=$((FAILED + 1))
        FAILED_NAMES+=("$label (exit $code)")
        return
    fi

    if grep -q 'Failed' "$log"; then
        echo "FAIL"
        FAILED=$((FAILED + 1))
        FAILED_NAMES+=("$label")
        return
    fi

    if grep -q 'Passed' "$log"; then
        echo "ok"
        PASSED=$((PASSED + 1))
        return
    fi

    echo "NO RESULT"
    FAILED=$((FAILED + 1))
    FAILED_NAMES+=("$label (no result)")
}

echo "==> Running test ROMs (max $MAX_CYCLES cycles each)"

run_rom "cpu_instrs"      "$ROM_ROOT/cpu_instrs/cpu_instrs.gb"
run_rom "instr_timing"    "$ROM_ROOT/instr_timing/instr_timing.gb"
run_rom "mem_timing"      "$ROM_ROOT/mem_timing/mem_timing.gb"
run_rom "mem_timing-2"    "$ROM_ROOT/mem_timing-2/mem_timing.gb"
run_rom "halt_bug"        "$ROM_ROOT/halt_bug.gb"
run_rom "interrupt_time"  "$ROM_ROOT/interrupt_time/interrupt_time.gb"
run_rom "dmg_sound"       "$ROM_ROOT/dmg_sound/dmg_sound.gb"
run_rom "cgb_sound"       "$ROM_ROOT/cgb_sound/cgb_sound.gb"
# The OAM bug only exists on DMG; the ROM header claims CGB compatibility.
run_rom "oam_bug"         "$ROM_ROOT/oam_bug/oam_bug.gb" --dmg

if [ "$RUN_ALL" -eq 1 ]; then
    echo "==> Running individual cpu_instrs ROMs"
    for rom in "$ROM_ROOT"/cpu_instrs/individual/*.gb; do
        label="cpu_instrs/$(basename "$rom" .gb)"
        run_rom "$label" "$rom"
    done
fi

echo
echo "==> Summary: $PASSED passed, $FAILED failed"
echo "    Logs: $LOG_DIR"

if [ "$FAILED" -ne 0 ]; then
    echo
    echo "Failed:"
    for name in "${FAILED_NAMES[@]}"; do
        echo "  - $name"
    done
    exit 1
fi
