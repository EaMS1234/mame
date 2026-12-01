#!/usr/bin/env bash
# ============================================================================
# Monta a pasta entrega/ com tudo que vai para o hardware.
#
# E um SCRIPT, e nao uma copia feita uma vez, de proposito: sempre que a BIOS
# ou o BASIC forem recompilados, rode isto de novo e a entrega acompanha.
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")"

[ -f roms/8bits_56k/bios.bin ] || { echo "falta roms/8bits_56k/bios.bin - rode ./build-rom.sh"; exit 1; }
[ -f roms/basic56k/basic56.bin ] || { echo "falta roms/basic56k/basic56.bin - rode ./build-basic56.sh"; exit 1; }

rm -rf entrega
mkdir -p entrega/eeprom entrega/cartao_sd

# 1. imagens da EEPROM - DUAS versoes.
#
# O baud do SIO sai de "clock nos pinos TxCA/RxCA / divisor do WR4", e
# ninguem confirmou na placa qual clock chega la. Se for 3,6864 MHz, x32 da
# 115200; se for 7,3728 MHz, e preciso x64. Trocar isso exige pasmo e
# regravar a EEPROM - coisas que nao se faz na bancada. Entao as duas
# imagens vao prontas, e o esp32_teste diz qual usar.
cp roms/8bits_56k/bios.bin entrega/eeprom/bios_x32_115200.bin
cp roms/8bits_56k/bios.asm entrega/eeprom/

sed 's/^SIO_WR4     EQU     84h/SIO_WR4     EQU     0C4h/' \
    roms/8bits_56k/bios.asm > /tmp/bios_x64.asm
grep -q "EQU     0C4h" /tmp/bios_x64.asm || { echo "sed do WR4 nao pegou"; exit 1; }
pasmo --bin /tmp/bios_x64.asm entrega/eeprom/bios_x64_115200.bin
rm -f /tmp/bios_x64.asm

# as duas so podem diferir em 1 byte; se diferirem em mais, algo deu errado
# O "|| true" e necessario: cmp devolve 1 quando os arquivos diferem - que e
# justamente o caso esperado aqui - e com "set -e" isso abortaria o script.
DIF=$( { cmp -l entrega/eeprom/bios_x32_115200.bin \
                entrega/eeprom/bios_x64_115200.bin || true; } | wc -l )
[ "$DIF" = "1" ] || { echo "ERRO: as duas BIOS diferem em $DIF bytes, esperava 1"; exit 1; }

# 2 e 3. sketches - a pasta tem de ter o MESMO nome do .ino, senao o
# Arduino IDE reclama e oferece criar outra pasta.
cp -r esp32_teste entrega/
cp -r esp32_firmware entrega/

# o gravador de EEPROM, se tiver sido montado
if [ -f roms/gravador/gravador.bin ]; then
  cp roms/gravador/gravador.bin roms/gravador/README.md entrega/eeprom/
fi

# 4. conteudo do cartao SD. O nome boot.bin e obrigatorio: e o que a BIOS
# pede, literalmente ("10h /boot.bin").
cp roms/basic56k/basic56.bin entrega/cartao_sd/boot.bin
cp roms/basic56k/calc.bas  entrega/cartao_sd/
cp roms/basic56k/demo.bas  entrega/cartao_sd/
cp roms/basic56k/snake.bas entrega/cartao_sd/

# o passo a passo. Mora FORA de entrega/ porque este script apaga e recria
# essa pasta - se o LEIAME morasse la dentro, a primeira regeracao o perderia.
cp docs_entrega/LEIAME.md entrega/

# conferencia de copia
( cd entrega && find . -type f ! -name SOMAS.txt -exec sha256sum {} + | sort -k2 > SOMAS.txt )

echo "entrega/ montada:"
find entrega -type f | sort | sed 's/^/  /'
echo
printf "  %-34s %6s bytes\n" "eeprom/bios_x32_115200.bin" "$(stat -c%s entrega/eeprom/bios_x32_115200.bin)"
 printf "  %-34s %6s bytes\n" "eeprom/bios_x64_115200.bin" "$(stat -c%s entrega/eeprom/bios_x64_115200.bin)"
printf "  %-34s %6s bytes\n" "cartao_sd/boot.bin"   "$(stat -c%s entrega/cartao_sd/boot.bin)"
