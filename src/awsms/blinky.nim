## Copyright 2026 Dean Hall See LICENSE for details
##
## The Blinky Awsm toggles between the two LEDs when it receives the heartbeat event.
##

import bsp/led
import proj/[proj, proj_timers]
import krnl_intf/[actr, awsm, effects, signal, syscall]

var blinky: Awsm

func stGreening(
  self: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.nimcall, forbids: [PrivilegedModeEffect].}

proc stInitializing(
    self: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.nimcall, forbids: [PrivilegedModeEffect].} =
  ## Initial state: the krnl's SigSysInit runs this once at startup
  case sig
  of SigSysInit:
    initLed(Led2Blue)
    initLed(Led1Green)
    syscallSubscribe(addr blinky, SigSysHeartbeat)
    returnTransitioned(self, stGreening)
  else:
    returnSuper(self, top)

func stBluing(
    self: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.nimcall, forbids: [PrivilegedModeEffect].} =
  case sig
  of SigSysEntry:
    setLed(Led2Blue, true)
    RetHandled
  of SigSysExit:
    setLed(Led2Blue, false)
    RetHandled
  of SigSysHeartbeat:
    returnTransitioned(self, stGreening)
  else:
    returnSuper(self, top)

func stGreening(
    self: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.nimcall, forbids: [PrivilegedModeEffect].} =
  case sig
  of SigSysEntry:
    setLed(Led1Green, true)
    RetHandled
  of SigSysExit:
    setLed(Led1Green, false)
    RetHandled
  of SigSysHeartbeat:
    returnTransitioned(self, stBluing)
  else:
    returnSuper(self, top)

proc mainAwsmBlinky*(priority: ActrPriority) =
  initAwsm(blinky, 4, priority, stInitializing)
  syscallRegisterActr(addr blinky)
