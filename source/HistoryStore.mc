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

            // Predicted glucose: [ms, mg/dL] pairs, replaced wholesale each
            // message (and cleared when absent, so stale forecasts never
            // linger). Sampling interval is not assumed; only timestamps.
            var predicted = [];
            var rawPredicted = (first as Dictionary)["predicted"];
            if (rawPredicted instanceof Array) {
                for (var p = 0; p < rawPredicted.size(); p++) {
                    var pair = rawPredicted[p];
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
                    predicted.add([(ms.toLong() / 1000).toNumber(), value.toNumber()]);
                }
            }
            Application.Storage.setValue("predicted", predicted);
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
