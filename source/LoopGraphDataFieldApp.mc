//**********************************************************************
// DESCRIPTION : Application for the Loop Graph datafield: shows current
//               glucose plus a multi-hour graph, fed over BLE by a Loop
//               (or Trio) phone app speaking the Trio watch-state format.
// AUTHORS : Fork of the Trio Datafield by Ivan Valkou / Pierre Lagarde;
//           upstream repository by Robert Günther (mountrcg)
//           (https://github.com/ivalkou, https://github.com/avouspierre).
// COPYRIGHT : (c) 2023 ivalkou / Lagarde; modifications (c) 2026
//
import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;
import Toybox.Background;
import Toybox.Time;
import Toybox.System;
import Toybox.Communications;
import Toybox.Graphics;

(:background)
class LoopGraphDataFieldApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state as Dictionary?) as Void {
        if (Toybox.System has :ServiceDelegate) {
            Background.registerForTemporalEvent(new Time.Duration(5 * 60));
            if (Background has :registerForPhoneAppMessageEvent) {
                Background.registerForPhoneAppMessageEvent();
                System.println("LoopGraph: phone message events registered");
            } else {
                System.println("LoopGraph: registerForPhoneAppMessageEvent not available");
            }
        } else {
            System.println("LoopGraph: background not available on this device");
        }
    }

    function onBackgroundData(data) {
        // Boolean = result of the temporal-event "status" transmit
        if (data instanceof Lang.Boolean) {
            if (data == true) {
                Background.deleteTemporalEvent();
                Background.registerForTemporalEvent(new Time.Duration(5 * 60));
            }
            return;
        }

        if (data instanceof Number || data == null) {
            System.println("LoopGraph: unexpected background data");
        } else {
            // Legacy path (devices without registerForPhoneAppMessageEvent):
            // the delegate exits with the raw message payload.
            HistoryStore.updateFromMessage(data);
            Background.registerForTemporalEvent(new Time.Duration(5 * 60));
        }
    }

    function onStop(state as Dictionary?) as Void {
        Background.deleteTemporalEvent();
    }

    function getInitialView() as [Views] or [Views, InputDelegates] {
        return [ new LoopGraphDataFieldView() ] as [Views];
    }

    function getServiceDelegate() {
        return [new LoopGraphBGServiceDelegate()];
    }
}

function getApp() as LoopGraphDataFieldApp {
    return Application.getApp() as LoopGraphDataFieldApp;
}
