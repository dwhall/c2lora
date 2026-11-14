## Convert a raw binary to UF2, or deploy a UF2 file to a mounted bootloader
## drive. A Nim port of the parts of Microsoft's uf2conv.py that this
## project uses (see config.nims):
##
##   bin2uf2 --base 0x26000 --family NRF52840 IN.bin --output OUT.uf2 --convert
##   bin2uf2 --deploy IN.uf2
##
## Not ported: HEX input, UF2-to-bin, C arrays, --info, --list, --wait, --device

import std/[json, os, parseopt, strformat, strutils]

const
  uf2MagicStart0 = 0x0A324655'u32 # "UF2\n"
  uf2MagicStart1 = 0x9E5D5157'u32 # Randomly selected
  uf2MagicEnd = 0x0AB16F30'u32 # Ditto
  flagFamilyIdPresent = 0x2000'u32
  blockSize = 512
  payloadSize = 256
  headerSize = 32
  infoFile = "INFO_UF2.TXT"
  boardIdPrefix = "Board-ID: "
  familiesJson = staticRead("uf2families.json")

when defined(windows):
  proc setErrorMode(uMode: cuint): cuint {.
    stdcall, dynlib: "kernel32", importc: "SetErrorMode".}
  const semFailCriticalErrors = 0x0001'u32

proc addU32(s: var string, v: uint32) =
  ## Appends `v` to `s` as four little-endian bytes
  for i in 0 .. 3:
    s.add char((v shr (8 * i)) and 0xFF)

proc isUf2(buf: string): bool =
  buf.len >= 8 and
    (buf[0].uint32 or buf[1].uint32 shl 8 or buf[2].uint32 shl 16 or
      buf[3].uint32 shl 24) == uf2MagicStart0 and
    (buf[4].uint32 or buf[5].uint32 shl 8 or buf[6].uint32 shl 16 or
      buf[7].uint32 shl 24) == uf2MagicStart1

proc convertToUf2(data: string, baseAddr, familyId: uint32): string =
  ## Splits `data` into 256-byte payloads, one per 512-byte UF2 block
  let
    numBlocks = (data.len + payloadSize - 1) div payloadSize
    flags = if familyId != 0: flagFamilyIdPresent else: 0'u32
  result = newStringOfCap(numBlocks * blockSize)
  for blockNo in 0 ..< numBlocks:
    let offset = blockNo * payloadSize
    for v in [uf2MagicStart0, uf2MagicStart1, flags,
        baseAddr + offset.uint32, payloadSize.uint32, blockNo.uint32,
        numBlocks.uint32, familyId]:
      result.addU32(v)
    let chunk = data[offset ..< min(offset + payloadSize, data.len)]
    result.add chunk
    result.add repeat('\0', blockSize - headerSize - chunk.len - 4)
    result.addU32(uf2MagicEnd)

proc parseNumber(s: string): uint32 =
  ## Parses decimal or 0x-prefixed hex
  if s.toLowerAscii.startsWith("0x"): s.parseHexInt.uint32
  else: s.parseInt.uint32

proc parseFamily(s: string): uint32 =
  ## Accepts a family short name from uf2families.json (any letter case),
  ## or a number
  var names: seq[string]
  for family in parseJson(familiesJson):
    let shortName = family["short_name"].getStr
    if cmpIgnoreCase(shortName, s) == 0:
      return family["id"].getStr.parseNumber
    names.add shortName
  try:
    result = s.parseNumber
  except ValueError:
    quit("Family ID needs to be a number or one of: " & names.join(", "))

proc getDrives(): seq[string] =
  ## Returns the mounted drives that look like UF2 bootloaders
  var candidates: seq[string]
  when defined(windows):
    # Don't pop up "No disk" dialogs when probing empty removable drives
    discard setErrorMode(semFailCriticalErrors)
    for letter in 'A' .. 'Z':
      candidates.add(letter & ":")
  else:
    var searchPaths = @["/mnt", "/media"]
    when defined(macosx):
      searchPaths = @["/Volumes"]
    elif defined(linux):
      for user in [getEnv("USER"), getEnv("SUDO_USER")]:
        if user.len > 0:
          searchPaths.add(["/media" / user, "/run/media" / user])
    for root in searchPaths:
      for kind, path in walkDir(root):
        if kind in {pcDir, pcLinkToDir}:
          candidates.add(path)
  for drive in candidates:
    if fileExists(drive / infoFile):
      result.add(drive)

proc boardId(drive: string): string =
  for line in lines(drive / infoFile):
    if line.startsWith(boardIdPrefix):
      return line[boardIdPrefix.len .. ^1]

proc writeOutput(path, buf: string) =
  writeFile(path, buf)
  echo &"Wrote {buf.len} bytes to {path}"

proc usage() =
  echo """Usage: bin2uf2 [options] INPUT
Convert a BIN file to UF2, or flash a UF2 file directly.

  -b, --base ADDR     base address of application (default: 0x2000)
  -f, --family ID     familyID - number or name (default: 0x0)
  -o, --output FILE   write output to named file
  -c, --convert       do not flash, just convert
  -D, --deploy        just flash, do not convert
  -h, --help          show this help"""

proc normalizedParams(): seq[string] =
  ## Rewrites short options to long ones, because parseopt doesn't take a
  ## short option's value from the next argument (`-o FILE`), only a long
  ## option's (`--output FILE`)
  const longNames = {"-b": "--base", "-f": "--family", "-o": "--output",
    "-c": "--convert", "-D": "--deploy", "-h": "--help"}
  for arg in commandLineParams():
    var long = arg
    for (short, name) in longNames:
      if arg == short:
        long = name
    result.add(long)

proc main() =
  var
    input, output: string
    baseAddr = 0x2000'u32
    familyId = 0'u32
    convertOnly, deployOnly = false

  for kind, key, val in getopt(normalizedParams(),
      shortNoVal = {'c', 'D', 'h'}, longNoVal = @["convert", "deploy", "help"]):
    case kind
    of cmdArgument:
      input = key
    of cmdLongOption, cmdShortOption:
      case key
      of "b", "base": baseAddr = val.parseNumber
      of "f", "family": familyId = val.parseFamily
      of "o", "output": output = val
      of "c", "convert": convertOnly = true
      of "D", "deploy": deployOnly = true
      of "h", "help": usage(); quit(QuitSuccess)
      else: quit("Unknown option: " & key)
    of cmdEnd: discard

  if input.len == 0:
    quit("Need input file")
  let inBuf = readFile(input)

  var outBuf: string
  if deployOnly:
    if not isUf2(inBuf):
      quit(input & " is not a UF2 file")
    outBuf = inBuf
  else:
    if isUf2(inBuf):
      quit(input & " is already UF2; converting from UF2 is not supported")
    outBuf = convertToUf2(inBuf, baseAddr, familyId)
    echo &"Converted to uf2, output size: {outBuf.len}, start address: 0x{baseAddr:x}"
    if convertOnly and output.len == 0:
      output = "flash.uf2"

  if output.len > 0:
    writeOutput(output, outBuf)

  if not convertOnly:
    let drives = getDrives()
    if drives.len == 0 and output.len == 0:
      quit("No drive to deploy.")
    for drive in drives:
      echo &"Flashing {drive} ({boardId(drive)})"
      writeOutput(drive / "NEW.UF2", outBuf)

when isMainModule:
  main()
