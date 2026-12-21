## Copyright 2026 Dean Hall See LICENSE for details
##
## The LED Awsm's interface: the messages it receives and how to send them
##

import bsp/led
import krnl_intf/[msgrouter, namespace]

const ledDottedName* = "c2lora.demo.led"

type
  LedMsgKind* = enum
    SetLed

  LedMsg* = object
    case kind*: LedMsgKind
    of SetLed:
      led*: BspLed
      state*: bool

proc sendMsgSetLed*(led: BspLed, state: bool) =
  ## Sends the LED Awsm a message to turn `led` on or off
  var msg = allocMsg(LedMsg)
  msg[LedMsg] = LedMsg(kind: SetLed, led: led, state: state)
  sendMsg(ActrName(NS32(ledDottedName)), msg)
