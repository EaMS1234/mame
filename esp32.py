"""
Emulador do ESP32: fala o protocolo do Protocolo.pdf com o Z80 rodando no MAME.

Faz dois papeis, em sequencia:
  1. Host do bootloader: responde ao banner 10h "/boot.bin" e envia a imagem
     em pacotes de 3 bytes com eco (mesmo formato do serial.py).
  2. Servidor de chamadas de sistema: le [opcode][payload][EOT] e responde.

O "cartao SD" e o diretorio ./sdcard/.

Uso:  python3 esp32.py roms/meuprog.bin
"""
import os
import shutil
import struct
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from serial import MameSerial, prepare_payload, wait_for_banner  # noqa: E402

EOT = 0x04
SEP = 0x7C
OK = b"\x00"
ERRO = b"\xFF"

SDROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "sdcard")

# Opcodes cujo payload NAO pode ser lido "ate o EOT", porque contem bytes
# binarios que podem valer 04h. Cada um tem o seu proprio enquadramento.
BINARIOS = {0x12, 0x23, 0x25}

# Opcodes que podem conviver com saida de TEXTO no mesmo fio.
#
# O protocolo tem um furo: os opcodes de rede e bluetooth colidem com ASCII
# imprimivel - 21h e '!', 22h e '"', 23h e '#', 24h e '$', 25h e '%',
# 31h e '1', 32h e '2', 41h e 'A'. Enquanto o Z80 so falava o protocolo isso
# nao aparecia, porque TUDO era opcode. Mas o BASIC escreve texto cru pela
# serial (RST 08h) e tambem usa LOAD/SAVE: no mesmo fio, 'A' seria lido como
# "leia o timer".
#
# Os opcodes abaixo de 20h sao seguros, porque sao caracteres de controle que
# nenhum programa normal imprime (CR, LF, BS e BEL nao estao entre eles).
# Entao no modo terminal servimos so estes - que por sorte incluem tudo que o
# LOAD e o SAVE precisam - e tratamos qualquer outro byte como texto.
SEGUROS = {0x01, 0x02, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16}

INTR = "\x03"      # Ctrl+C
INTR_SAIR = 1.5    # dois Ctrl+C dentro deste intervalo encerram


