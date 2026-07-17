//**********************************************************************
// DESCRIPTION : Datafield view: current glucose with trend arrow, IOB and
//               COB, plus a multi-hour glucose graph drawn from the history
//               buffer. Drawn directly (no XML layout) so the graph can use
//               whatever field area the Edge gives us.
// AUTHORS : Fork of the Trio Datafield by Ivan Valkou / Pierre Lagarde;
//           upstream repository by Robert Günther (mountrcg)
//           (https://github.com/ivalkou, https://github.com/avouspierre);
//           graph rendering added for Loop Graph.
// COPYRIGHT : (c) 2023 ivalkou / Lagarde; modifications (c) 2026
//

import Toybox.Activity;
import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

class LoopGraphDataFieldView extends WatchUi.DataField {

    // Graph window (2 h of history + 1 h of prediction) and thresholds
    // (mg/dL; converted for display only)
    private const PAST_WINDOW_SEC = 2 * 3600;
    private const FUTURE_WINDOW_SEC = 3600;
    private const LOW_THRESHOLD = 70;
    private const HIGH_THRESHOLD = 180;

    function initialize() {
        DataField.initialize();
    }

    function compute(info) {
    }

    function onUpdate(dc as Dc) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();

        var status = Application.Storage.getValue("status");
        if (!(status instanceof Lang.Dictionary)) {
            status = null;
        }

        var minutes = getMinutes(status);
        var loopColor = getLoopColor(minutes);
        var themeIsDark = (getBackgroundColor() == Graphics.COLOR_BLACK);
        var alertBackground = (loopColor == Graphics.COLOR_RED) || (loopColor == Graphics.COLOR_YELLOW);

        var fgColor;
        if (loopColor == Graphics.COLOR_RED) {
            fgColor = Graphics.COLOR_WHITE;
        } else if (loopColor == Graphics.COLOR_YELLOW) {
            fgColor = Graphics.COLOR_BLACK;
        } else if (themeIsDark) {
            fgColor = Graphics.COLOR_WHITE;
        } else {
            fgColor = Graphics.COLOR_BLACK;
        }

        dc.setColor(fgColor, loopColor);
        dc.clear();

        // ---- Field mode (deterministic, no configuration) ----
        //  - Tall fields (double height or more): header text + graph
        //  - Short, screen-wide fields: graph only
        //  - Short, narrower fields: text only
        // A user can combine a graph-only field with a text-only field.
        // "Tall" is relative to the device screen (>= 1/3 of its height):
        // single-height Edge fields run ~1/5 or less, double-height ~2/5.
        var deviceSettings = System.getDeviceSettings();
        var screenWidth = deviceSettings.screenWidth;
        var tallField = (height * 3 >= deviceSettings.screenHeight);
        // Round screens clip field corners; inset drawn content when the
        // system reports the field as obscured.
        var inset = 2;
        if (DataField.getObscurityFlags() != 0) {
            inset = width / 10;
        }
        if (!tallField && (width * 4 >= screenWidth * 3)) {
            if (drawGraph(dc, status, inset, inset, width - 2 * inset, height - 2 * inset, fgColor, themeIsDark)) {
                return;
            }
            // No data to plot yet: fall through to the text layout.
        }

        // Adaptive sizing: tall fields get a huge numeric glucose font and a
        // second header row for IOB/COB; shorter fields use one row.
        var bgFont = tallField ? Graphics.FONT_NUMBER_MILD : Graphics.FONT_SYSTEM_LARGE;
        var sideFont = tallField ? Graphics.FONT_SYSTEM_LARGE : Graphics.FONT_SYSTEM_SMALL;
        var deltaFont = tallField ? Graphics.FONT_SYSTEM_LARGE : Graphics.FONT_SYSTEM_SMALL;
        var sideInset = width * 5 / 100 + 4;

        var row1Height = dc.getFontHeight(bgFont);
        var row2Height = tallField ? dc.getFontHeight(sideFont) : 0;
        var headerHeight = row1Height + row2Height;

        var showGraph = tallField && ((height - headerHeight - 6) >= 50);
        var headerY;
        if (showGraph) {
            headerY = 0;
        } else {
            headerY = (height - headerHeight) / 2;
        }
        var row1CenterY = headerY + row1Height / 2;

