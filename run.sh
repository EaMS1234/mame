#!/usr/bin/env bash
# ============================================================================
# Sobe o computador Z80 emulado e conecta o terminal serial.
#
#   ./run.sh                    -> roda roms/hello.bin
#   ./run.sh roms/meuprog.bin   -> roda o binario indicado
#   MACHINE=8bits_32k ./run.sh  -> usa a maquina de 32k
#   BASIC=1 ./run.sh            -> sobe o BASIC, interativo
#   BASIC=roms/basic56k/demo.bas ./run.sh
#                               -> sobe o BASIC, digita o programa e roda
#   TERMINAL=1 ./run.sh roms/basic56k/basic56.bin
#                               -> terminal puro, sem servir o protocolo
#
# Encerre com Ctrl+C (duas vezes seguidas, no modo BASIC).
# (o MAME e derrubado junto automaticamente)
# ============================================================================
set -uo pipefail
cd "$(dirname "$0")"

BIN="${1:-roms/hello.bin}"
MACHINE="${MACHINE:-8bits_56k}"

# BASIC=1 ou BASIC=<programa.bas> troca o binario e o lado host de uma vez.
BAS_PROG=""
if [ -n "${BASIC:-}" ]; then
  BIN=roms/basic56k/basic56.bin
  [ "$BASIC" = "1" ] || BAS_PROG="$BASIC"
  if [ -n "$BAS_PROG" ] && [ ! -f "$BAS_PROG" ]; then
    echo "[run] ERRO: programa BASIC nao encontrado: $BAS_PROG"; exit 1
  fi
fi
PORT=4000                        # serial.py tem essa porta fixa no codigo

[ -x ./8bits ]  || { echo "[run] ERRO: ./8bits nao existe. Compile o MAME primeiro."; exit 1; }
[ -f "$BIN" ]   || { echo "[run] ERRO: arquivo nao encontrado: $BIN"; exit 1; }

# Derruba qualquer MAME orfao (-x = nome exato; nunca use -f aqui: o padrao
# casaria com a linha de comando deste proprio script e ele se mataria).
pkill -9 -x 8bits 2>/dev/null
sleep 0.3

# Um host orfao de uma execucao anterior (basic_run.py, esp32.py ou serial.py)
# continua escutando a porta 4000. Se isso acontecer, o host novo conecta NELE
# em vez de no MAME e trava esperando um banner que nunca vem.
#
# Se o dono da porta for um dos NOSSOS scripts, derrubamos sozinhos - e lixo
# de uma execucao anterior e nao ha o que decidir. Se for outra coisa,
# paramos e dizemos o que e: nao cabe a este script matar processo alheio.
if ss -ltn 2>/dev/null | grep -q ":$PORT "; then
  DONO=$(ss -ltnp 2>/dev/null | grep ":$PORT " | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2)
  CMD=""
  [ -n "$DONO" ] && CMD=$(tr '\0' ' ' < "/proc/$DONO/cmdline" 2>/dev/null)
  case "$CMD" in
    *basic_run.py*|*esp32.py*|*serial.py*|*test_syscalls.py*|*test_basic.py*)
      echo "[run] porta $PORT ocupada por um processo orfao nosso (pid $DONO) - derrubando"
      kill -9 "$DONO" 2>/dev/null
      for i in $(seq 1 25); do
        ss -ltn 2>/dev/null | grep -q ":$PORT " || break
        read -t 0.2 </dev/null
      done
      ;;
    *)
      echo "[run] ERRO: a porta $PORT esta ocupada por algo que nao e nosso:"
      echo "[run]   pid $DONO: ${CMD:-<desconhecido>}"
      echo "[run] Feche esse processo, ou use outra porta."
      exit 1
      ;;
  esac
fi

# Ainda ocupada depois da tentativa? Melhor parar do que travar esperando.
if ss -ltn 2>/dev/null | grep -q ":$PORT "; then
  echo "[run] ERRO: a porta $PORT continua ocupada."
  exit 1
fi

# O MAME roda dentro de um subshell, entao matar $MAME_PID nao basta:
# e preciso derrubar o processo 8bits em si.
cleanup() {
  [ -n "${MAME_PID:-}" ] && kill -9 "$MAME_PID" 2>/dev/null
  pkill -9 -x 8bits 2>/dev/null
  return 0
}
trap cleanup EXIT INT TERM

# MAME em segundo plano, totalmente headless: sem X (WSLg derruba o MAME
# quando tropeca) e sem audio. O log fica em /tmp/mame-8bits.log.
(
  sleep 1
  env -u DISPLAY -u WAYLAND_DISPLAY SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy \
    ./8bits "$MACHINE" -rompath roms -video none -sound none \
    -rs232a null_modem -bitb "socket.127.0.0.1:$PORT"
) > /tmp/mame-8bits.log 2>&1 &
MAME_PID=$!

echo "[run] maquina : $MACHINE"
echo "[run] programa : $BIN"
echo "[run] log MAME : /tmp/mame-8bits.log"
echo

# Em primeiro plano, o lado "host" da serial:
#
#   esp32.py  faz o upload e depois SERVE O PROTOCOLO (as chamadas de sistema
#             da BIOS). O "cartao SD" e o diretorio ./sdcard/.
#
#   serial.py faz o upload e depois vira um TERMINAL PURO: tudo que o Z80
#             manda vai para a tela, tudo que voce digita vai para o Z80.
#             E o que o BASIC precisa, porque ele nao usa as syscalls - fala
#             direto com a serial por RST 08h/10h/18h. Servir o protocolo
#             nesse caso nao funcionaria: o esp32.py leria o texto do BASIC
#             como se fossem opcodes.
if [ -n "${BASIC:-}" ]; then
  echo "[run] modo   : BASIC${BAS_PROG:+ + $BAS_PROG}"
  echo
  python3 basic_run.py $BAS_PROG
elif [ "${TERMINAL:-0}" = "1" ]; then
  echo "[run] modo   : terminal puro (sem protocolo)"
  echo
  python3 serial.py "$BIN"
else
  python3 esp32.py "$BIN"
fi
