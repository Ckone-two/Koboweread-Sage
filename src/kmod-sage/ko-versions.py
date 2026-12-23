#!/usr/bin/env python3
"""Print the vermagic and the __versions table (CRC, symbol) of a 32-bit ARM .ko.
Usage: python3 -I ko-versions.py module.ko [symbol...]"""
import struct, sys
def sections(d):
    shoff, = struct.unpack_from('<I', d, 0x20)
    shentsize, shnum, shstrndx = struct.unpack_from('<HHH', d, 0x2E)
    sh = [struct.unpack_from('<IIIIIIIIII', d, shoff + i * shentsize) for i in range(shnum)]
    so = sh[shstrndx][4]
    name = lambda o: d[so + o:d.index(b'\0', so + o)].decode()
    return {name(s[0]): d[s[4]:s[4] + s[5]] for s in sh}
d = open(sys.argv[1], 'rb').read()
assert d[:4] == b'\x7fELF' and d[4] == 1, 'only 32-bit ELF is supported'
s = sections(d)
for kv in s.get('.modinfo', b'').split(b'\0'):
    if kv.startswith(b'vermagic='): print('#', kv.decode())
v = s.get('__versions', b'')
want = set(sys.argv[2:])
for i in range(0, len(v), 64):
    crc, = struct.unpack_from('<I', v, i)
    n = v[i + 4:i + 64].split(b'\0')[0].decode()
    if not want or n in want: print('0x%08x\t%s' % (crc, n))
