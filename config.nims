#!fmt: off

import std/[algorithm, os, strformat, strutils]
import "tools/uf2/uf2conv.nims"

mode = ScriptMode.Verbose

const
  entryModule = "main"
  binDir = "build"
  srcDir = "src"
  platform = "nrf52" # must match a case in plat.nim

# Compiler options
switch("arm.any.gcc.options.always", "-w -fmax-errors=4 -march=armv7e-m -mtune=cortex-m4 -mthumb -mfloat-abi=hard -mfpu=fpv4-sp-d16 -ffunction-sections -fdata-sections")
switch("arm.any.gcc.options.linker", fmt"-w -march=armv7e-m -mthumb -mfloat-abi=hard -mfpu=fpv4-sp-d16 -T linkers/{platform}.ld -o build/{entryModule}.elf -specs=nano.specs -specs=nosys.specs -Wl,--gc-sections")

# Nim cache directory
switch("nimcache", "build/nimcache")

# Optimization
when defined(release):
  switch("opt", "size")

# Nim-compiler options:
switch("os", "any")
switch("cpu", "arm")
switch("cc", "gcc")
switch("mm", "arc")
switch("panics", "on")  # requires local panicoverride.nim
switch("threads", "off")
switch("profiler", "off")
switch("checks", "off")
switch("assertions", "off")
switch("stackTrace", "off")
switch("lineTrace", "off")
switch("exceptions", "goto")

switch("define", "useMalloc")
switch("define", "noSignalHandler")
switch("define", "nimAllocPagesViaMalloc")  # requires mm:arc or mm:orc
switch("define", "nimPage512")
switch("define", "nimMemAlignTiny")

# Debugging
when defined(debug):
  when defined(macosx):
    switch("passC", "-g")  # embed DWARF debug info directly in ELF
  else:
    switch("debugger", "native")
    switch("debuginfo", "on")
  switch("lineDir", "on")
else:
  switch("debugger", "off")
  switch("debuginfo", "off")
  switch("lineDir", "off")
  switch("passL", "-Wl,--strip-debug")
switch("passL", fmt"-Wl,-Map={binDir}/{entryModule}.map")  # read by the size task

# Preferences
switch("styleCheck", "usages")  # prohibit flexible capitalization of identifiers
switch("styleCheck", "error")

let buildDeps = [
  "deps" / "svd" / "build.nims"
]

proc uglyFixGetHomeDir(): string =
  result = getHomeDir()
  if result.len < 2:
    result = getEnv("USERPROFILE")

proc buildPathFlags(): string =
  result = " --NimblePath:\"" & uglyFixGetHomeDir() & ".nimble" / "pkgs2\""
  for dep in buildDeps:
    result.add(" --path:" & dep.parentDir())
  # krnl imports these modules by bare name: plat, vectortable (krnl's plat/),
  # the platform's own modules (plat/<platform>/) and proj (this project's proj/)
  const krnlPlat = "deps" / "krnl" / "src" / "plat"
  result.add(" --path:" & krnlPlat)
  result.add(" --path:" & krnlPlat / platform)
  result.add(" --path:src" / "proj ")

proc buildDefines(): string =
  let mode = if paramCount() > 1: paramStr(2) else: "debug"
  result = case mode
    of "debug":
      " -d:debug"
    of "release":
      " -d:release"
    else:
      quit("Unknown build mode: " & mode & " (use 'debug' or 'release')")
  # define the platform
  result.add(fmt" -d:platform={platform} ")
  # krnl's plat/debug_rtt uses this project's copy of SEGGER RTT
  result.add(" -d:rttPath=\"" & thisDir() / "deps" / "RTT" & "\" ")

proc buildProject() =
  # Build dependencies first
  for dep in buildDeps:
    exec "nim --skipParentCfg " & dep

  # Build main project
  let gccExe = findExe("arm-none-eabi-gcc")
  if gccExe == "":
    quit("arm-none-eabi-gcc not found in PATH")
  let gccPath = '"' & gccExe.parentDir() & "/\""
  exec "nim c" &
       buildPathFlags() &
       buildDefines() &
       " --arm.any.gcc.path:" & gccPath &
       " --arm.any.gcc.exe:arm-none-eabi-gcc" &
       " --arm.any.gcc.linkerexe:arm-none-eabi-gcc " &
       srcDir / entryModule & ".nim"

  # Post-build steps
  let buildPath = binDir / entryModule
  exec "arm-none-eabi-objcopy -O binary " & buildPath & ".elf " & buildPath &
       ".bin"

  let objdumpOutput = gorgeEx("arm-none-eabi-objdump -D " & buildPath & ".elf")
  writeFile(buildPath & "-objdump.txt", objdumpOutput.output)
  echo "Objdump output written to " & buildPath & "-objdump.txt"

  binToUf2(buildPath & ".bin", buildPath & ".uf2", 0x26000, "NRF52840")

task build, "Build the project (debug by default)":
  try:
    buildProject()
  except OSError:
    # A failed step's errors scroll up out of view; end with an obvious marker
    # Silence the hints NimScript would otherwise print after the marker
    hint("QuitCalled", false)
    hint("Conf", false)
    echo "\e[1;31mERROR\e[0m: build failed"
    quit(QuitFailure)

