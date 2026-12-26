## Copyright 2026 Dean Hall See LICENSE for details
##
## Project-specific items needed by KRNL
##

import armv7m/core

type EventValue* = uint32

func actrEventQueCap*(): int {.compileTime.} =
  ## Returns the maximum number of events that can be queued for any actr.
  8

proc default_Handler() {.exportc, noconv.} =
  while true:
    when defined(arm):
      WFI()
    else:
      discard

proc lowPowerRunForever*() {.noreturn.} =
  while true:
    WFI()

func msgPoolCnfg*(): array[2, tuple[blockSz, blockCnt: int]] {.compileTime.} =
  ## KRNL's message pools, smallest blocks first.
  ## Every blockSz is a multiple of 8.  Each pool needs about as many blocks
  ## as the event queues that may hold its messages, plus those being built.
  [(blockSz: 16, blockCnt: 8), (blockSz: 64, blockCnt: 4)]

func namespaceIgnoreCase*(): bool {.compileTime.} =
  ## Returns true if the project wants to ignore case in namespace hashing
  true

func maxDataSz*(): int {.compileTime.} =
  ## KRNL's largest data item, in bytes.  Publishing and reading copy an item
  ## inside a syscall, at device ISR priority, so the largest item adds to
  ## the worst-case interrupt latency.
  32