        var iobString = getIOBText(status) + "U";
        var cobString = getCOBText(status) + "g";
        var showSides = tallField || (width >= 170);

        // Row 1 lives between these bounds: the full width in tall fields
        // (IOB/COB get their own row), or the space the side labels leave
        // free in single-row fields.
        var leftBound = 2;
        var rightBound = width - 2;
        if (showSides && !tallField) {
            leftBound = sideInset + dc.getTextWidthInPixels(iobString, sideFont) + 4;
            rightBound = width - sideInset - dc.getTextWidthInPixels(cobString, sideFont) - 4;
        }

        // ---- Row 1: BG + arrow + delta, centered as one unit ----
        var bgString = getGlucoseText(status);
        var bgWidth = dc.getTextWidthInPixels(bgString, bgFont);
        var gap = width * 2 / 100 + 2;

        var arrow = themeIsDark ? getDirection(status) : getDirectionBlack(status);
        var arrowWidth = (arrow != null) ? arrow.getWidth() : 0;

        var groupWidth = bgWidth;
        if (arrow != null) {
            groupWidth += gap + arrowWidth;
        }

        // Watch fonts are large relative to their fields: if even BG+arrow
        // cannot fit between the side labels, drop the sides and give the
        // centered group the full width.
        if (showSides && !tallField && groupWidth > (rightBound - leftBound)) {
            showSides = false;
            leftBound = 2;
            rightBound = width - 2;
        }

        // Delta: prefer the full-size font, step down one size if the group
        // would overflow (narrow quarter-width fields), drop it only as a
        // last resort.
        var deltaString = getDeltaText(status);
        if (deltaString != null) {
            var deltaWidth = dc.getTextWidthInPixels(deltaString, deltaFont);
            if (groupWidth + gap + deltaWidth > (rightBound - leftBound)) {
                deltaFont = tallField ? Graphics.FONT_SYSTEM_MEDIUM : Graphics.FONT_SYSTEM_TINY;
                deltaWidth = dc.getTextWidthInPixels(deltaString, deltaFont);
            }
            if (groupWidth + gap + deltaWidth <= (rightBound - leftBound)) {
                groupWidth += gap + deltaWidth;
            } else {
                deltaString = null;
            }
        }

        var groupX = leftBound + ((rightBound - leftBound) - groupWidth) / 2;
        if (groupX < leftBound) {
            groupX = leftBound;
        }

        dc.setColor(fgColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(groupX, headerY, bgFont, bgString, Graphics.TEXT_JUSTIFY_LEFT);
        groupX += bgWidth;

        if (arrow != null) {
            groupX += gap;
            dc.drawBitmap(groupX, row1CenterY - arrow.getHeight() / 2, arrow);
            groupX += arrowWidth;
        }

        if (deltaString != null) {
            groupX += gap;
            dc.drawText(groupX, row1CenterY - dc.getFontHeight(deltaFont) / 2, deltaFont, deltaString, Graphics.TEXT_JUSTIFY_LEFT);
        }

        // ---- IOB and COB ----
        // Tall fields: their own row under the glucose value. Shorter fields:
        // at the edges of row 1, only when wide enough not to collide.
        if (showSides) {
            var sideY;
            if (tallField) {
                sideY = headerY + row1Height;
            } else {
                sideY = row1CenterY - dc.getFontHeight(sideFont) / 2;
            }

            var iobColor = fgColor;
            if (!alertBackground) {
                iobColor = themeIsDark ? Graphics.COLOR_BLUE : Graphics.COLOR_DK_BLUE;
            }
            dc.setColor(iobColor, Graphics.COLOR_TRANSPARENT);
            dc.drawText(sideInset, sideY, sideFont, iobString, Graphics.TEXT_JUSTIFY_LEFT);

            // Green to match Loop's carb chart color
            var cobColor = fgColor;
            if (!alertBackground) {
                cobColor = themeIsDark ? Graphics.COLOR_GREEN : Graphics.COLOR_DK_GREEN;
            }
            dc.setColor(cobColor, Graphics.COLOR_TRANSPARENT);
            dc.drawText(width - sideInset, sideY, sideFont, cobString, Graphics.TEXT_JUSTIFY_RIGHT);
        }

        // ---- Graph ----
        if (showGraph) {
            var graphTop = headerY + headerHeight + 4;
            drawGraph(dc, status, inset, graphTop, width - 2 * inset, height - graphTop - inset, fgColor, themeIsDark);
        }
    }

