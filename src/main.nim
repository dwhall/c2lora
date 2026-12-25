## Copyright 2025 Dean Hall, see LICENSE for details
##

import plat/[boot, debug_rtt, plat, reset]
import plat/nrf52/timer_nrf52
import proj/[hard_fault, proj, proj_timers]
import krnl_impl/[dataplane, krnl, syscall, systimer]
import awsms/[blinky, led_awsm, rng_awsm]

# After every import: sizes the pool from every data item declared so far
declareDataPool()

var
  k: Krnl
  sysTmr: SysTimer

proc boot() =
  ## Initializations necessary for the bootloader
  bootPlat()
  # TODO: project-specific boot
  # TODO: bootloader

proc init() =
  ## Initializations necessary for the kernel
  initRTT() # project debug
  initPlat()
  initKrnl(addr k)

proc main() {.noreturn.} =
  boot()
  init()
  switchToRamVectorTable()
  mainSysTimer(addr sysTmr, rtc1Timer, projTimerDeclList, projTimerPrescaler)
  mainAwsmBlinky(3)
  mainAwsmLed(4)
  mainAwsmRng(2)
  mainKrnl() # last: drops privilege and sends SigSysInit to every actr
  proj.lowPowerRunForever()

when isMainModule:
  main()
