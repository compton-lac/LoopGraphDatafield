# Loop Graph — Garmin Edge datafield with a glucose graph

A Garmin Connect IQ **datafield** for Edge bike computers that shows current
blood glucose (with trend arrow and delta), insulin on board, carbs on board,
and a **multi-hour glucose graph** — fed over Bluetooth by the
[GarminDataFieldService](../GarminDataFieldService) Loop plugin (or by Trio),
using the same message format as the published Trio Datafield. Works entirely
offline.

**Disclaimer:** This is a DIY project for personal use. It is **NOT** a medical
device and must not be used for treatment decisions. Always confirm with a
fingerstick or your CGM app. Provided as-is, untested except by its author.

## Attribution

This is a fork of the Trio Datafield, originally created by **Ivan Valkou**
(https://github.com/ivalkou) and **Pierre Lagarde**
(https://github.com/avouspierre), © 2023 ivalkou / Lagarde. The upstream
repository this fork is based on is maintained by **Robert Günther**
(mountrcg, https://github.com/mountrcg), who has kindly confirmed we may
build on his code and share the result. Thanks to all three.

## License

MIT — see [LICENSE](LICENSE).

Changes from upstream:
- Keeps the **full glucose history array** the phone sends (upstream stored
  only the newest entry) in a small ring buffer (`HistoryStore.mc`, 48 points)
  persisted in `Application.Storage`.
- Replaces the XML-layout text UI with direct drawing: header row
  (IOB | BG + arrow + delta | COB) plus a **3-hour glucose graph** with
  low/high threshold lines (70/180 mg/dL), hour tick marks, auto-scaled
  Y-axis with min/max labels, gap-aware line segments, and out-of-range
  points colored red/yellow.
- Edge-only product list; new application UUID
  (`2e18aaa2-2b57-47d3-8ace-f9cd27c0d765`) so it can coexist with the store
  Trio Datafield.
- Retains upstream's staleness coloring (background turns yellow at 8 min
  since the last loop, red at 14) and mg/dL–mmol/L display conversion.

## Building

1. Create a free Garmin developer account and install the
   [Connect IQ SDK Manager](https://developer.garmin.com/connect-iq/sdk/);
   use it to download the latest SDK and the device files for your Edge.
2. Generate a developer key (once):
   ```bash
   openssl genrsa -out developer_key.pem 4096
   openssl pkcs8 -topk8 -inform PEM -outform DER -in developer_key.pem \
       -out developer_key.der -nocrypt
   ```
3. Build (adjust the SDK path and device id, e.g. `edge540`, `edge840`, `edge1040`):
   ```bash
   SDK=~/Library/Application\ Support/Garmin/ConnectIQ/Sdks/<sdk-folder>
   "$SDK/bin/monkeyc" -f monkey.jungle -d edge540 -o LoopGraph.prg \
       -y developer_key.der
   ```
   Or open the folder in VS Code with the *Monkey C* extension and use
   **Monkey C: Build for Device**.

## Installing on the Edge

1. Connect the Edge to your computer over USB.
   - **Older Edges (530/830/1030 and earlier):** the device mounts as a USB
     drive in the Finder.
   - **Newer Edges (540/840/1040/1050/Explore 2 and later):** the device uses
     MTP, which macOS does not support natively. Use
     [OpenMTP](https://openmtp.ganeshrvel.com/) (free, `brew install --cask
     openmtp`) to browse the device — quit Garmin Express first, since only
     one app can talk to an MTP device at a time. (On Windows or Linux the
     device shows up directly.)
2. Copy the `dist/LoopGraph-<yourmodel>.prg` for your device into the Edge's
   `Garmin/Apps/` folder and eject/disconnect.
3. On the Edge, add the **Loop Graph** datafield to a data screen
   (Connect IQ section). A full-screen or half-screen field gives the graph
   the most room; in very short fields the graph is hidden and only the
   header row is shown.

## Connecting to Loop

In Loop: Settings → Services → Garmin Datafield → **Connect IQ App** →
**Loop Graph Datafield**. (If you built from a modified manifest with your own
UUID, choose **Custom App UUID** and enter it.)

## Testing in the simulator (no device needed)

The quickest way is the demo script, which builds a temporary copy seeded
with fake glucose data (history, IOB/COB, and a prediction curve) and loads
it into the simulator — the project source is not modified:

```bash
Scripts/simulate-demo.sh                # Edge Explore 2 (default)
Scripts/simulate-demo.sh fr965          # or any other device id
```

For manual testing with your own payloads:

```bash
"$SDK/bin/connectiq" &          # start the simulator
"$SDK/bin/monkeydo" LoopGraph.prg edge540
```
Then use the simulator's *Simulation → App Data* (or the VS Code extension's
"Simulate Data") to inject a phone message: an array of dictionaries in the
Trio watch-state format (first entry with `sgv`, `date`, `glucoseDate`,
`direction`, `iob`, `cob`, `units_hint`, …; subsequent entries with `date` and
`sgv` for history).
