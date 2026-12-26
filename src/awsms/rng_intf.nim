## Copyright 2026 Dean Hall See LICENSE for details
##
## The RNG Awsm's interface: the data it publishes
##

import krnl_intf/dataplane

const
  ## A random byte from the nRF52840's RNG; a new one every heartbeat
  rngDataDecl* = declareData("c2lora.rng.byte", uint8, SyncData(periodMs: 1000))
