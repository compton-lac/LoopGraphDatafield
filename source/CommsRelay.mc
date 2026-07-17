//**********************************************************************
// DESCRIPTION : Relays transmit completion callbacks.
// AUTHORS : Fork of the Trio Datafield by Ivan Valkou / Pierre Lagarde;
//           upstream repository by Robert Günther (mountrcg)
//           (https://github.com/ivalkou, https://github.com/avouspierre).
// COPYRIGHT : (c) 2023 ivalkou / Lagarde; modifications (c) 2026
//

using Toybox.Communications as Comms;
import Toybox.Background;

(:background)
class CommsRelay extends Comms.ConnectionListener {
    hidden var mCallback;

    function initialize(callback) {
        ConnectionListener.initialize();
        mCallback = callback;
    }

    function onComplete() {
        mCallback.invoke(true);
    }

    function onError() {
        mCallback.invoke(false);
    }
}
