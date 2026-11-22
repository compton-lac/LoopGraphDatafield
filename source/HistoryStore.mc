//**********************************************************************
// DESCRIPTION : Glucose history storage for the Loop Graph datafield.
//               Merges readings from incoming phone messages into a small
//               newest-first ring buffer in Application.Storage so the view
//               can draw a graph spanning several hours.
// AUTHORS : Fork of the Trio Datafield by Ivan Valkou / Pierre Lagarde;
//           upstream repository by Robert Günther (mountrcg)
//           (https://github.com/ivalkou, https://github.com/avouspierre);
//           history buffer added for Loop Graph.
// COPYRIGHT : (c) 2023 ivalkou / Lagarde; modifications (c) 2026
//

import Toybox.Application;
import Toybox.Lang;

(:background)
module HistoryStore {

    const MAX_POINTS = 48;
    const DUPLICATE_WINDOW_SEC = 60;
    // forecastLow/forecastHigh spacing, fixed by the sender's format.
    const FORECAST_STEP_SEC = 300;
    // 2 h of 5-minute forecast values: the graph shows 1 h ahead, and the
    // sender may send up to 4 h, which would only cost storage.
    const MAX_FORECAST_POINTS = 24;

    // Handles a phone message payload (the Trio-format array, or a bare
    // dictionary): stores the first entry as "status" and merges every
    // entry's [timestamp, sgv] into the "history" buffer.
    function updateFromMessage(data) as Void {
        var entries;
        if (data instanceof Array) {
            entries = data;
        } else if (data instanceof Dictionary) {
            entries = [data];
        } else {
            return;
        }
        if (entries.size() == 0) {
            return;
        }

        var first = entries[0];
        if (first instanceof Dictionary) {
            Application.Storage.setValue("status", first as Dictionary);

            // Forecast data, replaced wholesale each message (and cleared when
            // absent, so stale forecasts never linger):
            //  - "predicted": a single forecast line (e.g. Loop)
            //  - "predictedMin"/"predictedMax": the envelope across all of the
            //    sender's forecast curves (e.g. Trio's cone of uncertainty)
            // All are [ms, mg/dL] pairs; sampling interval is not assumed.
            //  - "forecastDate" + "forecastLow"/"forecastHigh": the cone as
            //    two arrays of mg/dL values 5 minutes apart from forecastDate
            //    (the GarminSmartwatchKit plugin for Loop and Trio). Used only
            //    when the pair formats above are absent.
            var dict = first as Dictionary;
            var predicted = parsePairs(dict["predicted"]);
            var predMin = parsePairs(dict["predictedMin"]);
            var predMax = parsePairs(dict["predictedMax"]);
            if (predicted.size() == 0 && predMin.size() == 0 && predMax.size() == 0) {
                var cone = parseForecastCone(dict);
                predMin = cone[0];
                predMax = cone[1];
                // A single forecast curve (Loop) arrives with low == high:
                // draw it as a line rather than a zero-width cone.
                if (isSameCurve(predMin, predMax)) {
                    predicted = predMin;
                    predMin = [];
                    predMax = [];
                }
            }
            Application.Storage.setValue("predicted", predicted);
            Application.Storage.setValue("predictedMin", predMin);
            Application.Storage.setValue("predictedMax", predMax);
        }

        var history = Application.Storage.getValue("history");
        if (!(history instanceof Array)) {
            history = [];
        }

        for (var i = 0; i < entries.size(); i++) {
            var entry = entries[i];
            if (!(entry instanceof Dictionary)) {
                continue;
            }
            var sgv = entry["sgv"];
            // The first array entry carries the loop timestamp in "date" and
            // the reading's own timestamp in "glucoseDate"; history entries
            // carry the reading timestamp in "date".
            var dateMs = entry["date"];
            if (i == 0 && entry["glucoseDate"] != null) {
                dateMs = entry["glucoseDate"];
            }
            if (sgv == null || dateMs == null) {
                continue;
            }
            if (!(sgv instanceof Number || sgv instanceof Float || sgv instanceof Long || sgv instanceof Double)) {
                continue;
            }
            if (!(dateMs instanceof Number || dateMs instanceof Long)) {
                continue;
            }
            var seconds = (dateMs.toLong() / 1000).toNumber();
            var value = sgv.toNumber();
            if (seconds <= 0 || value <= 0) {
                continue;
            }
            history = insertReading(history, seconds, value);
        }

        if (history.size() > MAX_POINTS) {
            history = history.slice(0, MAX_POINTS);
        }
        Application.Storage.setValue("history", history);
    }

