# Loop Graph — Garmin Edge datafield with a glucose graph

A Garmin Connect IQ datafield for Garmin devices (watches and bike computers) that shows current blood glucose (with trend arrow and delta), insulin on board, carbs on board, and a multi-hour glucose graph — fed over Bluetooth by the GarminSmartwatchKit watch plugin (Loop and Trio), the GarminDataFieldService Loop plugin, or Trio's built-in Garmin support, using the same message format as the published Trio Datafield. Works entirely offline.  Currently the display is optimized / tested primarily for larger devices (e.g. Edge); there may be better options for devices with smaller displays, though the design aim is for the display to adapt gracefully to display size. Reports welcome from other devices.  *I hope to put this on the Connect IQ store soon, but it's not there yet.*

**Disclaimer:** This is a DIY project for personal use. It is **NOT** a medical device and must not be used for treatment decisions. Always confirm with a fingerstick or your CGM app. Provided as-is, untested except by its author.

## Attribution

This is a fork of the Trio Datafield, originally created by **Ivan Valkou** (https://github.com/ivalkou) and **Pierre Lagarde** (https://github.com/avouspierre), © 2023 ivalkou / Lagarde. The upstream repository this fork is based on is maintained by **Robert Günther** (mountrcg, https://github.com/mountrcg), who has kindly confirmed we may build on his code and share the result. Thanks to all three.

## License

MIT — see [LICENSE](LICENSE).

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

## Installing on the Edge or other device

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

## Forecast formats

The first entry of a message may carry a glucose forecast in any of these
forms (all in mg/dL). The graph draws one forecast curve as a dashed line, and a
range across several curves as a shaded cone:

| Sender | Fields |
|---|---|
| GarminSmartwatchKit (Loop and Trio watch plugin) | `forecastDate` (ms) with `forecastLow` / `forecastHigh`: value arrays 5 minutes apart. When low equals high everywhere (Loop's single curve), it is drawn as a line. |
| GarminDataFieldService (Loop service plugin) | `predicted`: `[ms, value]` pairs |
| Pair-format cone | `predictedMin` / `predictedMax`: `[ms, value]` pairs |

If both a pair format and `forecastLow`/`forecastHigh` are present, the pair
format is used. A message without any forecast clears the one shown before.

## Unit tests

```bash
"$SDK/bin/monkeyc" -f monkey.jungle -d edge540 -o test.prg \
    -y developer_key.der --unit-test
"$SDK/bin/connectiq" &          # the simulator must be running
"$SDK/bin/monkeydo" test.prg edge540 -t
```