class Esp32:
    def __init__(self, serial, sdroot=SDROOT, verbose=True, out=None):
        self.s = serial
        self.out = out if out is not None else sys.stdout
        self.sdroot = sdroot
        self.verbose = verbose
        self.t0 = time.monotonic()
        self.wifi = None
        self.tcp_ports = set()
        self.bt = None
        os.makedirs(self.sdroot, exist_ok=True)

    # ---------------------------------------------------------------- util
    def log(self, *a):
        if self.verbose:
            # "\r\n" e nao "\n": em modo bruto o terminal nao converte, e sem
            # o retorno de carro as linhas saem em escada.
            sys.stdout.write("[esp32] " + " ".join(str(x) for x in a) + "\r\n")
            sys.stdout.flush()

    def _rx(self, n=1):
        """Le exatamente n bytes, bloqueando."""
        buf = bytearray()
        while len(buf) < n:
            if not self.s.is_connected:
                raise ConnectionError("MAME desconectou")
            got = self.s.readBytes(n - len(buf))
            buf.extend(got)
        return bytes(buf)

    def _rx_until_eot(self):
        buf = bytearray()
        while True:
            b = self._rx(1)[0]
            if b == EOT:
                return bytes(buf)
            buf.append(b)

    def _caminho(self, rel):
        """Resolve um caminho do Z80 dentro do sdroot, sem deixar escapar."""
        rel = rel.decode("latin-1") if isinstance(rel, bytes) else rel
        p = os.path.normpath(os.path.join(self.sdroot, rel.lstrip("/")))
        if not (p == self.sdroot or p.startswith(self.sdroot + os.sep)):
            raise ValueError(f"caminho fora do cartao: {rel}")
        return p

    def _responde_dados(self, dados: bytes):
        """Resposta de 11h/15h: 00h + tamanho (4 bytes LE) + bytes."""
        self.s.write(OK + struct.pack("<I", len(dados)) + dados)

    # ------------------------------------------------------------ bootload
    def boot(self, bin_path):
        payload = prepare_payload(bin_path)
        if not wait_for_banner(self.s, b"\x10/boot.bin", timeout_s=15.0):
            raise RuntimeError("banner do bootloader nao chegou")
        self.log(f"banner recebido; enviando {bin_path} ({len(payload)} bytes)")
        for off, b in enumerate(payload):
            pkt = struct.pack("<HB", off, b)
            self.s.write(pkt)
            # Com a BIOS atual o eco sai completo tambem no ultimo pacote,
            # entao lemos todos: nada de descartar buffer (um flush() aqui
            # engoliria a primeira saida do programa carregado).
            eco = self.s.readBytes(3)
            if eco != pkt:
                raise RuntimeError(
                    f"eco divergente em 0x{off:04X}: "
                    f"enviado {pkt.hex(' ')}, recebido {eco.hex(' ')}"
                )
        self.log("imagem carregada; Z80 executando a partir de $2000")

    # ------------------------------------------------------------ teclado
    def _modo_bruto(self):
        """Coloca o terminal em modo bruto, como o minicom faz.

        Sem isto a experiencia fica confusa por dois motivos:
          - ECO DUPLO: o terminal mostra o que voce digita, e o Z80 ecoa de
            novo. Tudo aparece duas vezes.
          - BUFFER DE LINHA: o input() do Python so entrega a linha depois do
            Enter, entao o que voce digita nao aparece ao lado do prompt.

        Em modo bruto cada tecla sai na hora e o terminal nao ecoa nada: o
        unico eco e o do Z80, que e o comportamento certo de uma serial.
        Tambem significa que o apagar (backspace) passa a ser tratado pelo
        BASIC, que sabe fazer isso.
        """
        if not sys.stdin.isatty():
            return None                 # entrada redirecionada (testes)
        try:
            import termios
            import tty
        except ImportError:
            return None
        fd = sys.stdin.fileno()
        antes = termios.tcgetattr(fd)
        tty.setraw(fd)
        return (termios, fd, antes)

    def _restaura(self, estado):
        if estado:
            termios, fd, antes = estado
            termios.tcsetattr(fd, termios.TCSADRAIN, antes)

    def _teclado(self, bruto):
        """Manda para o Z80 o que for digitado aqui."""
        if not bruto:
            # Modo linha: entrada redirecionada ou terminal indisponivel.
            # Mantem o ritmo manual, porque nao existe controle de fluxo na
            # serial - despejar a linha inteira a 115200 estoura o buffer do
            # SIO antes que o Z80 a 3,6 MHz consiga consumir.
            while self.s.is_connected:
                try:
                    linha = input()
                except EOFError:
                    return
                for ch in linha + "\r":
                    if not self.s.is_connected:
                        return
                    self.s.write(ch)
                    time.sleep(0.003)
            return

        ultimo_intr = 0.0
        while self.s.is_connected:
            ch = sys.stdin.read(1)
            if not ch:
                return
            if ch == INTR:
                # Ctrl+C sozinho = break do BASIC (interrompe o programa e
                # devolve o "Ready"). Dois seguidos = encerrar.
                #
                # Nao use Ctrl+] nem outra combinacao exotica: num terminal
                # dentro de uma IDE elas sao atalhos da IDE e nunca chegam
                # aqui. Ctrl+C chega sempre, e martelar Ctrl+C encerra - que
                # e o que todo mundo faz por reflexo.
                agora = time.monotonic()
                if agora - ultimo_intr < INTR_SAIR:
                    self.out.write("\r\n[esp32] encerrando\r\n")
                    self.out.flush()
                    self.s.close()
                    return
                ultimo_intr = agora
                self.s.write(ch)
                continue
            if ch == "\n":              # Enter -> CR, que e o que o BASIC quer
                ch = "\r"
            self.s.write(ch)

    # -------------------------------------------------------------- servir
    def serve(self, terminal=False):
        """Atende o protocolo. Com terminal=True, bytes que nao sao opcode
        seguro viram texto na tela e o teclado vai para o Z80."""
        bruto = None
        if terminal:
            bruto = self._modo_bruto()
            if bruto:
                self.log("Ctrl+C interrompe o programa; Ctrl+C duas vezes encerra")
            threading.Thread(target=self._teclado, args=(bruto,),
                             daemon=True).start()
        try:
            self._serve_laco(terminal)
        finally:
            self._restaura(bruto)

    def _serve_laco(self, terminal):
        while self.s.is_connected:
            op = self._rx(1)[0]
            if terminal and op not in SEGUROS:
                # flush a CADA caractere. O stdout do Python e bufferizado por
                # linha, entao sem isto o que voce digita fica preso ate o
                # Enter - a tela parece nao estar recebendo nada. Como o
                # terminal esta em modo bruto e nao ecoa, este e o UNICO eco
                # que existe: se ele atrasa, voce digita as cegas.
                self.out.write(chr(op))
                self.out.flush()
                continue
            if op in BINARIOS:
                payload = self._le_binario(op)
            else:
                payload = self._rx_until_eot()
            if terminal:
                # No modo terminal os opcodes sao raros (so LOAD/SAVE), entao
                # vale registrar cada um: e o unico sinal visivel de que o
                # programa falou com o cartao.
                self.log(f"opcode {op:02X}h payload={payload!r}")
            try:
                self.despacha(op, payload)
            except Exception as e:                      # noqa: BLE001
                self.log(f"opcode {op:02X}h falhou: {e}")
                self.s.write(ERRO)

    def _le_binario(self, op):
        if op == 0x12:                                  # path | len(4) | dados
            path = bytearray()
            while True:
                b = self._rx(1)[0]
                if b == SEP:
                    break
                path.append(b)
            (n,) = struct.unpack("<I", self._rx(4))
            dados = self._rx(n) if n else b""
            assert self._rx(1)[0] == EOT, "faltou EOT em 12h"
            return (bytes(path), dados)
        if op == 0x23:                                  # porta (2 bytes)
            porta = self._rx(2)
            assert self._rx(1)[0] == EOT, "faltou EOT em 23h"
            return struct.unpack("<H", porta)[0]
        if op == 0x25:                                  # ip(4) | porta(2) texto
            ip = self._rx(4)
            assert self._rx(1)[0] == SEP, "faltou '|' em 25h"
            (porta,) = struct.unpack("<H", self._rx(2))
            texto = self._rx_until_eot()
            return (ip, porta, texto)
        raise AssertionError(op)

    # ----------------------------------------------------------- despacho
    def despacha(self, op, p):
        if op == 0x01:                                  # imprimir
            self.out.write(p.decode("latin-1"))
            self.out.flush()

        elif op == 0x11:                                # ler arquivo
            with open(self._caminho(p), "rb") as f:
                dados = f.read()
            self.log(f"11h: {self._caminho(p)} -> {len(dados)} bytes")
            self._responde_dados(dados)

        elif op == 0x12:                                # salvar arquivo
            path, dados = p
            alvo = self._caminho(path)
            os.makedirs(os.path.dirname(alvo) or ".", exist_ok=True)
            with open(alvo, "wb") as f:
                f.write(dados)
            self.s.write(OK)

        elif op == 0x13:                                # apagar
            alvo = self._caminho(p)
            shutil.rmtree(alvo) if os.path.isdir(alvo) else os.remove(alvo)
            self.s.write(OK)

        elif op == 0x14:                                # copiar
            orig, dest = p.split(bytes([SEP]), 1)
            o, d = self._caminho(orig), self._caminho(dest)
            os.makedirs(os.path.dirname(d) or ".", exist_ok=True)
            if os.path.isdir(o):
                shutil.rmtree(d, ignore_errors=True)
                shutil.copytree(o, d)
            else:
                shutil.copyfile(o, d)
            self.s.write(OK)

        elif op == 0x15:                                # listar
            nomes = sorted(os.listdir(self._caminho(p)))
            self._responde_dados("|".join(nomes).encode("latin-1"))

        elif op == 0x16:                                # criar diretorio
            os.makedirs(self._caminho(p), exist_ok=True)
            self.s.write(OK)

        elif op == 0x21:                                # wifi on
            ssid, senha = p.split(bytes([SEP]), 1)
            self.wifi = ssid.decode("latin-1")
            self.log(f"wifi conectado: {self.wifi}")
            self.s.write(OK)

        elif op == 0x22:                                # wifi off
            self.wifi = None

        elif op == 0x23:                                # abrir socket TCP
            self.tcp_ports.add(p)
            self.log(f"socket TCP aberto na porta {p}")
            self.s.write(OK)

        elif op == 0x24:                                # fechar socket TCP
            self.tcp_ports.clear()

        elif op == 0x25:                                # enviar TCP
            ip, porta, texto = p
            self.log(f"TCP -> {'.'.join(map(str, ip))}:{porta} {texto!r}")
            self.s.write(OK if self.wifi else ERRO)

        elif op == 0x31:                                # bluetooth on
            self.bt = p.decode("latin-1")
            self.s.write(OK)

        elif op == 0x32:                                # bluetooth off
            self.bt = None

        elif op == 0x41:                                # timer
            ms = int((time.monotonic() - self.t0) * 1000) & 0xFFFFFFFF
            self.s.write(struct.pack("<I", ms))

        else:
            raise ValueError(f"opcode desconhecido {op:02X}h")


if __name__ == "__main__":
    bin_path = sys.argv[1] if len(sys.argv) > 1 else "roms/hello.bin"
    S = MameSerial()
    S.begin("127.0.0.1", 4000)
    S.setTimeout(2000)
    esp = Esp32(S)
    try:
        esp.boot(bin_path)
        esp.serve()
    except (KeyboardInterrupt, ConnectionError):
        pass
    finally:
        S.close()
