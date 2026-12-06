import std/times

proc stamp(): string = now().format("yyyy-MM-dd HH:mm:ss','fff")

proc logInfo*(msg: string) =
  echo stamp() & " - INFO - " & msg

proc logError*(msg: string) =
  stderr.writeLine(stamp() & " - ERROR - " & msg)
