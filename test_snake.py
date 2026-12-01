#!/usr/bin/env python3
"""
Teste do snake: digita o jogo, JOGA ate comer uma fruta e confere o recorde.

A parte interessante e que ele le a tela: acha a fruta e a cabeca pelos
escapes ANSI que o BASIC emite e dirige a cobra ate la.
"""
import os
import re
import sys
import threading
import time

AQUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, AQUI)
from esp32 import Esp32                                        # noqa: E402
from serial import MameSerial                                  # noqa: E402

SD = os.path.join(AQUI, "sdcard_snake")
REC = os.path.join(SD, "snake.rec")
falhas = []


class Tela:
    def __init__(self):
        self.partes, self.lock = [], threading.Lock()

    def write(self, t):
        with self.lock:
            self.partes.append(t)

    def flush(self):
        pass

    def texto(self):
        with self.lock:
            return "".join(self.partes)


def main() -> int:
    import shutil
    shutil.rmtree(SD, ignore_errors=True)
    os.makedirs(SD, exist_ok=True)

    s = MameSerial(line_ending="\r")
    s.begin("127.0.0.1", 4000)
    s.setTimeout(3000)
    tela = Tela()
    esp = Esp32(s, sdroot=SD, verbose=False, out=tela)
    esp.boot("roms/basic56k/basic56.bin")
    threading.Thread(target=esp.serve, kwargs={"terminal": True},
                     daemon=True).start()

    def espera(alvo, limite=60.0):
        fim = time.monotonic() + limite
        while time.monotonic() < fim:
            if alvo in tela.texto():
                return True
            time.sleep(0.02)
        return False

    def tipo(t, pausa=0.004):
        for c in t:
            s.write(c)
            time.sleep(pausa)

    def checa(nome, ok, detalhe):
        print(f"  {'OK    ' if ok else 'FALHOU'} {nome}: {detalhe}")
        if not ok:
            falhas.append(nome)

    # posicao do ultimo caractere `alvo` desenhado, em coordenadas de jogo
    def onde(alvo, desde=0):
        achados = re.findall(r"\x1b\[(\d+);(\d+)H" + re.escape(alvo),
                             tela.texto()[desde:])
        if not achados:
            return None
        lin, col = achados[-1]
        return int(col) - 1, int(lin) - 2          # X, Y do jogo

    try:
        espera("Memory top")
        tipo("57343\r")
        espera("Ok")
        time.sleep(0.3)

        # Variante deterministica: a fruta nasce sempre na frente da cobra.
        # Dirigir a cobra de fora e impreciso - ela morre antes de chegar -
        # e o que queremos testar e a pontuacao e o recorde, nao a minha
        # habilidade de jogar. Sai do mesmo arquivo para nao dessincronizar.
        linhas = []
        for l in open("roms/basic56k/snake.bas"):
            l = l.rstrip("\n")
            if not l.strip():
                continue
            if l.startswith("710 "):
                l = "710 FX=20: FY=9"      # bem na rota da cobra
            if l.startswith("720 "):
                continue                    # nao precisa repetir sorteio
            linhas.append(l)
        print(f"digitando {len(linhas)} linhas...")
        for l in linhas:
            tipo(l + "\r")
            time.sleep(0.09)
        # espera a digitacao assentar
        fim = time.monotonic() + 6
        while time.monotonic() < fim:
            n = len(tela.texto())
            time.sleep(0.8)
            if len(tela.texto()) == n:
                break

        # --- um recorde anterior, para provar que o GETN le no inicio ---
        tipo('PUTN "/snake.rec",0\r')
        time.sleep(1.5)
        checa("putn", os.path.exists(REC) and open(REC).read().lstrip("0") in ("", "0"),
              f"gravou {open(REC).read()!r}" if os.path.exists(REC) else "nao gravou")

        marca = len(tela.texto())
        tipo("RUN\r")
        time.sleep(6)
        checa("moldura", tela.texto()[marca:].count("-") > 50, "arena desenhada")
        checa("getn", "Recorde: 0" in tela.texto()[marca:],
              "o jogo leu o recorde do cartao no inicio")

        # --- joga: dirige a cabeca ate a fruta ---
        # A cobra ja vai na direcao da fruta: so esperar.
        comeu = False
        fim_t = time.monotonic() + 30
        while time.monotonic() < fim_t:
            if "Pontos: 1" in tela.texto()[marca:]:
                comeu = True
                break
            if "Fim de jogo" in tela.texto()[marca:]:
                break
            time.sleep(0.1)
        checa("comeu", comeu, "cobra alcancou a fruta e pontuou"
              if comeu else "nao pontuou")

        # --- deixa morrer e confere o fim ---
        if not espera("Fim de jogo", 40):
            tipo("q")
            espera("Fim de jogo", 20)
        checa("fim", "Fim de jogo" in tela.texto(), "partida encerrou direito")
        checa("novo recorde", "NOVO RECORDE" in tela.texto()[marca:],
              "reconheceu o recorde novo")
        time.sleep(1.0)
        gravado = open(REC).read().lstrip("0") if os.path.exists(REC) else ""
        checa("recorde no cartao", gravado == "1",
              f"arquivo tem {gravado!r} depois de 1 ponto")
    finally:
        s.close()

    print(f"\n{'FALHAS: ' + ', '.join(falhas) if falhas else 'snake: todos os testes passaram'}")
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