proc moduleName(objPath: string): string =
  ## A readable module name for an object file named in the linker map,
  ## e.g. ...\nimcache\@pkrnl_impl@sactr.nim.c.o -> krnl_impl/actr
  result = objPath.replace('\\', '/').rsplit('/', 1)[^1]
  if '(' in result:  # archive member, e.g. libc_nano.a(libc_a-fflush.o)
    return result.split('(')[0]
  if result.startsWith("crt"):
    return "crt"
  result.removeSuffix(".o")
  result.removeSuffix(".nim.c")
  if result.startsWith("@m") or result.startsWith("@p"):
    result = result[2 .. ^1]
  result = result.replace("@s", "/").replace("@d", "..")
  while result.startsWith("../"):
    result = result[3 .. ^1]

type SizeRow = tuple[name: string, vals: array[3, int]]  # .text, .data, .bss

proc tableLine(cells: array[4, string], nameWidth: int): string =
  ## A size-table line: the name left-aligned, then three right-aligned numbers
  result = cells[0].alignLeft(nameWidth)
  for cell in cells[1 .. 3]:
    result.add("  " & cell.align(6))

proc sizeLine(name: string, vals: array[3, int], nameWidth: int): string =
  tableLine([name, $vals[0], $vals[1], $vals[2]], nameWidth)

proc sectionColumn(outSec: string): int =
  ## The table column of an output section, or -1 if it is not in the table
  case outSec
  of ".text", ".ARM.extab", ".ARM.exidx": 0
  of ".data": 1
  of ".bss": 2
  else: -1

proc printSizeTable(mapPath: string) =
  ## Prints each module's share of the linked .text, .data and .bss output
  ## sections (after --gc-sections), as read from the linker map.
  ## .text holds everything the linker script puts in flash before .data:
  ## code, .rodata, the vector table, .ARM.exidx, ..., as arm-none-eabi-size counts it.
  # A seq rather than a Table: with --mm:arc set above, the VM cannot
  # copy Table keys out (Nim 2.4.2 injectdestructors assertion)
  var
    rows: seq[SizeRow]
    outTotals: array[3, int]  # output section sizes, including fill
    outSec = ""
    pendingSec = ""  # an input section whose name filled its line
    inMap = false
  for line in readFile(mapPath).splitLines():
    if not inMap:
      inMap = line.startsWith("Linker script and memory map")
      continue
    if line.len == 0:
      continue
    if line[0] != ' ':  # output section header, or a directive such as LOAD
      outSec = if line[0] == '.': line.splitWhitespace()[0] else: ""
      let f = line.splitWhitespace()
      let col = sectionColumn(outSec)
      if col >= 0 and f.len >= 3 and f[2].startsWith("0x"):
        outTotals[col] += parseHexInt(f[2])
      pendingSec = ""
      continue
    var size, path: string
    if line[1] notin {' ', '*'}:  # " .text.foo  0xADDR  0xSIZE  file"
      let f = line.splitWhitespace(maxsplit = 3)
      if f.len == 1:
        pendingSec = f[0]
        continue
      if f.len < 4:
        pendingSec = ""
        continue
      (size, path) = (f[2], f[3])
    else:  # "                0xADDR  0xSIZE  file", continuing pendingSec
      let f = line.splitWhitespace(maxsplit = 2)
      if pendingSec == "" or f.len < 3 or not f[1].startsWith("0x"):
        pendingSec = ""
        continue
      (size, path) = (f[1], f[2])
    pendingSec = ""
    let col = sectionColumn(outSec)
    let n = parseHexInt(size)
    if col < 0 or n == 0:
      continue
    let name = moduleName(path)
    var i = 0
    while i < rows.len and rows[i].name != name:
      inc i
    if i == rows.len:
      rows.add((name, [0, 0, 0]))
    rows[i].vals[col] += n

  rows.sort(proc (a, b: SizeRow): int = cmp(a.name, b.name))
  # Alignment fill, less duplicate strings the linker merged away
  const fillName = "(linker fill/merge)"
  var fill = outTotals
  var w = fillName.len
  for r in rows:
    w = max(w, r.name.len)
    for i in 0 .. 2:
      fill[i] -= r.vals[i]
  let rule = tableLine(["-".repeat(w), "------", "------", "------"], w)
  echo tableLine(["Module", ".text", ".data", ".bss"], w)
  echo rule
  for r in rows:
    echo sizeLine(r.name, r.vals, w)
  echo sizeLine(fillName, fill, w)
  echo rule
  echo sizeLine("Total", outTotals, w)

task size, "Build the project, then print each module's .text, .data and .bss sizes":
  buildTask()
  let mapPath = binDir / entryModule & ".map"
  if not fileExists(mapPath):
    quit("Linker map not found: " & mapPath)
  printSizeTable(mapPath)

task clean, "Clean build artifacts":
  rmDir(binDir)

task load, "Load UF2 file to the device":
  let uf2Path = binDir / entryModule & ".uf2"
  if not fileExists(uf2Path):
    quit("UF2 file not found. Please build the project first.")
  try:
    deployUf2(uf2Path)
  except OSError as e:
    quit(e.msg)

task gendot, "Generate DOT file from module dependencies":
  exec "nim genDepend " & buildPathFlags() & buildDefines() & srcDir / entryModule & ".nim"
  exec "nim --skipParentCfg r tools/dotCompactor.nim < src/c2lora.dot > src/c2lora_compact.dot"
  exec "dot -Tpng -y -oc2lora_deps.png src/c2lora_compact.dot"
# begin Nimble config (version 2)
when withDir(thisDir(), system.fileExists("nimble.paths")):
  include "nimble.paths"
# end Nimble config
