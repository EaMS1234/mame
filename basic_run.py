#!/usr/bin/env python3
"""
Carrega o BASIC, digita um programa .bas nele e devolve o terminal para voce.

    python3 basic_run.py                          # so o BASIC, interativo
    python3 basic_run.py roms/basic/calc.bas      # digita o programa e roda

POR QUE ISTO EXISTE
-------------------
O NASCOM BASIC do Grant Searle nao tem SAVE nem LOAD - ele removeu os
comandos de cassete. Entao a UNICA entrada de programa e digitar no terminal.

E colar nao funciona: nao existe controle de fluxo na serial. A 115200 os
bytes chegam mais rapido do que o Z80 a 3,6 MHz consegue consumir e o buffer
do SIO estoura. Colado, "PRINT 2+3" chega como "PRINT2" e imprime 2.

Este script resolve digitando como um humano digita: um caractere por vez,
esperando o ECO de cada um antes de mandar o proximo. O eco e a confirmacao
de que o Z80 processou o caractere - o mesmo truque que o bootloader usa nos
pacotes de 3 bytes.

E lento (~1 ms por caractere) mas e exato. Um programa de 1 KB leva ~1 s.

NO HARDWARE FISICO
------------------
O papel deste script e do ESP32. A solucao definitiva e adicionar LOAD e SAVE
ao proprio BASIC, usando as syscalls 11h/12h - cabem nos 783 bytes livres da
regiao de boot. Ate lah, o ESP32 digita.
"""
import sys
import time

from esp32 import Esp32
from serial import MameSerial

IMAGEM = "roms/basic/basic.bin"
PORTA = 4000

# Resposta ao "Memory top?" do BASIC.
#
# Por padrao (Enter) o BASIC varre a RAM e usa ate $FFFF, com a pilha descendo
# do topo. O buffer de arquivo do LOAD/SAVE mora em $E000-$FEFF, dentro dessa
# faixa. Limitando o BASIC a $DFFF (57343) os dois nunca se encontram.
TOPO_MEMORIA = "57343"


def espera(s, alvo, limite=30.0, mostra=True):
    """Acumula RX ate ver `alvo`. Devolve tudo que chegou (bytes)."""
    fim = time.monotonic() + limite
    buf = bytearray()
    while time.monotonic() < fim:
        n = s.available()
        if n:
            pedaco = s.readBytes(n)
            buf.extend(pedaco)
            if mostra:
                sys.stdout.write(pedaco.decode("latin-1", "replace"))
                sys.stdout.flush()
            if alvo in buf:
                return bytes(buf)
        else:
            time.sleep(0.005)
    return bytes(buf)


def digita(s, texto, mostra=True):
    """Envia caractere por caractere, esperando o eco de cada um."""
    for ch in texto:
        s.write(ch)
        fim = time.monotonic() + 1.0
        while s.available() == 0 and time.monotonic() < fim:
            time.sleep(0.001)
        n = s.available()
        if n and mostra:
            sys.stdout.write(s.readBytes(n).decode("latin-1", "replace"))
            sys.stdout.flush()
        elif n:
            s.readBytes(n)


def main() -> int:
    programa = sys.argv[1] if len(sys.argv) > 1 else None
    linhas = []
    if programa:
        with open(programa, encoding="latin-1") as f:
            for linha in f:
                linha = linha.rstrip("\r\n")
                if linha.strip():            # pula linhas vazias
                    linhas.append(linha)

    s = MameSerial(line_ending="\r")         # o BASIC quer CR, nao CRLF
    s.begin("127.0.0.1", PORTA)
    s.setTimeout(3000)

    try:
        esp = Esp32(s, verbose=True)
        esp.boot(IMAGEM)                     # banner + upload da imagem

        espera(s, b"Memory top", mostra=False)
        digita(s, TOPO_MEMORIA + "\r", mostra=False)
        espera(s, b"Ready")

        if linhas:
            print(f"\n[basic] digitando {programa} ({len(linhas)} linhas)...")
            for linha in linhas:
                # Nao e preciso esperar nada entre as linhas: o digita() ja
                # espera o ECO de cada caractere, e o eco so chega depois de
                # o Z80 ter processado o anterior. Ou seja, o proprio eco e o
                # controle de fluxo. (Havia aqui um espera() de 5 s por um
                # "\n" que o digita() acabara de consumir - 5 s POR LINHA.)
                digita(s, linha + "\r")
            print("\n[basic] programa digitado. Rodando:\n")
            digita(s, "RUN\r")

        print("\n[basic] o terminal e seu.")
        print("[basic]   Ctrl+C         interrompe o programa (break)")
        print("[basic]   Ctrl+C 2 vezes  encerra tudo")
        print("[basic]   LOAD \"/x.bas\" e SAVE \"/x.bas\" gravam em ./sdcard/\n")
        esp.serve(terminal=True)             # texto na tela + syscalls de arquivo
        return 0
    except KeyboardInterrupt:
        print("\n[basic] encerrado.")
        return 0
    finally:
        s.close()


if __name__ == "__main__":
    sys.exit(main())
