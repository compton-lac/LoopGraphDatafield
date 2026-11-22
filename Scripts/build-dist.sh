#!/bin/bash
#
# build-dist.sh — build distributable .prg files into dist/
#
# Usage:
#   Scripts/build-dist.sh                    # build every device in DEVICES below
#   Scripts/build-dist.sh edgeexplore2       # build one
#   Scripts/build-dist.sh fenix7 venu2       # build several
#   Scripts/build-dist.sh --list             # print the device list and exit
#
# Each device is built to a temporary file and only moved into dist/ on success,
# so a failing build never replaces a working .prg. A failed device does not stop
# the others; failures are listed at the end and the script exits non-zero.
#
# dist/ is gitignored, so the default device list lives here rather than being
# derived from whatever happens to be on disk.

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CIQ_ROOT="$HOME/Library/Application Support/Garmin/ConnectIQ"

# Representative targets. The manifest supports many more products; these are the
# ones worth shipping prebuilt. Add a device here once you have someone to test it.
DEVICES=(
    edge530 edge540 edge550 edge830 edge840 edge850
    edge1030 edge1030bontrager edge1030plus edge1040 edge1050
    edgeexplore2 edgemtb
    enduro3 epix2 fenix5plus fenix6 fenix6pro fenix7
    fr55 fr255 fr965 instinct2 venu2 venusq vivoactive4
)

if [ "${1:-}" = "--list" ]; then
    printf '%s\n' "${DEVICES[@]}"
    exit 0
fi

if [ "$#" -gt 0 ]; then
    DEVICES=("$@")
fi

# --- Locate the current SDK ---
SDK="$(cat "$CIQ_ROOT/current-sdk.cfg" 2>/dev/null || true)"
if [ -z "$SDK" ] || [ ! -d "$SDK" ]; then
    echo "ERROR: Connect IQ SDK not found (install via the SDK Manager)." >&2
    exit 1
fi

# --- Java (monkeyc needs it; Homebrew openjdk is keg-only) ---
if [ -d /opt/homebrew/opt/openjdk/bin ]; then
    export PATH="/opt/homebrew/opt/openjdk/bin:$PATH"
fi

# --- Developer key ---
# Deliberately NOT generated here, unlike simulate-demo.sh. These artifacts get
# shared and eventually published; signing them with a freshly minted key would
# silently break the identity the store listing and earlier builds used.
KEY="$HOME/.garmin-ciq/developer_key.der"
if [ ! -f "$KEY" ]; then
    echo "ERROR: developer key not found at $KEY" >&2
    echo "       Restore your existing key - do not generate a new one for" >&2
    echo "       builds you intend to share or publish." >&2
    exit 1
fi

# --- Preflight ---
# monkeyc's own errors for these three cases are easy to misread as each other,
# so check them up front and say which one it is:
#   1. no device files in the SDK (typo, or never downloaded in SDK Manager)
#   2. device not listed in manifest.xml's products
#   3. device's Connect IQ version is below the manifest's minApiLevel
# Case 3 in particular is invisible from the device name alone — e.g. edge520plus
# is a real, installed device that simply cannot run a 3.3.0 app.
device_precheck() {
    python3 - "$1" "$CIQ_ROOT" "$PROJECT_DIR/manifest.xml" <<'PY'
import difflib, json, os, re, sys

device, ciq_root, manifest_path = sys.argv[1], sys.argv[2], sys.argv[3]
devices_dir = os.path.join(ciq_root, "Devices")
device_dir = os.path.join(devices_dir, device)

if not os.path.isdir(device_dir):
    installed = sorted(
        d for d in os.listdir(devices_dir) if os.path.isdir(os.path.join(devices_dir, d))
    ) if os.path.isdir(devices_dir) else []
    hint = ""
    close = difflib.get_close_matches(device, installed, n=3, cutoff=0.6)
    if close:
        hint = " — did you mean: %s?" % ", ".join(close)
    else:
        hint = " — not in this SDK; download it in the SDK Manager if it exists"
    sys.exit("no device files%s" % hint)

manifest = open(manifest_path).read()

# API level first: it is the decisive blocker. A device below the floor cannot run
# the app no matter what the products list says, so reporting "add it to the
# manifest" there would send you down a dead end.
required = re.search(r'minApiLevel="([0-9.]+)"', manifest)
if required:
    want = tuple(int(p) for p in required.group(1).split("."))
    try:
        parts = json.load(open(os.path.join(device_dir, "compiler.json")))["partNumbers"]
        have_strs = {p["connectIQVersion"] for p in parts if p.get("connectIQVersion")}
    except (OSError, KeyError, ValueError):
        have_strs = set()
    if have_strs:
        best = max(tuple(int(p) for p in v.split(".")) for v in have_strs)
        if best < want:
            sys.exit(
                "Connect IQ %s < manifest minApiLevel %s — this device cannot run the app"
                % (".".join(str(n) for n in best), required.group(1))
            )

if not re.search(r'id="%s"' % re.escape(device), manifest):
    sys.exit("not listed in manifest.xml products — add it there first")
PY
}

mkdir -p "$PROJECT_DIR/dist"
WORK="$(mktemp -d /tmp/loopgraph-dist.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

built=()
failed=()
skipped=()

for device in "${DEVICES[@]}"; do
    if ! reason="$(device_precheck "$device" 2>&1)"; then
        echo "SKIP  $device — $reason" >&2
        skipped+=("$device")
        continue
    fi

    echo "==> $device"
    out="$WORK/LoopGraph-$device.prg"

    if "$SDK/bin/monkeyc" \
            -f "$PROJECT_DIR/monkey.jungle" \
            -d "$device" \
            -o "$out" \
            -y "$KEY"; then
        mv -f "$out" "$PROJECT_DIR/dist/LoopGraph-$device.prg"
        # monkeyc writes the symbol file alongside the output; it is what decodes
        # a CIQ_LOG stack trace, so keep it with the .prg.
        if [ -f "$out.debug.xml" ]; then
            mv -f "$out.debug.xml" "$PROJECT_DIR/dist/LoopGraph-$device.prg.debug.xml"
        fi
        built+=("$device")
    else
        echo "FAIL  $device — dist/LoopGraph-$device.prg left unchanged" >&2
        failed+=("$device")
    fi
done

echo
echo "Built ${#built[@]}: ${built[*]:-(none)}"
if [ "${#skipped[@]}" -gt 0 ]; then
    echo "Skipped ${#skipped[@]} (unsupported, see above): ${skipped[*]}"
fi
if [ "${#failed[@]}" -gt 0 ]; then
    echo "Failed ${#failed[@]}: ${failed[*]}" >&2
    exit 1
fi
