//**********************************************************************
// DESCRIPTION : Datafield view: current glucose with trend arrow, IOB and
//               COB, plus a multi-hour glucose graph (history dots, optional
//               forecast line, optional min/max forecast cone) drawn from the
//               storage buffers. Drawn directly (no XML layout) so the graph
//               can use whatever field area the device gives us.
//
//               STACK DISCIPLINE: datafield call stacks are tiny and count
//               local-variable slots, not just frames. Shared graph geometry
//               lives in instance members, rendering is split into small
//               sequential methods whose frames pop before the next starts,
//               and helper chains stay at most one call deep.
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

    // Graph window (2 h of history + 1 h of forecast) and thresholds
    // (mg/dL; converted for display only)
    private const PAST_WINDOW_SEC = 2 * 3600;
    private const FUTURE_WINDOW_SEC = 3600;
    private const LOW_THRESHOLD = 70;
    private const HIGH_THRESHOLD = 180;

    // Graph state shared between the rendering stages (members, not locals,
    // to keep stack frames small)
    hidden var mGx = 0;
    hidden var mGy = 0;
    hidden var mGw = 0;
    hidden var mGh = 0;
    hidden var mNow = 0;
    hidden var mStartSec = 0;
    hidden var mTotalSec = 1;
    hidden var mMinVal = 0;
    hidden var mRange = 1;
    hidden var mAnchorX = -1;
    hidden var mAnchorY = -1;
    hidden var mFgColor = Graphics.COLOR_BLACK;
    hidden var mDark = false;
    hidden var mPoints = [] as Lang.Array<Lang.Array<Lang.Number> >;
    hidden var mPredicted = [] as Lang.Array<Lang.Array<Lang.Number> >;
    hidden var mPredMin = [] as Lang.Array<Lang.Array<Lang.Number> >;
    hidden var mPredMax = [] as Lang.Array<Lang.Array<Lang.Number> >;

    // Unit suffixes from string resources (localizable), cached once
    hidden var mUnitInsulin = "U";
    hidden var mUnitGrams = "g";
    hidden var mUnitMinutes = "m";

    function initialize() {
        DataField.initialize();
        mUnitInsulin = WatchUi.loadResource(Rez.Strings.unitInsulin);
        mUnitGrams = WatchUi.loadResource(Rez.Strings.unitGrams);
        mUnitMinutes = WatchUi.loadResource(Rez.Strings.unitMinutes);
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

        var loopColor = getLoopColor(getMinutes(status));
        var themeIsDark = (getBackgroundColor() == Graphics.COLOR_BLACK);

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
        // "Tall" is relative to the device screen (>= 1/3 of its height).
        var tallField = (height * 3 >= System.getDeviceSettings().screenHeight);
        // Round screens clip field edges; inset drawn content only on the
        // sides the system reports as obscured (a mid-screen strip is only
        // clipped left/right, so it keeps its full height).
        var flags = DataField.getObscurityFlags();
        var insetX = 2;
        var insetTop = 2;
        var insetBottom = 2;
        if ((flags & (OBSCURE_LEFT | OBSCURE_RIGHT)) != 0) {
            insetX = width / 10;
        }
        if ((flags & OBSCURE_TOP) != 0) {
            insetTop = (width / 10 < height / 4) ? width / 10 : height / 4;
        }
        if ((flags & OBSCURE_BOTTOM) != 0) {
            insetBottom = (width / 10 < height / 4) ? width / 10 : height / 4;
        }
        if (!tallField && (width * 4 >= System.getDeviceSettings().screenWidth * 3)) {
            if (drawGraph(dc, status, insetX, insetTop, width - 2 * insetX, height - insetTop - insetBottom, fgColor, themeIsDark)) {
                return;
            }
            // No data to plot yet: fall through to the text layout.
        }

        // Header layout: measure heights here (needed to place the graph),
        // render in a separate frame that pops before drawGraph runs.
        var row1Height = dc.getFontHeight(tallField ? Graphics.FONT_NUMBER_MILD : Graphics.FONT_SYSTEM_LARGE);
        var row2Height = tallField ? dc.getFontHeight(Graphics.FONT_SYSTEM_LARGE) : 0;
        var headerHeight = row1Height + row2Height;

        var showGraph = tallField && ((height - headerHeight - 6) >= 50);
        var headerY = showGraph ? 0 : (height - headerHeight) / 2;

        var alertBackground = (loopColor == Graphics.COLOR_RED) || (loopColor == Graphics.COLOR_YELLOW);
        drawHeader(dc, status, width, headerY, row1Height, tallField, fgColor, themeIsDark, alertBackground);

        if (showGraph) {
            var graphTop = headerY + headerHeight + 4;
            drawGraph(dc, status, insetX, graphTop, width - 2 * insetX, height - graphTop - insetBottom, fgColor, themeIsDark);
        }
    }

    // ---- Header: BG + arrow + delta centered as one unit; IOB/COB on their
    // own row (tall fields) or at the row edges (wider single-row fields) ----
    hidden function drawHeader(dc as Dc, status, width as Number, headerY as Number, row1Height as Number, tallField as Boolean, fgColor as Number, themeIsDark as Boolean, alertBackground as Boolean) as Void {
        var bgFont = tallField ? Graphics.FONT_NUMBER_MILD : Graphics.FONT_SYSTEM_LARGE;
        var sideFont = tallField ? Graphics.FONT_SYSTEM_LARGE : Graphics.FONT_SYSTEM_SMALL;
        var deltaFont = tallField ? Graphics.FONT_SYSTEM_LARGE : Graphics.FONT_SYSTEM_SMALL;
        var sideInset = width * 5 / 100 + 4;
        var row1CenterY = headerY + row1Height / 2;

        var iobString = getIOBText(status) + mUnitInsulin;
        var cobString = getCOBText(status) + mUnitGrams;
        var showSides = tallField || (width >= 170);

        // Row 1 lives between these bounds: the full width in tall fields,
        // or the space the side labels leave free in single-row fields.
        var leftBound = 2;
        var rightBound = width - 2;
        if (showSides && !tallField) {
            leftBound = sideInset + dc.getTextWidthInPixels(iobString, sideFont) + 4;
            rightBound = width - sideInset - dc.getTextWidthInPixels(cobString, sideFont) - 4;
        }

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
        // would overflow, drop it only as a last resort.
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

        if (showSides) {
            var sideY;
            if (tallField) {
                sideY = headerY + row1Height;
            } else {
                sideY = row1CenterY - dc.getFontHeight(sideFont) / 2;
            }

            var sideColor = fgColor;
            if (!alertBackground) {
                sideColor = themeIsDark ? Graphics.COLOR_BLUE : Graphics.COLOR_DK_BLUE;
            }
            dc.setColor(sideColor, Graphics.COLOR_TRANSPARENT);
            dc.drawText(sideInset, sideY, sideFont, iobString, Graphics.TEXT_JUSTIFY_LEFT);

            // Green to match Loop's carb chart color
            if (!alertBackground) {
                sideColor = themeIsDark ? Graphics.COLOR_GREEN : Graphics.COLOR_DK_GREEN;
            }
            dc.setColor(sideColor, Graphics.COLOR_TRANSPARENT);
            dc.drawText(width - sideInset, sideY, sideFont, cobString, Graphics.TEXT_JUSTIFY_RIGHT);
        }
    }

    // ---- Graph orchestrator: loads data into members, computes the scale,
    // then runs the rendering stages sequentially (each in its own small
    // frame). Returns false (drawing nothing) when there is too little data.
    function drawGraph(dc as Dc, status, x as Number, y as Number, w as Number, h as Number, fgColor as Number, themeIsDark as Boolean) as Boolean {
        mGx = x;
        mGy = y;
        mGw = w;
        mGh = h;
        mFgColor = fgColor;
        mDark = themeIsDark;
        mNow = Time.now().value();
        mStartSec = mNow - PAST_WINDOW_SEC;

        loadPastPoints();
        if (mPoints.size() < 2) {
            return false;
        }

        mPredicted = loadFuturePairs("predicted");
        mPredMin = loadFuturePairs("predictedMin");
        mPredMax = loadFuturePairs("predictedMax");
        // Only use the envelope when both bounds are present
        if (mPredMin.size() < 2 || mPredMax.size() < 2) {
            mPredMin = [] as Lang.Array<Lang.Array<Lang.Number> >;
            mPredMax = [] as Lang.Array<Lang.Array<Lang.Number> >;
        }

        // Senders without forecast data get the full width for history
        // instead of an empty future pane.
        var hasForecast = (mPredicted.size() > 0) || (mPredMax.size() > 0);
        mTotalSec = PAST_WINDOW_SEC + (hasForecast ? FUTURE_WINDOW_SEC : 0);

        computeScale();
        computeAnchor();

        drawCone(dc);
        drawTicksAndThresholds(dc, hasForecast);
        drawDots(dc);
        drawForecastDashes(dc);
        drawAxisLabels(dc, status);
        return true;
    }

    // Vertical scale over history, forecasts, and thresholds, with padding
    hidden function computeScale() as Void {
        var minVal = LOW_THRESHOLD;
        var maxVal = HIGH_THRESHOLD;
        var series = [mPoints, mPredicted, mPredMin, mPredMax];
        for (var f = 0; f < series.size(); f++) {
            var entries = series[f];
            for (var i = 0; i < entries.size(); i++) {
                var value = entries[i][1] as Number;
                if (value < minVal) { minVal = value; }
                if (value > maxVal) { maxVal = value; }
            }
        }
        minVal -= 10;
        maxVal += 10;
        if (minVal < 39) { minVal = 39; }
        mMinVal = minVal;
        mRange = maxVal - minVal;
        if (mRange < 1) { mRange = 1; }
    }

    // Forecasts are anchored to the newest actual reading when it is recent
    hidden function computeAnchor() as Void {
        mAnchorX = -1;
        mAnchorY = -1;
        var newest = mPoints[0];
        if (mNow - (newest[0] as Number) <= 900) {
            mAnchorX = mGx + (((newest[0] as Number) - mStartSec) * mGw) / mTotalSec;
            mAnchorY = mGy + mGh - ((((newest[1] as Number) - mMinVal) * mGh) / mRange);
        }
    }

    // Cone of uncertainty: filled band between the min/max forecast envelope,
    // drawn first so everything else sits on top (most Garmin displays have
    // no alpha blending, so a pale solid underneath stands in for
    // translucency).
    hidden function drawCone(dc as Dc) as Void {
        if (mPredMax.size() < 2) {
            return;
        }
        var band = [] as Lang.Array<[Lang.Numeric, Lang.Numeric]>;
        if (mAnchorX >= 0) {
            band.add([mAnchorX, mAnchorY]);
        }
        for (var i = 0; i < mPredMax.size(); i++) {
            band.add([
                mGx + (((mPredMax[i][0] as Number) - mStartSec) * mGw) / mTotalSec,
                mGy + mGh - ((((mPredMax[i][1] as Number) - mMinVal) * mGh) / mRange)
            ]);
        }
        for (var i = mPredMin.size() - 1; i >= 0; i--) {
            band.add([
                mGx + (((mPredMin[i][0] as Number) - mStartSec) * mGw) / mTotalSec,
                mGy + mGh - ((((mPredMin[i][1] as Number) - mMinVal) * mGh) / mRange)
            ]);
        }
        // Pale blue on light themes, deep blue on dark; quantizes to a
        // reasonable neighbor on limited palettes.
        dc.setColor(mDark ? 0x000055 : 0xAAAAFF, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(band);
    }

    hidden function drawTicksAndThresholds(dc as Dc, hasForecast as Boolean) as Void {
        // Hour tick marks across past (and future when a forecast is shown)
        dc.setPenWidth(1);
        dc.setColor(mDark ? Graphics.COLOR_DK_GRAY : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        var tick = mStartSec + (3600 - (mStartSec % 3600));
        var endSec = mStartSec + mTotalSec;
        while (tick < endSec) {
            var tickX = mGx + ((tick - mStartSec) * mGw) / mTotalSec;
            dc.drawLine(tickX, mGy, tickX, mGy + mGh);
            tick += 3600;
        }

        // Threshold lines
        var lineY = mGy + mGh - (((HIGH_THRESHOLD - mMinVal) * mGh) / mRange);
        dc.setColor(mDark ? Graphics.COLOR_YELLOW : Graphics.COLOR_ORANGE, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(mGx, lineY, mGx + mGw, lineY);
        lineY = mGy + mGh - (((LOW_THRESHOLD - mMinVal) * mGh) / mRange);
        dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(mGx, lineY, mGx + mGw, lineY);
    }

    // Past data: big dots only (no connecting lines), colored by range.
    // Consecutive 5-minute points nearly touch, reading as a bold trace.
    hidden function drawDots(dc as Dc) as Void {
        var radius = (mGw > 300) ? 5 : 4;
        for (var i = mPoints.size() - 1; i >= 0; i--) {
            var value = mPoints[i][1] as Number;
            var px = mGx + (((mPoints[i][0] as Number) - mStartSec) * mGw) / mTotalSec;
            var py = mGy + mGh - (((value - mMinVal) * mGh) / mRange);

            var pointColor = mFgColor;
            if (value < LOW_THRESHOLD) {
                pointColor = Graphics.COLOR_RED;
            } else if (value > HIGH_THRESHOLD) {
                pointColor = mDark ? Graphics.COLOR_YELLOW : Graphics.COLOR_ORANGE;
            }
            dc.setColor(pointColor, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(px, py, radius);
        }
    }

    // Forecast line for single-line senders (e.g. Loop): dashed, pen 2.
    // When an envelope is present, the filled cone alone represents the
    // forecast — no centerline, no edge dashes.
    hidden function drawForecastDashes(dc as Dc) as Void {
        if (mPredMax.size() > 1 || mPredicted.size() == 0) {
            return;
        }
        dc.setColor(mDark ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        var prevX = mAnchorX;
        var prevY = mAnchorY;
        for (var i = 0; i < mPredicted.size(); i++) {
            var px = mGx + (((mPredicted[i][0] as Number) - mStartSec) * mGw) / mTotalSec;
            var py = mGy + mGh - ((((mPredicted[i][1] as Number) - mMinVal) * mGh) / mRange);
            if (prevX >= 0) {
                drawDashedLine(dc, prevX, prevY, px, py);
            }
            prevX = px;
            prevY = py;
        }
        dc.setPenWidth(1);
    }

    // Axis labels drawn last so nothing obscures them, converted to display
    // units. Placement adapts to the pane height: max at top / min at bottom
    // when both fit without overlapping; a single "min-max" range line when
    // only one row fits; nothing when the pane is shorter than the font.
    hidden function drawAxisLabels(dc as Dc, status) as Void {
        var labelFont = Graphics.FONT_SYSTEM_TINY;
        var labelHeight = dc.getFontHeight(labelFont);
        if (mGh < labelHeight) {
            return;
        }
        dc.setColor(mDark ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        // Font heights include line leading, so two rows fit visually a
        // little below 2x the reported height — prefer the stacked labels
        // (they land on the scale extremes) whenever the glyphs won't collide.
        if (mGh >= 2 * labelHeight - 6) {
            dc.drawText(mGx + 1, mGy, labelFont, formatGlucose(mMinVal + mRange, status), Graphics.TEXT_JUSTIFY_LEFT);
            dc.drawText(mGx + 1, mGy + mGh - labelHeight, labelFont, formatGlucose(mMinVal, status), Graphics.TEXT_JUSTIFY_LEFT);
        } else {
            dc.drawText(mGx + 1, mGy, labelFont, formatGlucose(mMinVal, status) + "-" + formatGlucose(mMinVal + mRange, status), Graphics.TEXT_JUSTIFY_LEFT);
        }

        // Glucose age ("4m") in the upper right: minutes since the newest
        // reading, refreshed by the once-per-second redraw — tells the rider
        // when to expect the next update. (The background color tracks loop
        // staleness separately.)
        var glucoseMinutes = getGlucoseMinutes(status);
        if (glucoseMinutes >= 0) {
            dc.drawText(mGx + mGw - 1, mGy, labelFont, glucoseMinutes.format("%d") + mUnitMinutes, Graphics.TEXT_JUSTIFY_RIGHT);
        }
    }

    // Visible past points (history buffer is newest-first) into mPoints
    hidden function loadPastPoints() as Void {
        mPoints = [] as Lang.Array<Lang.Array<Lang.Number> >;
        var history = Application.Storage.getValue("history");
        if (!(history instanceof Lang.Array)) {
            return;
        }
        for (var i = 0; i < history.size(); i++) {
            var entry = history[i];
            if (!(entry instanceof Lang.Array) || entry.size() < 2) {
                continue;
            }
            var ts = entry[0] as Number;
            if (ts < mStartSec || ts > mNow + 60) {
                continue;
            }
            mPoints.add(entry);
        }
    }

    // A forecast series from Storage filtered to the future window, as
    // [[seconds, mg/dL], ...] ascending. Timestamps are authoritative; no
    // sampling interval is assumed.
    hidden function loadFuturePairs(key as String) as Lang.Array<Lang.Array<Lang.Number> > {
        var out = [] as Lang.Array<Lang.Array<Lang.Number> >;
        var stored = Application.Storage.getValue(key);
        if (!(stored instanceof Lang.Array)) {
            return out;
        }
        for (var i = 0; i < stored.size(); i++) {
            var entry = stored[i];
            if (!(entry instanceof Lang.Array) || entry.size() < 2) {
                continue;
            }
            var ts = entry[0] as Number;
            if (ts <= mNow || ts > mNow + FUTURE_WINDOW_SEC) {
                continue;
            }
            out.add(entry);
        }
        return out;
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

    // ---- Text helpers (self-contained: no nested helper calls) ----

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
            return Math.round(value).toNumber().format("%d");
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
                    text = Math.round(converted).toNumber().format("%d");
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
                return Math.round(cob).toNumber().format("%d");
            }
        }
        return "--";
    }

    // Minutes since the newest glucose reading (-1 when unknown)
    function getGlucoseMinutes(status) as Number {
        if (status instanceof Dictionary) {
            var glucoseDate = status["glucoseDate"];
            if (glucoseDate == null) {
                return -1;
            }
            if (!(glucoseDate instanceof Number || glucoseDate instanceof Long)) {
                return -1;
            }
            var deltaSeconds = Time.now().value() - (glucoseDate.toLong() / 1000);
            if (deltaSeconds <= 0) {
                return 0;
            }
            return (deltaSeconds / 60).toNumber();
        }
        return -1;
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
