#!/usr/bin/env bash
# ============================================================================
# Monta o gravador de EEPROM (roms/gravador/gravador.bin).
#
# A imagem da BIOS vai COLADA no fim do programa, no formato
# [tamanho 2 bytes little-endian][bytes da BIOS]. Assim o /boot.bin e
# autocontido: nao precisa pedir arquivo nenhum ao ESP32 no meio da
# gravacao - e seria arriscado, porque as chamadas de sistema moram
# justamente na regiao que esta sendo sobrescrita.
#
# Sai tambem um gravador_teste.bin igual em tudo, menos o destino: ele
# escreve em $6000, que e RAM. Serve para exercitar a copia, o data polling
# e a conferencia dentro do emulador, onde $0000 e somente leitura.
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p roms/gravador/build

[ -f roms/8bits_56k/bios.bin ] || { echo "falta roms/8bits_56k/bios.bin - rode ./build-rom.sh"; exit 1; }

monta() {                       # $1 = destino, $2 = saida
  sed "s/^DESTINO     equ     0000h/DESTINO     equ     $1/" \
      roms/gravador/gravador.asm > roms/gravador/build/tmp.asm
  grep -q "equ     $1" roms/gravador/build/tmp.asm || { echo "sed do destino falhou"; exit 1; }
  pasmo --bin roms/gravador/build/tmp.asm roms/gravador/build/codigo.bin
  python3 - "$2" <<'PY'
import sys, struct
codigo = open("roms/gravador/build/codigo.bin", "rb").read()
bios = open("roms/8bits_56k/bios.bin", "rb").read()
open(sys.argv[1], "wb").write(codigo + struct.pack("<H", len(bios)) + bios)
print(f"  {sys.argv[1]}: {len(codigo)} de codigo + {len(bios)} de BIOS "
      f"= {len(codigo) + 2 + len(bios)} bytes")
PY
}

monta 0000h roms/gravador/gravador.bin
monta 6000h roms/gravador/gravador_teste.bin

TAM=$(stat -c%s roms/gravador/gravador.bin)
[ "$TAM" -le 16380 ] || { echo "ERRO: nao cabe na regiao de boot"; exit 1; }
