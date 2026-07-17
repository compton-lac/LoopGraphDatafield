//**********************************************************************
// DESCRIPTION : Background service delegate: receives phone messages and
//               requests a fresh status from the phone every 5 minutes.
// AUTHORS : Fork of the Trio Datafield by Ivan Valkou / Pierre Lagarde;
//           upstream repository by Robert Günther (mountrcg)
//           (https://github.com/ivalkou, https://github.com/avouspierre).
// COPYRIGHT : (c) 2023 ivalkou / Lagarde; modifications (c) 2026
//

import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;
import Toybox.Background;
import Toybox.System;
import Toybox.Communications;

(:background)
class LoopGraphBGServiceDelegate extends System.ServiceDelegate {

    function initialize() {
        ServiceDelegate.initialize();
        // Legacy devices without the background phone-message event
        if (Background has :registerForPhoneAppMessageEvent) {
            // nothing to do; app registered for message events
        } else {
            Communications.registerForPhoneAppMessages(method(:onReceiveMessage) as Communications.PhoneMessageCallback);
            System.println("LoopGraph: legacy registerForPhoneAppMessages");
        }
    }

    function onReceiveMessage(msg) {
        Background.exit(msg.data);
    }

    function onTemporalEvent() {
        Communications.transmit("status", null, new CommsRelay(method(:onTransmitComplete)));
    }

    function onPhoneAppMessage(msg) {
        HistoryStore.updateFromMessage(msg.data);
        Background.exit(true);
    }

    function onTransmitComplete(isSuccess) {
        Background.exit(isSuccess);
    }
}
