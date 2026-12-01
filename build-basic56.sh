#!/usr/bin/env bash
# ============================================================================
# Monta o NASCOM BASIC 4.7c relocado para $2000 (roms/basic56k/basic56.bin).
#
# O build se AUTO-VERIFICA em duas etapas:
#
#   1. PROVA - traduz o fonte PURO (sem os nossos comandos), monta no
#      endereco original e compara byte a byte com o rc2014_56k.hex que o
#      feilipu publica. Isso prova que a traducao z88dk -> pasmo nao
#      alterou o BASIC. Se alguem mexer no traduz56.py e quebrar a
#      fidelidade, pega aqui.
#
#   2. IMAGEM - traduz com os comandos do protocolo e monta em $2000, que
#      e o que vai para o cartao como /boot.bin.
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")/roms/basic56k"
mkdir -p build

# --- 1. prova de fidelidade ---
python3 traduz56.py bas56k_orig.asm build/puro.asm --puro
printf '            ORG     0240h\nWRKSPC      equ     2200h\n            include "build/puro.asm"\n' \
    > build/prova.asm
pasmo --bin build/prova.asm build/prova.bin
python3 - <<'PY'
img = {}
for linha in open("rc2014_56k_oficial.hex"):
    linha = linha.strip()
    if not linha.startswith(":"):
        continue
    n, a, t = int(linha[1:3], 16), int(linha[3:7], 16), int(linha[7:9], 16)
    if t:
        continue
    for i in range(n):
        img[a + i] = int(linha[9 + 2 * i:11 + 2 * i], 16)

meu = open("build/prova.bin", "rb").read()
base = 0x0240
dif = [a for a in range(base, base + len(meu)) if img.get(a) != meu[a - base]]
if dif:
    print(f"ERRO: {len(dif)} bytes diferem do oficial, 1o em ${dif[0]:04X}")
    raise SystemExit(1)
print(f"prova: {len(meu)} bytes identicos ao rc2014_56k.hex oficial")
PY

# --- 2. a imagem de verdade ---
python3 traduz56.py bas56k_orig.asm nascom56.asm

# Duas passadas: a primeira so mede o codigo, a segunda poe a area de
# trabalho logo acima dele. O valor de WRKSPC nao muda o TAMANHO do codigo
# (so enderecos de dados), entao duas passadas bastam - e conferimos isso.
medir() {
  printf 'WRKSPC      equ     %s\n' "$1" > build/wrkspc.inc
  pasmo --bin basic56.asm basic56.bin
  stat -c%s basic56.bin
}

T1=$(medir 6000h)                               # chute alto o bastante
FIM=$(( 0x2000 + T1 ))
WRK=$(( (FIM + 255) / 256 * 256 ))              # arredonda para cima
T2=$(medir "$(printf '%04Xh' $WRK)")

if [ "$T1" != "$T2" ]; then
  echo "ERRO: o tamanho mudou entre as passadas ($T1 -> $T2)"
  exit 1
fi

printf 'basic56.bin: %s bytes  ($2000-$%04X)\n' "$T2" "$((0x2000+T2-1))"
printf 'WRKSPC em $%04X, logo acima do codigo\n' "$WRK"
echo "folga na regiao de boot: $((16384 - T2 - 4)) bytes"
[ "$T2" -le 16380 ] || { echo "ERRO: nao cabe em \$2000-\$5FFF"; exit 1; }
