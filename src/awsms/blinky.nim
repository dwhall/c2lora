## Copyright 2026 Dean Hall See LICENSE for details
##
## The Blinky Awsm toggles between the two LEDs when it receives the heartbeat event.
## It asks the LED Awsm to set each LED by sending it a message.
##

import bsp/led
import proj/[proj, proj_timers]
import krnl_intf/[awsm, syscall]
import led_intf

var blinky: Awsm

proc stGreening(
  self: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.forbids: [PrivilegedModeEffect].}

proc stInitializing(
    self: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.forbids: [PrivilegedModeEffect].} =
  ## Initial state: the krnl's SigSysInit runs this once at startup
  case sig
  of SigSysInit:
    syscallSubscribe(addr blinky, SigSysHeartbeat)
    returnTransitioned(self, stGreening)
  else:
    returnSuper(self, top)

proc stBluing(
    self: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.forbids: [PrivilegedModeEffect].} =
  case sig
  of SigSysEntry:
    sendMsgSetLed(Led2Blue, true)
    RetHandled
  of SigSysExit:
    sendMsgSetLed(Led2Blue, false)
    RetHandled
  of SigSysHeartbeat:
    returnTransitioned(self, stGreening)
  else:
    returnSuper(self, top)

proc stGreening(
    self: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.forbids: [PrivilegedModeEffect].} =
  case sig
  of SigSysEntry:
    sendMsgSetLed(Led1Green, true)
    RetHandled
  of SigSysExit:
    sendMsgSetLed(Led1Green, false)
    RetHandled
  of SigSysHeartbeat:
    returnTransitioned(self, stBluing)
  else:
    returnSuper(self, top)

proc mainAwsmBlinky*(priority: ActrPriority) =
  initAwsm(blinky, "c2lora.demo.blinky", 4, priority, stInitializing)
  syscallRegisterActr(addr blinky)
