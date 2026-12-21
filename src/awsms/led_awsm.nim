## Copyright 2026 Dean Hall See LICENSE for details
##
## The LED Awsm owns the board's LEDs: it sets them as its messages say.
##

import bsp/led
import proj/proj
import krnl_intf/[awsm, msgrouter, syscall]
import led_intf

var ledAwsm: Awsm

proc stRunning(
  self: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.forbids: [PrivilegedModeEffect].}

proc stInitializing(
    self: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.forbids: [PrivilegedModeEffect].} =
  ## Initial state: the krnl's SigSysInit runs this once at startup
  case sig
  of SigSysInit:
    initLed(Led2Blue)
    initLed(Led1Green)
    returnTransitioned(self, stRunning)
  else:
    returnSuper(self, top)

proc stRunning(
    self: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.forbids: [PrivilegedModeEffect].} =
  case sig
  of SigSysMsgRcvd:
    let msg = takeMsg(val)
    case msg[LedMsg].kind
    of SetLed:
      setLed(msg[LedMsg].led, msg[LedMsg].state)
      RetHandled
  else:
    returnSuper(self, top)

proc mainAwsmLed*(priority: ActrPriority) =
  initAwsm(ledAwsm, ledDottedName, 5, priority, stInitializing)
  syscallRegisterActr(addr ledAwsm)
