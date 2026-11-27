#!/usr/bin/env bash
# Sobe o MAME e roda o test_basic.py contra ele.
cd "$(dirname "$0")"
pkill -9 -x 8bits 2>/dev/null
for i in $(seq 1 50); do ss -ltn 2>/dev/null | grep -q ":4000 " || break; read -t 0.2 </dev/null; done
( for i in $(seq 1 150); do ss -ltn 2>/dev/null | grep -q ":4000 " && break; read -t 0.2 </dev/null; done
  env -u DISPLAY -u WAYLAND_DISPLAY SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy \
    ./8bits 8bits_56k -rompath roms -video none -sound none \
    -rs232a null_modem -bitb socket.127.0.0.1:4000 ) > /tmp/mame-8bits.log 2>&1 &
timeout 300 python3 test_basic.py < /dev/null
RC=$?
pkill -9 -x 8bits 2>/dev/null
exit $RC
