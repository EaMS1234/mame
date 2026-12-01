#!/usr/bin/env python3
"""
Teste de ponta a ponta do LOAD e do SAVE no BASIC.

Sobe o BASIC no MAME, digita um programa, grava com SAVE, limpa com NEW,
recarrega com LOAD e roda - conferindo o arquivo no "cartao" a cada passo.

    python3 test_basic.py        (o run-basic-test.sh sobe o MAME antes)
"""
import os
import shutil
import sys
import threading
import time

AQUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, AQUI)
from esp32 import Esp32                                        # noqa: E402
from serial import MameSerial                                  # noqa: E402

SD = os.path.join(AQUI, "sdcard_basic")
PROG = ['10 PRINT "OI DO LOAD"', '20 FOR I=1 TO 3', '30 PRINT I*I', '40 NEXT I']
falhas = []


class Captura:
    """Recebe a saida do BASIC: mostra na tela e guarda para as assercoes."""

    def __init__(self):
        self.buf = []
        self.lock = threading.Lock()

    def write(self, t):
        with self.lock:
            self.buf.append(t)
        sys.stdout.write(t)

    def flush(self):
        sys.stdout.flush()

    def texto(self):
        with self.lock:
            return "".join(self.buf)


def main() -> int:
    shutil.rmtree(SD, ignore_errors=True)
    os.makedirs(SD, exist_ok=True)

    s = MameSerial(line_ending="\r")
    s.begin("127.0.0.1", 4000)
    s.setTimeout(3000)
    cap = Captura()
    esp = Esp32(s, sdroot=SD, verbose=True, out=cap)

    def espera_direto(alvo, limite=40.0):
        # Com o RST 08h enquadrado, nao existe mais texto cru no fio: ate o
        # "Memory top?" chega como syscall 01h. Entao esperamos sobre o que
        # o Esp32 ja decodificou, e nao sobre os bytes da serial.
        alvo = alvo.decode() if isinstance(alvo, bytes) else alvo
        fim = time.monotonic() + limite
        while time.monotonic() < fim:
            if alvo in cap.texto():
                return True
            time.sleep(0.02)
        return False

    def digita(texto, pausa=0.004):
        for ch in texto:
            s.write(ch)
            time.sleep(pausa)

    def espera_texto(alvo, limite=25.0):
        fim = time.monotonic() + limite
        while time.monotonic() < fim:
            if alvo in cap.texto():
                return True
            time.sleep(0.02)
        return False

    def checa(nome, cond, detalhe):
        print(f"\n  {'OK  ' if cond else 'FALHOU'} {nome}: {detalhe}")
        if not cond:
            falhas.append(nome)

    try:
        esp.boot("roms/basic56k/basic56.bin")
        threading.Thread(target=esp.serve, kwargs={"terminal": True},
                         daemon=True).start()
        if not espera_direto(b"Memory top"):
            print("sem prompt de memoria"); return 1
        digita("57343\r")
        if not espera_direto(b"Ok"):
            print("BASIC nao ficou pronto"); return 1

        time.sleep(0.3)

        # --- digita o programa ---
        for linha in PROG:
            digita(linha + "\r")
            time.sleep(0.25)

        # --- diagnostico: LIST na tela antes de gravar ---
        marca = len(cap.texto())
        digita("LIST\r")
        time.sleep(2.0)
        na_tela = cap.texto()[marca:]
        print("\n  --- LIST na tela (repr) ---")
        print("  " + repr(na_tela))
        checa("list", "10 PRINT" in na_tela,
              "LIST mostra os numeros de linha corretos")

        # --- SAVE ---
        digita('SAVE "/prog.bas"\r')
        espera_texto("Gravado", 20)
        caminho = os.path.join(SD, "prog.bas")
        existe = os.path.isfile(caminho)
        conteudo = open(caminho, encoding="latin-1").read() if existe else ""
        checa("save", existe and "PRINT" in conteudo and "NEXT" in conteudo,
              f"arquivo de {len(conteudo)} bytes gravado no cartao")
        if existe:
            print("  --- conteudo do arquivo ---")
            for l in conteudo.splitlines():
                print("  | " + l)

        # --- NEW apaga o programa ---
        digita("NEW\r")
        time.sleep(0.4)
        marca = len(cap.texto())
        digita("LIST\r")
        time.sleep(1.5)
        depois = cap.texto()[marca:]
        checa("new", "PRINT" not in depois, "LIST vazio depois do NEW")

        # --- LOAD traz de volta ---
        # O LOAD nao ecoa as linhas na tela (ele as entrega direto ao
        # interpretador), entao conferimos pelo LIST depois.
        digita('LOAD "/prog.bas"\r')
        time.sleep(4.0)
        marca = len(cap.texto())
        digita("LIST\r")
        time.sleep(2.5)
        volta = cap.texto()[marca:]
        print("\n  --- LIST depois do LOAD (repr) ---")
        print("  " + repr(volta))
        checa("load", "10 PRINT" in volta and "40 NEXT" in volta,
              "as 4 linhas voltaram do cartao")

        # --- e roda ---
        marca = len(cap.texto())
        digita("RUN\r")
        time.sleep(2.5)
        saida = cap.texto()[marca:]
        checa("run", "OI DO LOAD" in saida and " 9" in saida,
              "programa recarregado executou (1, 4, 9)")

    finally:
        s.close()

    print(f"\n{'FALHAS: ' + ', '.join(falhas) if falhas else 'todos os testes passaram'}")
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
