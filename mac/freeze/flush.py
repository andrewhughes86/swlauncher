"""flush.py IN OUT: makes kernel32.dll or kernelbase.dll pass FlushProcessWriteBuffers on to swlflush.dll."""
import re, sys

data = open(sys.argv[1], "rb").read()
new = b"swlflush.Flush\0"
found = [m for m in re.finditer(rb"\0(ntdll\.NtFlushProcessWriteBuffers\0)", data, re.I)]
if len(found) != 1:
    sys.exit("%s: found the function %d times instead of once" % (sys.argv[1], len(found)))
start, end = found[0].span(1)
open(sys.argv[2], "wb").write(data[:start] + new.ljust(end - start, b"\0") + data[end:])
