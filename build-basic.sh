#!/usr/bin/env bash
# Monta o NASCOM BASIC 4.7 relocado para $2000 (roms/basic/basic.bin).
set -euo pipefail
cd "$(dirname "$0")/roms/basic"

python3 traduz.py nascom_basic_orig.asm nascom_basic.asm
pasmo --bin basic.asm basic.bin

TAM=$(stat -c%s basic.bin)
REGIAO=8192
echo
echo "BASIC montado: $TAM bytes  (regiao \$2000-\$3FFF = $REGIAO)"
echo "folga: $((REGIAO - TAM - 4)) bytes (os 4 sao o DEADBEEF do bootloader)"
if [ "$TAM" -gt $((REGIAO - 4)) ]; then
  echo "ERRO: nao cabe na regiao de boot."
  exit 1
fi
