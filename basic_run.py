#!/usr/bin/env python3
"""
Carrega o BASIC, digita um programa .bas nele e devolve o terminal para voce.

    python3 basic_run.py                          # so o BASIC, interativo
    python3 basic_run.py roms/basic56k/calc.bas   # digita o programa e roda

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

import threading

from esp32 import Esp32
from serial import MameSerial

IMAGEM = "roms/basic56k/basic56.bin"
PORTA = 4000

# Resposta ao "Memory top?" do BASIC.
#
# Por padrao (Enter) o BASIC varre a RAM e usa ate $FFFF, com a pilha descendo
# do topo. O buffer de arquivo do LOAD/SAVE mora em $E000-$FEFF, dentro dessa
# faixa. Limitando o BASIC a $DFFF (57343) os dois nunca se encontram.
TOPO_MEMORIA = "57343"


def digita(s, texto, tela, limite=1.0):
    """Envia caractere por caractere, esperando o ECO de cada um.

    O eco e o unico controle de fluxo que existe nesta serial: ele so chega
    depois que o Z80 processou o caractere anterior. Sem ele, mandar as
    cegas a cada 3 ms perde bytes quando o BASIC demora um pouco mais - e
    uma linha entra como "72" em vez de "720", ou um DIM se duplica.

    Nao lemos a serial aqui: quem le e o serve() do Esp32, numa thread. Se
    as duas lessem, roubariam bytes uma da outra. Entao esperamos sobre o
    texto que o serve() ja decodificou.
    """
    for ch in texto:
        antes = len(tela.texto())
        s.write(ch)
        fim = time.monotonic() + limite
        while len(tela.texto()) == antes and time.monotonic() < fim:
            time.sleep(0.001)


class Tela:
    """Recebe o texto que o Esp32 decodifica e deixa esperar por trechos."""

    def __init__(self):
        self.partes = []

    def write(self, t):
        self.partes.append(t)
        sys.stdout.write(t)
        sys.stdout.flush()

    def flush(self):
        sys.stdout.flush()

    def texto(self):
        return "".join(self.partes)

    def espera(self, alvo, limite=40.0):
        fim = time.monotonic() + limite
        while time.monotonic() < fim:
            if alvo in self.texto():
                return True
            time.sleep(0.02)
        return False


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
        tela = Tela()
        esp = Esp32(s, verbose=True, out=tela)
        esp.boot(IMAGEM)                     # banner + upload da imagem

        # Quem prepara a maquina roda numa thread; o serve() fica na THREAD
        # PRINCIPAL. Isso importa: e o serve() que poe o terminal em modo
        # bruto e o restaura no finally. Em thread daemon o finally nunca
        # roda, e o terminal ficaria mudo depois de sair.
        def prepara():
            tela.espera("Memory top")
            digita(s, TOPO_MEMORIA + "\r", tela)
            tela.espera("Ok")
            if linhas:
                print(f"\n[basic] digitando {programa} ({len(linhas)} linhas)...")
                for linha in linhas:
                    digita(s, linha + "\r", tela)
                print("\n[basic] programa digitado. Rodando:\n")
                digita(s, "RUN\r", tela)
            print("\n[basic] o terminal e seu.")
            print("[basic]   Ctrl+C          interrompe o programa (break)")
            print("[basic]   Ctrl+C 2 vezes  encerra tudo")
            print("[basic]   LOAD \"/x.bas\" e SAVE \"/x.bas\" gravam em ./sdcard/\n")

        threading.Thread(target=prepara, daemon=True).start()
        esp.serve(terminal=True)             # bloqueia ate o duplo Ctrl+C
        return 0
    except KeyboardInterrupt:
        print("\n[basic] encerrado.")
        return 0
    finally:
        s.close()


if __name__ == "__main__":
    sys.exit(main())
