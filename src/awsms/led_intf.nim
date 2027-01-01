## Copyright 2026 Dean Hall See LICENSE for details
##
## The LED Awsm's interface: the messages it receives and how to send them
##

import bsp/led
import krnl_intf/[msgrouter, namespace]

const ledDottedName* = "c2lora.demo.led"

type
  LedMsg* = object
    case
    of SetLed:
      led*: BspLed
      state*: bool

proc sendMsgSetLed*(led: BspLed, state: bool) =
  ## Sends the LED Awsm a message to turn `led` on or off.
  ## Does nothing if there is no message memory; the kernel counts the error.
  var msg = allocMsg(LedMsg)
  if msg.isEmpty:
    return
  msg[LedMsg] = SetLed(led: led, state: state)
  sendMsg(ActrName(NS32(ledDottedName)), msg)