    // Draws the graph and returns true; returns false (drawing nothing) when
    // there is not enough data to plot.
    function drawGraph(dc as Dc, status, x as Number, y as Number, w as Number, h as Number, fgColor as Number, themeIsDark as Boolean) as Boolean {
        var history = Application.Storage.getValue("history");
        if (!(history instanceof Lang.Array)) {
            history = [];
        }
        var predictedStore = Application.Storage.getValue("predicted");
        if (!(predictedStore instanceof Lang.Array)) {
            predictedStore = [];
        }

        var now = Time.now().value();
        var startSec = now - PAST_WINDOW_SEC;

        // Collect visible past points (history is newest-first)
        var points = [] as Lang.Array<Lang.Array<Lang.Number> >;
        var minVal = LOW_THRESHOLD;
        var maxVal = HIGH_THRESHOLD;
        for (var i = 0; i < history.size(); i++) {
            var entry = history[i];
            if (!(entry instanceof Lang.Array) || entry.size() < 2) {
                continue;
            }
            var ts = entry[0] as Number;
            var value = entry[1] as Number;
            if (ts < startSec || ts > now + 60) {
                continue;
            }
            points.add(entry);
            if (value < minVal) { minVal = value; }
            if (value > maxVal) { maxVal = value; }
        }

        // Collect prediction points inside the future window (ascending).
        // Timestamps are used as-is; no sampling interval is assumed.
        var predicted = [] as Lang.Array<Lang.Array<Lang.Number> >;
        for (var i = 0; i < predictedStore.size(); i++) {
            var entry = predictedStore[i];
            if (!(entry instanceof Lang.Array) || entry.size() < 2) {
                continue;
            }
            var ts = entry[0] as Number;
            var value = entry[1] as Number;
            if (ts <= now || ts > now + FUTURE_WINDOW_SEC) {
                continue;
            }
            predicted.add(entry);
            if (value < minVal) { minVal = value; }
            if (value > maxVal) { maxVal = value; }
        }

        if (points.size() < 2) {
            return false;
        }

        // Senders that predate the "predicted" extension (e.g. stock Trio)
        // send no prediction: give history the full width instead of leaving
        // an empty future pane.
        var futureSec = (predicted.size() > 0) ? FUTURE_WINDOW_SEC : 0;
        var totalSec = PAST_WINDOW_SEC + futureSec;

        minVal -= 10;
        maxVal += 10;
        if (minVal < 39) { minVal = 39; }
        var range = maxVal - minVal;
        if (range < 1) { range = 1; }

        var highColor = themeIsDark ? Graphics.COLOR_YELLOW : Graphics.COLOR_ORANGE;
        var lowColor = Graphics.COLOR_RED;
        var mutedColor = themeIsDark ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_DK_GRAY;

        // Hour tick marks across past and future
        dc.setPenWidth(1);
        dc.setColor(themeIsDark ? Graphics.COLOR_DK_GRAY : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        var tick = startSec + (3600 - (startSec % 3600));
        while (tick < now + futureSec) {
            var tickX = x + ((tick - startSec) * w) / totalSec;
            dc.drawLine(tickX, y, tickX, y + h);
            tick += 3600;
        }

        // Threshold lines
        var highY = y + h - (((HIGH_THRESHOLD - minVal) * h) / range);
        var lowY = y + h - (((LOW_THRESHOLD - minVal) * h) / range);
        dc.setColor(highColor, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, highY, x + w, highY);
        dc.setColor(lowColor, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, lowY, x + w, lowY);

        // Past data: big dots only (no connecting lines), colored by range.
        // Consecutive 5-minute points nearly touch, reading as a bold trace.
        var radius = (w > 300) ? 5 : 4;
        for (var i = points.size() - 1; i >= 0; i--) {
            var ts = points[i][0] as Number;
            var value = points[i][1] as Number;
            var px = x + ((ts - startSec) * w) / totalSec;
            var py = y + h - (((value - minVal) * h) / range);

            var pointColor = fgColor;
            if (value < LOW_THRESHOLD) {
                pointColor = lowColor;
            } else if (value > HIGH_THRESHOLD) {
                pointColor = highColor;
            }
            dc.setColor(pointColor, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(px, py, radius);
        }

        // Prediction: dashed line right of the "now" marker, anchored to the
        // newest actual reading when it is recent.
        if (predicted.size() > 0) {
            dc.setPenWidth(2);
            dc.setColor(mutedColor, Graphics.COLOR_TRANSPARENT);

            var prevX = -1;
            var prevY = -1;
            var newest = points[0];
            if (now - (newest[0] as Number) <= 900) {
                prevX = x + (((newest[0] as Number) - startSec) * w) / totalSec;
                prevY = y + h - ((((newest[1] as Number) - minVal) * h) / range);
            }

            for (var i = 0; i < predicted.size(); i++) {
                var ts = predicted[i][0] as Number;
                var value = predicted[i][1] as Number;
                var px = x + ((ts - startSec) * w) / totalSec;
                var py = y + h - (((value - minVal) * h) / range);
                if (prevX >= 0) {
                    drawDashedLine(dc, prevX, prevY, px, py);
                }
                prevX = px;
                prevY = py;
            }
            dc.setPenWidth(1);
        }

        // Axis labels (top = max, bottom = min) drawn last so the dots never
        // obscure them, converted to display units.
        var labelFont = Graphics.FONT_SYSTEM_TINY;
        dc.setColor(themeIsDark ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + 1, y, labelFont, formatGlucose(maxVal, status), Graphics.TEXT_JUSTIFY_LEFT);
        dc.drawText(x + 1, y + h - dc.getFontHeight(labelFont), labelFont, formatGlucose(minVal, status), Graphics.TEXT_JUSTIFY_LEFT);

        return true;
    }

    // Draws a dashed line using the current pen color and width.
    hidden function drawDashedLine(dc as Dc, x1 as Number, y1 as Number, x2 as Number, y2 as Number) as Void {
        var dx = (x2 - x1).toFloat();
        var dy = (y2 - y1).toFloat();
        var dist = Math.sqrt(dx * dx + dy * dy);
        if (dist < 1) {
            return;
        }
        var dashLen = 5.0;
        var gapLen = 4.0;
        var pos = 0.0;
        while (pos < dist) {
            var dashEnd = pos + dashLen;
            if (dashEnd > dist) {
                dashEnd = dist.toFloat();
            }
            var t0 = pos / dist;
            var t1 = dashEnd / dist;
            dc.drawLine(x1 + dx * t0, y1 + dy * t0, x1 + dx * t1, y1 + dy * t1);
            pos += dashLen + gapLen;
        }
    }

    // ---- Helpers ported from the Trio datafield ----

    function isMMOL(status) as Boolean {
        if (status instanceof Dictionary) {
            var unitsHint = status["units_hint"];
            return (unitsHint != null && unitsHint.equals("mmol"));
        }
        return false;
    }

    function convertGlucoseValue(value, status) as Float {
        var mmol = false;
        if (status instanceof Dictionary) {
            var unitsHint = status["units_hint"];
            mmol = (unitsHint != null && unitsHint.equals("mmol"));
        }
        if (value instanceof Number || value instanceof Float || value instanceof Double) {
            if (mmol) {
                return value * 0.05556;
            }
            return value.toFloat();
        }
        return 0.0;
    }

    // Self-contained (no nested helper calls): datafield call stacks are
    // shallow and this is called from inside drawGraph.
    function formatGlucose(value, status) as String {
        var mmol = false;
        if (status instanceof Dictionary) {
            var unitsHint = status["units_hint"];
            mmol = (unitsHint != null && unitsHint.equals("mmol"));
        }
        if (value instanceof Number || value instanceof Float || value instanceof Double) {
            if (mmol) {
                return (value * 0.05556).format("%2.1f");
            }
            return value.toNumber().format("%d");
        }
        return "--";
    }

    function getGlucoseText(status) as String {
        if (status instanceof Dictionary) {
            var glucose = status["sgv"];
            if (glucose instanceof Number || glucose instanceof Float || glucose instanceof Double) {
                return formatGlucose(glucose, status);
            }
        }
        return "---";
    }

    function getDeltaText(status) {
        if (status instanceof Dictionary) {
            var delta = status["delta"];
            if (delta instanceof Number || delta instanceof Float || delta instanceof Double) {
                var converted = convertGlucoseValue(delta, status);
                var text;
                if (isMMOL(status)) {
                    text = converted.format("%2.1f");
                } else {
                    text = converted.toNumber().format("%d");
                }
                if (converted >= 0) {
                    return "+" + text;
                }
                return text;
            }
        }
        return null;
    }

    function getIOBText(status) as String {
        if (status instanceof Dictionary) {
            var iob = status["iob"];
            if (iob instanceof Number || iob instanceof Float || iob instanceof Double) {
                return iob.format("%2.1f");
            }
        }
        return "--";
    }

    function getCOBText(status) as String {
        if (status instanceof Dictionary) {
            var cob = status["cob"];
            if (cob instanceof Number || cob instanceof Float || cob instanceof Double) {
                return cob.toNumber().format("%d");
            }
        }
        return "--";
    }

    function getMinutes(status) as Number {
        if (status instanceof Dictionary) {
            var lastLoopDate = status["date"];
            if (lastLoopDate == null) {
                return -1;
            }
            if (!(lastLoopDate instanceof Number || lastLoopDate instanceof Long)) {
                return -1;
            }
            var lastLoopSeconds = lastLoopDate.toLong() / 1000;
            var deltaSeconds = Time.now().value() - lastLoopSeconds;
            if (deltaSeconds <= 0) {
                return 0;
            }
            return (deltaSeconds / 60).toNumber();
        }
        return -1;
    }

    function getLoopColor(min as Number) as Number {
        if (min < 0) {
            return getBackgroundColor() as Number;
        } else if (min <= 7) {
            return getBackgroundColor() as Number;
        } else if (min <= 13) {
            return Graphics.COLOR_YELLOW as Number;
        } else {
            return Graphics.COLOR_RED as Number;
        }
    }

    function getDirectionBlack(status) as BitmapType {
        var bitmap = WatchUi.loadResource(Rez.Drawables.UnknownB);
        if (status instanceof Dictionary) {
            var trend = status["direction"] as String;
            if (trend == null) {
                return bitmap;
            }
            switch (trend) {
                case "Flat":
                    bitmap = WatchUi.loadResource(Rez.Drawables.FlatB);
                    break;
                case "SingleUp":
                    bitmap = WatchUi.loadResource(Rez.Drawables.SingleUpB);
                    break;
                case "SingleDown":
                    bitmap = WatchUi.loadResource(Rez.Drawables.SingleDownB);
                    break;
                case "FortyFiveUp":
                    bitmap = WatchUi.loadResource(Rez.Drawables.FortyFiveUpB);
                    break;
                case "FortyFiveDown":
                    bitmap = WatchUi.loadResource(Rez.Drawables.FortyFiveDownB);
                    break;
                case "DoubleUp":
                case "TripleUp":
                    bitmap = WatchUi.loadResource(Rez.Drawables.DoubleUpB);
                    break;
                case "DoubleDown":
                case "TripleDown":
                    bitmap = WatchUi.loadResource(Rez.Drawables.DoubleDownB);
                    break;
                default: break;
            }
        }
        return bitmap;
    }

    function getDirection(status) as BitmapType {
        var bitmap = WatchUi.loadResource(Rez.Drawables.Unknown);
        if (status instanceof Dictionary) {
            var trend = status["direction"] as String;
            if (trend == null) {
                return bitmap;
            }
            switch (trend) {
                case "Flat":
                    bitmap = WatchUi.loadResource(Rez.Drawables.Flat);
                    break;
                case "SingleUp":
                    bitmap = WatchUi.loadResource(Rez.Drawables.SingleUp);
                    break;
                case "SingleDown":
                    bitmap = WatchUi.loadResource(Rez.Drawables.SingleDown);
                    break;
                case "FortyFiveUp":
                    bitmap = WatchUi.loadResource(Rez.Drawables.FortyFiveUp);
                    break;
                case "FortyFiveDown":
                    bitmap = WatchUi.loadResource(Rez.Drawables.FortyFiveDown);
                    break;
                case "DoubleUp":
                case "TripleUp":
                    bitmap = WatchUi.loadResource(Rez.Drawables.DoubleUp);
                    break;
                case "DoubleDown":
                case "TripleDown":
                    bitmap = WatchUi.loadResource(Rez.Drawables.DoubleDown);
                    break;
                default: break;
            }
        }
        return bitmap;
    }
}