    // Converts a wire array of [ms, mg/dL] pairs into [[seconds, value]],
    // dropping anything malformed. Returns [] for missing/invalid input.
    function parsePairs(raw) as Array {
        var pairs = [];
        if (!(raw instanceof Array)) {
            return pairs;
        }
        for (var i = 0; i < raw.size(); i++) {
            var pair = raw[i];
            if (!(pair instanceof Array) || pair.size() < 2) {
                continue;
            }
            var ms = pair[0];
            var value = pair[1];
            if (!(ms instanceof Number || ms instanceof Long)) {
                continue;
            }
            if (!(value instanceof Number || value instanceof Long || value instanceof Float || value instanceof Double)) {
                continue;
            }
            pairs.add([(ms.toLong() / 1000).toNumber(), value.toNumber()]);
        }
        return pairs;
    }

    // Converts "forecastDate" (ms) plus the "forecastLow"/"forecastHigh"
    // value arrays (mg/dL, FORECAST_STEP_SEC apart) into two [[seconds,
    // value]] lists, [low, high]. Both are [] unless all three are present
    // and well-formed; a malformed value pair is skipped in both lists so
    // they stay aligned. At most MAX_FORECAST_POINTS are kept.
    function parseForecastCone(dict as Dictionary) as Array {
        var low = [];
        var high = [];
        var start = dict["forecastDate"];
        var lowRaw = dict["forecastLow"];
        var highRaw = dict["forecastHigh"];
        if (!(start instanceof Number || start instanceof Long)
            || !(lowRaw instanceof Array) || !(highRaw instanceof Array)) {
            return [low, high];
        }
        var startSec = (start.toLong() / 1000).toNumber();
        if (startSec <= 0) {
            return [low, high];
        }
        var count = lowRaw.size() < highRaw.size() ? lowRaw.size() : highRaw.size();
        if (count > MAX_FORECAST_POINTS) {
            count = MAX_FORECAST_POINTS;
        }
        for (var i = 0; i < count; i++) {
            var lo = lowRaw[i];
            var hi = highRaw[i];
            if (!isNumeric(lo) || !isNumeric(hi)) {
                continue;
            }
            var ts = startSec + i * FORECAST_STEP_SEC;
            low.add([ts, lo.toNumber()]);
            high.add([ts, hi.toNumber()]);
        }
        return [low, high];
    }

    function isNumeric(value) as Boolean {
        return value instanceof Number || value instanceof Long
            || value instanceof Float || value instanceof Double;
    }

    // True when both lists hold the same non-empty sequence of points.
    function isSameCurve(a as Array, b as Array) as Boolean {
        if (a.size() == 0 || a.size() != b.size()) {
            return false;
        }
        for (var i = 0; i < a.size(); i++) {
            if (a[i][0] != b[i][0] || a[i][1] != b[i][1]) {
                return false;
            }
        }
        return true;
    }

    // Inserts a reading keeping the buffer sorted newest-first; readings
    // within DUPLICATE_WINDOW_SEC of an existing one are considered
    // duplicates and dropped.
    function insertReading(history as Array, seconds as Number, value as Number) as Array {
        for (var i = 0; i < history.size(); i++) {
            var existing = history[i];
            if (!(existing instanceof Array) || existing.size() < 2) {
                continue;
            }
            var ts = existing[0] as Number;
            if ((seconds - ts).abs() < DUPLICATE_WINDOW_SEC) {
                return history;
            }
            if (seconds > ts) {
                var merged = history.slice(0, i);
                merged.add([seconds, value]);
                merged.addAll(history.slice(i, null));
                return merged;
            }
        }
        history.add([seconds, value]);
        return history;
    }
}
