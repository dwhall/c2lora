## NimScript version of bin2uf2.nim: converts a raw binary to UF2, or deploys
## a UF2 file to a mounted bootloader drive, without compiling anything.
##
## From config.nims:
##
##   import "tools/uf2/uf2conv.nims"
##   binToUf2("build/main.bin", "build/main.uf2", 0x26000, "NRF52840")
##   deployUf2("build/main.uf2")
##
## Or from the command line, with the same options as bin2uf2.nim:
##
##   nim e tools/uf2/uf2conv.nims --base 0x26000 --family NRF52840 IN.bin --output OUT.uf2 --convert
##   nim e tools/uf2/uf2conv.nims --deploy IN.uf2
##
## Differences from bin2uf2.nim:
## - Errors raise OSError (bad arguments raise ValueError) instead of quitting,
##   so a task can catch them. The command line still exits with an error.
## - Windows can't be told to suppress "No disk" dialogs (SetErrorMode is
##   unavailable in the VM), so probing an empty removable drive might show one.

import std/[os, parseopt, strformat, strutils]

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

proc addU32(s: var string, v: uint32) =
  ## Appends `v` to `s` as four little-endian bytes
  for i in 0 .. 3:
    s.add char((v shr (8 * i)) and 0xFF)

proc readU32(s: string, pos: int): uint32 =
  for i in 0 .. 3:
    result = result or (s[pos + i].uint32 shl (8 * i))

proc isUf2(buf: string): bool =
  buf.len >= 8 and buf.readU32(0) == uf2MagicStart0 and
    buf.readU32(4) == uf2MagicStart1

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

proc jsonStringValue(line: string): string =
  ## Returns the value of a `"key": "value",` line
  let
    first = line.find('"', line.find(':') + 1)
    last = line.find('"', first + 1)
  line[first + 1 ..< last]

iterator families(): tuple[name, id: string] =
  ## Scans uf2families.json, which has one key per line. std/json isn't used
  ## because calling it from a task crashes the compiler once config.nims has
  ## set --mm:arc (AssertionDefect in injectdestructors, Nim 2.4.0)
  var name, id: string
  for rawLine in familiesJson.splitLines:
    let line = rawLine.strip
    if line.startsWith("\"short_name\""):
      name = jsonStringValue(line)
    elif line.startsWith("\"id\""):
      id = jsonStringValue(line)
    elif line.startsWith("}"):
      if name.len > 0 and id.len > 0:
        yield (name, id)
      name = ""
      id = ""

proc parseFamily*(s: string): uint32 =
  ## Accepts a family short name from uf2families.json (any letter case),
  ## or a number
  var names: seq[string]
  for family in families():
    if cmpIgnoreCase(family.name, s) == 0:
      return family.id.parseNumber
    names.add family.name
  try:
    result = s.parseNumber
  except ValueError:
    raise newException(ValueError,
      "Family ID needs to be a number or one of: " & names.join(", "))

proc getDrives*(): seq[string] =
  ## Returns the mounted drives that look like UF2 bootloaders
  var candidates: seq[string]
  when defined(windows):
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

proc readInput(path: string): string =
  ## The VM aborts on a readFile error instead of raising, so check first
  if not fileExists(path):
    raise newException(OSError, "cannot open: " & path)
  readFile(path)

proc checkOutputDir(path: string) =
  ## The VM aborts on a writeFile error instead of raising, so check first
  let dir = path.parentDir
  if dir.len > 0 and not dirExists(dir):
    raise newException(OSError, "output directory does not exist: " & dir)

proc boardId(drive: string): string =
  for line in readFile(drive / infoFile).splitLines:
    if line.startsWith(boardIdPrefix):
      return line[boardIdPrefix.len .. ^1]

proc writeOutput(path, buf: string) =
  writeFile(path, buf)
  echo &"Wrote {buf.len} bytes to {path}"

proc flash(buf: string, haveOutput: bool) =
  let drives = getDrives()
  if drives.len == 0 and not haveOutput:
    raise newException(OSError, "No drive to deploy.")
  for drive in drives:
    echo &"Flashing {drive} ({boardId(drive)})"
    writeOutput(drive / "NEW.UF2", buf)

proc binToUf2*(inPath, outPath: string, baseAddr: uint32 = 0x2000,
    family = "0x0") =
  ## Converts the raw binary at `inPath` to a UF2 file at `outPath`
  checkOutputDir(outPath)
  let inBuf = readInput(inPath)
  if isUf2(inBuf):
    raise newException(OSError,
      inPath & " is already UF2; converting from UF2 is not supported")
  let outBuf = convertToUf2(inBuf, baseAddr, parseFamily(family))
  echo &"Converted to uf2, output size: {outBuf.len}, start address: 0x{baseAddr:x}"
  writeOutput(outPath, outBuf)

proc deployUf2*(uf2Path: string) =
  ## Copies the UF2 file at `uf2Path` to every mounted UF2 bootloader drive
  let buf = readInput(uf2Path)
  if not isUf2(buf):
    raise newException(OSError, uf2Path & " is not a UF2 file")
  flash(buf, haveOutput = false)

proc usage() =
  echo """Usage: nim e uf2conv.nims [options] INPUT
Convert a BIN file to UF2, or flash a UF2 file directly.

  -b, --base ADDR     base address of application (default: 0x2000)
  -f, --family ID     familyID - number or name (default: 0x0)
  -o, --output FILE   write output to named file
  -c, --convert       do not flash, just convert
  -D, --deploy        just flash, do not convert
  -h, --help          show this help"""

proc scriptParams(): seq[string] =
  ## Under `nim e`, commandLineParams() also holds nim's own arguments;
  ## keep only those after this script's path. Short options are rewritten
  ## to long ones, because parseopt doesn't take a short option's value from
  ## the next argument (`-o FILE`), only a long option's (`--output FILE`)
  const longNames = {"-b": "--base", "-f": "--family", "-o": "--output",
    "-c": "--convert", "-D": "--deploy", "-h": "--help"}
  let params = commandLineParams()
  for i, param in params:
    if param.extractFilename == "uf2conv.nims":
      for arg in params[i + 1 .. ^1]:
        var long = arg
        for (short, name) in longNames:
          if arg == short:
            long = name
        result.add(long)
      return

proc main() =
  var
    input, output: string
    baseAddr = 0x2000'u32
    familyId = 0'u32
    convertOnly, deployOnly = false

  var parser = initOptParser(scriptParams(), shortNoVal = {'c', 'D', 'h'},
    longNoVal = @["convert", "deploy", "help"])
  for kind, key, val in parser.getopt():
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
  let inBuf = readInput(input)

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
    checkOutputDir(output)
    writeOutput(output, outBuf)

  if not convertOnly:
    flash(outBuf, haveOutput = output.len > 0)

proc isRunAsScript(): bool =
  ## Nim also runs this file as the config script when compiling the
  ## neighbouring uf2conv.nim (a project's <name>.nims), with isMainModule
  ## true; act only when the command line names this script
  for param in commandLineParams():
    if param.extractFilename == "uf2conv.nims":
      return true

when isMainModule:
  if isRunAsScript():
    try:
      main()
    except CatchableError as e:
      quit(e.msg)
