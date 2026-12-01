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
import socket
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

# Com o RST 08h enquadrado (ver bios_putchar), TODO byte que vem do Z80 e
# protocolo: o texto chega como syscall 01h, um caractere por vez. Nao ha
# mais o que desambiguar, e os opcodes de rede voltam a funcionar.
#
# Antes disso existia aqui uma lista de "opcodes seguros" - so os abaixo de
# 20h - porque os de rede batem em ASCII imprimivel: '"' e 22h, 'A' e 41h.
# Digitar uma aspa derrubava o terminal. Era remendo, nao solucao.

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

    # -------------------------------------------------------------- rede
    def _abre_escuta(self, porta):
        """Abre um socket de escuta de verdade e guarda o que chegar.

        O protocolo preve avisar o Z80 por CALL (HL) quando chega pacote,
        mas a BIOS nao implementa isso - depende de interrupcao, e elas
        estao desligadas. Entao o que chega fica aqui, e nao ha opcode para
        o Z80 vir buscar. Abrir a porta funciona; receber, nao.
        """
        self._fecha_escuta()
        srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        srv.bind(("0.0.0.0", porta))
        srv.listen(1)
        # Timeout no accept para a thread acordar sozinha e checar se ainda
        # deve viver. Fechar o socket de outra thread enquanto esta aqui
        # bloqueada e corrida: o descritor some, mas a chamada pode nao
        # acordar - e a porta fica presa.
        srv.settimeout(0.3)
        self.escuta = srv
        self.recebido = bytearray()

        def aceita():
            while self.escuta is srv:
                try:
                    conn, _ = srv.accept()
                except socket.timeout:
                    continue
                except OSError:
                    return
                with conn:
                    while True:
                        d = conn.recv(1024)
                        if not d:
                            break
                        self.recebido.extend(d)
                        self.log(f"TCP recebeu {d!r} (sem opcode para entregar ao Z80)")

        threading.Thread(target=aceita, daemon=True).start()

    def _fecha_escuta(self):
        srv, self.escuta = getattr(self, "escuta", None), None
        if srv:
            try:
                srv.close()
            except OSError:
                pass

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

        # setraw desliga TAMBEM o processamento de SAIDA (OPOST), e ai um
        # "\n" sozinho nao vira "\r\n": o texto sai em escada, cada linha
        # comecando onde a anterior terminou, e o cursor acaba na margem
        # direita. Dai o que voce digita aparece torto.
        #
        # Queremos entrada bruta (sem eco, sem buffer de linha, Ctrl+C
        # passando para o Z80) mas saida normal. Entao religamos OPOST.
        agora = termios.tcgetattr(fd)
        agora[1] |= termios.OPOST | termios.ONLCR
        termios.tcsetattr(fd, termios.TCSADRAIN, agora)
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
            if op in BINARIOS:
                payload = self._le_binario(op)
            else:
                payload = self._rx_until_eot()
            if terminal and op != 0x01:
                # Registra os pedidos, mas NUNCA o 01h: com o RST 08h
                # enquadrado, ele e um por caractere impresso. Logar cada um
                # inunda a tela e, pior, deixa o host tao lento que o buffer
                # do socket estoura e BYTES SE PERDEM - quadros chegam
                # colados, do tipo [01h]'u'[01h]'a'[04h].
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
            self.log("wifi desconectado")
            self.wifi = None

        elif op == 0x23:                                # abrir socket TCP
            # Socket de VERDADE. No ESP32 real e o mesmo: a diferenca e que
            # aqui quem tem a pilha de rede e o PC.
            porta = p
            if not self.wifi:
                self.log("23h recusado: sem wifi")
                self.s.write(ERRO)
            else:
                try:
                    self._abre_escuta(porta)
                    self.log(f"socket TCP escutando na porta {porta}")
                    self.s.write(OK)
                except OSError as e:
                    self.log(f"23h falhou: {e}")
                    self.s.write(ERRO)

        elif op == 0x24:                                # fechar socket TCP
            self._fecha_escuta()
            self.log("socket TCP fechado")

        elif op == 0x25:                                # enviar TCP
            ip, porta, texto = p
            destino = ".".join(map(str, ip))
            if not self.wifi:
                self.log("25h recusado: sem wifi")
                self.s.write(ERRO)
            else:
                try:
                    with socket.create_connection((destino, porta), timeout=3) as c:
                        c.sendall(texto)
                    self.log(f"TCP -> {destino}:{porta} {texto!r}")
                    self.s.write(OK)
                except OSError as e:
                    self.log(f"TCP -> {destino}:{porta} falhou: {e}")
                    self.s.write(ERRO)

        elif op == 0x31:                                # bluetooth on
            # Nao ha bluetooth para emular num PC sem radio pareado. Aceitamos
            # e registramos; no ESP32 real e aqui que entra a pilha BT.
            self.bt = p.decode("latin-1")
            self.log(f"bluetooth: {self.bt}")
            self.s.write(OK)

        elif op == 0x32:                                # bluetooth off
            self.log("bluetooth desligado")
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
