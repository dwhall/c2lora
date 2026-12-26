## Copyright 2026 Dean Hall See LICENSE for details
##
## The RNG Awsm takes a random byte from the nRF52840's RNG on every heartbeat
## and publishes it as data (see rng_intf).
## To show the subscriber's side, it also subscribes to its own item and
## prints each update over RTT (debug builds only).  A byte that repeats the
## last one changes nothing, so it is not printed.
##

import nrf52840/rng
import plat/debug_rtt
import proj/[proj, proj_timers]
import krnl_intf/[awsm, dataplane, syscall]
import rng_intf

const
  ## A byte takes well under a millisecond; give up long after that
  rngSpinLimit = 100_000

# Info: the cost of RngAwsm compared to raw Awsm:
# Size (debug build): .text grows by 80 B and .data by 28 B,
# while .bss is unchanged. Some of that is probably the runtime
# check on each RngAwsm(base) conversion.
type RngAwsm = object of Awsm
  rngPub: Option[DataPublisher[uint8]]

var rngAwsm: RngAwsm

proc takeRandomByte(): Option[uint8] =
  ## A byte from the RNG, or none if it didn't produce one in time
  RNG.EVENTS_VALRDY.write(0)
  RNG.TASKS_START.TASKS_START(1)
  for _ in 1 .. rngSpinLimit:
    if RNG.EVENTS_VALRDY.read().uint32 != 0:
      result = some(uint8(RNG.VALUE.read().uint32 and 0xFF))
      break
  RNG.TASKS_STOP.TASKS_STOP(1)
  RNG.EVENTS_VALRDY.write(0)

proc stRunning(
  base: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.forbids: [PrivilegedModeEffect].}

proc stInitializing(
    base: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.forbids: [PrivilegedModeEffect].} =
  ## Initial state: the krnl's SigSysInit runs this once at startup
  case sig
  of SigSysInit:
    RngAwsm(base).rngPub = registerData(rngDataDecl)
    subscribeData(addr rngAwsm, rngDataDecl)
    syscallSubscribe(addr rngAwsm, SigSysHeartbeat)
    returnTransitioned(base, stRunning)
  else:
    returnSuper(base, top)

proc stRunning(
    base: var Awsm, sig: Signal, val: EventValue
): HandlerReturn {.forbids: [PrivilegedModeEffect].} =
  case sig
  of SigSysHeartbeat:
    let randomByte = takeRandomByte()
    if randomByte.isSome and RngAwsm(base).rngPub.isSome:
      RngAwsm(base).rngPub.get.publishData(randomByte.get)
    RetHandled
  of SigSysDataUpdated:
    case val
    of rngDataDecl.name:
      let b = readData(rngDataDecl)
      case b.state
      of DataStateAsync, DataStateSyncFresh:
        debugPrint("rng byte " & $b.value & "\n")
      of DataStateSyncStale:
        debugPrint("rng byte " & $b.value & " (stale)\n")
      of DataStateSyncTimedOut:
        debugPrint("rng byte " & $b.value & " (timed out)\n")
      of DataStateNone:
        debugPrint("rng byte none\n")
      RetHandled
    else:
      returnSuper(base, top)
  else:
    returnSuper(base, top)

proc mainAwsmRng*(priority: ActrPriority) =
  initAwsm(rngAwsm, "c2lora.demo.rng", 4, priority, stInitializing)
  syscallRegisterActr(addr rngAwsm)
