// Unit tests for HistoryStore forecast parsing. (:test) code is left out of
// normal builds; run with --unit-test (see README, "Unit tests").

import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

(:test)
module ForecastTests {
    function first(extra as Dictionary) as Dictionary {
        var d = { "sgv" => 120, "date" => 1700000000000l, "glucoseDate" => 1700000000000l };
        var keys = extra.keys();
        for (var i = 0; i < keys.size(); i++) { d[keys[i]] = extra[keys[i]]; }
        return d;
    }
    function size(key as String) as Number {
        var v = Application.Storage.getValue(key);
        return (v instanceof Array) ? v.size() : -1;
    }

    (:test)
    function loopSingleCurveBecomesLine(logger as Logger) as Boolean {
        HistoryStore.updateFromMessage([first({ "forecastDate" => 1700000300000l,
            "forecastLow" => [120, 125, 130], "forecastHigh" => [120, 125, 130] })]);
        var p = Application.Storage.getValue("predicted") as Array;
        logger.debug("predicted=" + p);
        return p.size() == 3 && p[0][0] == 1700000300 && p[2][0] == 1700000900
            && p[2][1] == 130 && size("predictedMin") == 0 && size("predictedMax") == 0;
    }

    (:test)
    function trioConeBecomesEnvelope(logger as Logger) as Boolean {
        HistoryStore.updateFromMessage([first({ "forecastDate" => 1700000300000l,
            "forecastLow" => [118, 120], "forecastHigh" => [122, 140] })]);
        var lo = Application.Storage.getValue("predictedMin") as Array;
        var hi = Application.Storage.getValue("predictedMax") as Array;
        return size("predicted") == 0 && lo.size() == 2 && hi[1][1] == 140 && lo[1][0] == 1700000600;
    }

    (:test)
    function pairFormatWins(logger as Logger) as Boolean {
        HistoryStore.updateFromMessage([first({ "predicted" => [[1700000600000l, 150]],
            "forecastDate" => 1700000300000l, "forecastLow" => [1, 2], "forecastHigh" => [3, 4] })]);
        var p = Application.Storage.getValue("predicted") as Array;
        return p.size() == 1 && p[0][1] == 150 && size("predictedMin") == 0;
    }

    (:test)
    function absentForecastClears(logger as Logger) as Boolean {
        HistoryStore.updateFromMessage([first({ "forecastDate" => 1700000300000l,
            "forecastLow" => [118, 120], "forecastHigh" => [122, 140] })]);
        HistoryStore.updateFromMessage([first({})]);
        return size("predicted") == 0 && size("predictedMin") == 0 && size("predictedMax") == 0;
    }

    (:test)
    function capsAndAlignsLengths(logger as Logger) as Boolean {
        var lo = []; var hi = [];
        for (var i = 0; i < 48; i++) { lo.add(100 + i); hi.add(110 + i); }
        hi = hi.slice(0, 30);
        HistoryStore.updateFromMessage([first({ "forecastDate" => 1700000300000l,
            "forecastLow" => lo, "forecastHigh" => hi })]);
        return size("predictedMin") == 24 && size("predictedMax") == 24;
    }

    (:test)
    function malformedIgnored(logger as Logger) as Boolean {
        HistoryStore.updateFromMessage([first({ "forecastDate" => "x",
            "forecastLow" => [1], "forecastHigh" => [1] })]);
        var ok1 = size("predicted") == 0 && size("predictedMin") == 0;
        HistoryStore.updateFromMessage([first({ "forecastDate" => 1700000300000l,
            "forecastLow" => [120, null, 130], "forecastHigh" => [125, 126, 135] })]);
        var lo = Application.Storage.getValue("predictedMin") as Array;
        return ok1 && lo.size() == 2 && lo[1][0] == 1700000900;
    }
}
