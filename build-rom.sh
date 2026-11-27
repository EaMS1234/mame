#!/usr/bin/env bash
# Monta a BIOS, atualiza tamanho/CRC/SHA1 no driver do MAME e relinka.
set -euo pipefail
cd "$(dirname "$0")"
ASM=roms/8bits_56k/bios.asm
BIN=roms/8bits_56k/bios.bin
CPP=src/mame/computador_8bits/56k.cpp

pasmo --bin "$ASM" "$BIN"
python3 - "$BIN" "$CPP" <<'PY'
import hashlib, pathlib, re, sys, zlib
b = pathlib.Path(sys.argv[1]).read_bytes()
cpp = pathlib.Path(sys.argv[2])
novo = (f'ROM_LOAD( "bios.bin", 0x0000, 0x{len(b):04x}, '
        f'CRC({zlib.crc32(b):08x}) SHA1({hashlib.sha1(b).hexdigest()}) )')
t, n = re.subn(r'ROM_LOAD\( "[^"]+", 0x0000, 0x[0-9A-Fa-f]+, CRC\([0-9a-f]+\) SHA1\([0-9a-f]+\) \)',
               novo, cpp.read_text())
assert n == 1, f'esperava 1 ROM_LOAD, achei {n}'
cpp.write_text(t)
print(f'[build-rom] {sys.argv[1]}: {len(b)} bytes, CRC {zlib.crc32(b):08x}')
PY
make SUBTARGET=8bits SOURCES=src/mame/computador_8bits/56k.cpp,src/mame/computador_8bits/32k.cpp \
     USE_QTDEBUG=0 -j3
