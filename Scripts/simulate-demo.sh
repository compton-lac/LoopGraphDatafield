#!/bin/bash
# Launches the Loop Graph datafield in the Connect IQ simulator with a
# populated demo curve (3 h of glucose incl. a low and a high excursion,
# IOB/COB, and a rising 1 h prediction), so the display can be explored
# without a phone feeding it.
#
# Usage:  Scripts/simulate-demo.sh [deviceId]
#         deviceId defaults to edgeexplore2; any id from
#         ~/Library/Application Support/Garmin/ConnectIQ/Devices works
#         (e.g. edge1040, fr965, fenix7, venu2).
#
# Once loaded, use the simulator's "Data Fields" > "Layout" menu to switch
# field arrangements. The demo seed lives only in a temporary copy of the
# project; the real source is never modified.

set -euo pipefail

DEVICE="${1:-edgeexplore2}"
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CIQ_ROOT="$HOME/Library/Application Support/Garmin/ConnectIQ"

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

# --- Developer key (generate once if missing) ---
KEY="$HOME/.garmin-ciq/developer_key.der"
if [ ! -f "$KEY" ]; then
    mkdir -p "$HOME/.garmin-ciq"
    openssl genrsa -out "$HOME/.garmin-ciq/developer_key.pem" 4096 2>/dev/null
    openssl pkcs8 -topk8 -inform PEM -outform DER \
        -in "$HOME/.garmin-ciq/developer_key.pem" -out "$KEY" -nocrypt
    chmod 600 "$HOME/.garmin-ciq/"*
    echo "Generated developer key at $KEY"
fi

# --- Make a temporary copy of the project and inject the demo seed ---
WORK="$(mktemp -d /tmp/loopgraph-demo.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
cp -R "$PROJECT_DIR/source" "$PROJECT_DIR/resources" \
      "$PROJECT_DIR/manifest.xml" "$PROJECT_DIR/monkey.jungle" "$WORK/"

python3 - "$WORK/source/LoopGraphDataFieldApp.mc" <<'EOF'
import sys
path = sys.argv[1]
s = open(path).read()
seed = '''
        // DEMO SEED (temporary copy only): fake glucose history + prediction
        var now = Time.now().value();
        var values = [112, 104, 96, 84, 74, 66, 63, 68, 78, 92, 106, 118, 128, 138, 150, 163, 176, 188, 197, 193, 184, 172, 158, 146, 136, 128, 121, 116, 111, 108, 104, 101, 98, 96, 94, 92];
        var hist = [];
        for (var i = 0; i < values.size(); i++) {
            hist.add([now - 120 - i * 300, values[i]]);
        }
        Application.Storage.setValue("history", hist);
        var pred = [];
        var predMin = [];
        var predMax = [];
        var predValues = [118, 126, 135, 145, 152, 157];
        var predMinValues = [114, 118, 122, 126, 128, 128];
        var predMaxValues = [122, 136, 152, 168, 178, 186];
        for (var i = 0; i < predValues.size(); i++) {
            pred.add([now + (i + 1) * 600, predValues[i]]);
            predMin.add([now + (i + 1) * 600, predMinValues[i]]);
            predMax.add([now + (i + 1) * 600, predMaxValues[i]]);
        }
        Application.Storage.setValue("predicted", pred);
        Application.Storage.setValue("predictedMin", predMin);
        Application.Storage.setValue("predictedMax", predMax);
        Application.Storage.setValue("status", {
            "sgv" => values[0],
            "date" => (now - 180).toLong() * 1000,
            "glucoseDate" => (now - 120).toLong() * 1000,
            "delta" => 8,
            "direction" => "FortyFiveUp",
            "units_hint" => "mgdl",
            "iob" => 1.4,
            "cob" => 18,
            "eventualBG" => 157,
            "displayPrimaryAttributeChoice" => "cob",
            "displaySecondaryAttributeChoice" => "eventualBG"
        });
'''
anchor = "    function onStart(state as Dictionary?) as Void {"
if anchor not in s:
    sys.exit("Seed anchor not found in LoopGraphDataFieldApp.mc")
open(path, "w").write(s.replace(anchor, anchor + seed, 1))
EOF

# --- Build for the requested device ---
echo "Building demo for $DEVICE ..."
"$SDK/bin/monkeyc" -f "$WORK/monkey.jungle" -d "$DEVICE" \
    -o "$WORK/demo.prg" -y "$KEY"

# --- Launch the simulator and load the app ---
open -a "$SDK/bin/ConnectIQ.app"
sleep 6
"$SDK/bin/monkeydo" "$WORK/demo.prg" "$DEVICE" &
MONKEYDO_PID=$!
sleep 8
echo
echo "Loaded on $DEVICE. Use 'Data Fields > Layout' in the simulator to"
echo "switch field arrangements. Ctrl-C here (or quit the simulator) when done."
wait "$MONKEYDO_PID" 2>/dev/null || true
