"""
Testes das chamadas de sistema da BIOS.

Para cada teste: monta um programa Z80, sobe o MAME, carrega o programa pelo
bootloader, deixa o esp32.py servir o protocolo e confere o resultado.

Uso:  python3 test_syscalls.py [nome_do_teste ...]
"""
import io
import os
import shutil
import socket
import subprocess
import sys
import threading
import time

AQUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, AQUI)
from esp32 import Esp32                     # noqa: E402
from serial import MameSerial               # noqa: E402

PORTA = 4123                                # porta propria, nao atrapalha o run.sh
SDROOT = os.path.join(AQUI, "sdcard_teste")
TESTES = []


def teste(fn):
    TESTES.append(fn)
    return fn


def monta(nome, fonte):
    """Escreve e monta um programa Z80; devolve o caminho do .bin."""
    asm = os.path.join(AQUI, "roms", "tests", nome + ".asm")
    binf = os.path.join(AQUI, "roms", "tests", nome + ".bin")
    with open(asm, "w") as f:
        f.write(fonte)
    r = subprocess.run(["pasmo", "--bin", asm, binf], capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(f"pasmo falhou em {nome}:\n{r.stdout}{r.stderr}")
    return binf


def roda(bin_path, segundos=4.0, entrada=None):
    """Sobe MAME + esp32, roda o programa e devolve (texto_impresso, esp)."""
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", PORTA))
    srv.listen(1)
    srv.close()          # so para garantir que a porta esta livre

    env = dict(os.environ)
    env.pop("DISPLAY", None)
    env.pop("WAYLAND_DISPLAY", None)
    env["SDL_VIDEODRIVER"] = "dummy"
    env["SDL_AUDIODRIVER"] = "dummy"

    S = MameSerial()
    pronto = threading.Event()
    threading.Thread(target=lambda: (S.begin("127.0.0.1", PORTA), pronto.set()),
                     daemon=True).start()
    time.sleep(0.4)

    mame = subprocess.Popen(
        [os.path.join(AQUI, "8bits"), "8bits_56k", "-rompath", "roms",
         "-video", "none", "-sound", "none",
         "-rs232a", "null_modem", "-bitb", f"socket.127.0.0.1:{PORTA}"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env, cwd=AQUI)

    buf = io.StringIO()
    esp = Esp32(S, sdroot=SDROOT, verbose=False, out=buf)
    try:
        pronto.wait(10)
        esp.boot(bin_path)
        if entrada:
            S.write(entrada)
        t = threading.Thread(target=esp.serve, daemon=True)
        t.start()
        t.join(segundos)
    finally:
        mame.kill()
        mame.wait()
        S.close()
    return buf.getvalue(), esp


# ============================================================================
PRELUDIO = """
SYS_PRINT    EQU 0040h
SYS_GETCHAR  EQU 0043h
SYS_READFILE EQU 0046h
SYS_WRITEFL  EQU 0049h
SYS_DELETE   EQU 004Ch
SYS_COPY     EQU 004Fh
SYS_LIST     EQU 0052h
SYS_MKDIR    EQU 0055h
SYS_WIFION   EQU 0058h
SYS_TIMER    EQU 006Dh
             ORG 2000h
"""
FIM = """
fim:         jr  fim
"""


@teste
def t01_print():
    """01h: imprime uma string no terminal"""
    b = monta("t01", PRELUDIO + """
             ld  hl, msg
             call SYS_PRINT
""" + FIM + """
msg:         db  "SYSCALL 01h OK", 13, 10, 0
""")
    saida, _ = roda(b)
    assert "SYSCALL 01h OK" in saida, f"saida inesperada: {saida!r}"
    return "imprimiu a string pelo opcode 01h"


@teste
def t41_timer():
    """41h: le o timer de milissegundos"""
    b = monta("t41", PRELUDIO + """
             ld  de, buf
             call SYS_TIMER
             ld  hl, buf          ; algum dos 4 bytes tem de ser != 0
             ld  a, (hl)
             inc hl
             or  (hl)
             inc hl
             or  (hl)
             inc hl
             or  (hl)
             jr  z, zero
             ld  hl, okmsg
             call SYS_PRINT
""" + FIM + """
zero:        ld  hl, zmsg
             call SYS_PRINT
             jr  fim
okmsg:       db  "TIMER OK", 13, 10, 0
zmsg:        db  "TIMER ZERO", 13, 10, 0
buf:         ds  4
""")
    saida, _ = roda(b)
    assert "TIMER OK" in saida, f"saida: {saida!r}"
    return "timer devolveu 4 bytes com valor nao-nulo"


@teste
def t16_mkdir():
    """16h: cria diretorio"""
    b = monta("t16", PRELUDIO + """
             ld  hl, caminho
             call SYS_MKDIR
             jr  c, erro
             ld  hl, okmsg
             call SYS_PRINT
""" + FIM + """
erro:        ld  hl, errmsg
             call SYS_PRINT
             jr  fim
caminho:     db  "/novapasta", 0
okmsg:       db  "MKDIR OK", 13, 10, 0
errmsg:      db  "MKDIR ERRO", 13, 10, 0
""")
    saida, _ = roda(b)
    assert "MKDIR OK" in saida, f"saida: {saida!r}"
    assert os.path.isdir(os.path.join(SDROOT, "novapasta")), "pasta nao foi criada"
    return "pasta criada no cartao"


@teste
def t12_write():
    """12h: salva arquivo"""
    b = monta("t12", PRELUDIO + """
             ld  hl, caminho
             ld  de, dados
             ld  bc, 8
             call SYS_WRITEFL
             jr  c, erro
             ld  hl, okmsg
             call SYS_PRINT
""" + FIM + """
erro:        ld  hl, errmsg
             call SYS_PRINT
             jr  fim
caminho:     db  "/saida.txt", 0
dados:       db  "ESCRITO!"
okmsg:       db  "WRITE OK", 13, 10, 0
errmsg:      db  "WRITE ERRO", 13, 10, 0
""")
    saida, _ = roda(b)
    assert "WRITE OK" in saida, f"saida: {saida!r}"
    conteudo = open(os.path.join(SDROOT, "saida.txt"), "rb").read()
    assert conteudo == b"ESCRITO!", f"conteudo gravado: {conteudo!r}"
    return "arquivo gravado com o conteudo correto"


@teste
def t11_read():
    """11h: le arquivo"""
    with open(os.path.join(SDROOT, "leitura.txt"), "wb") as f:
        f.write(b"CONTEUDO-LIDO")
    b = monta("t11", PRELUDIO + """
             ld  hl, caminho
             ld  de, 3000h
             call SYS_READFILE
             jr  c, erro
             xor a                ; NUL ao final do que foi lido
             ld  (de), a
             ld  hl, 3000h
             call SYS_PRINT
             ld  hl, nl
             call SYS_PRINT
             ; BC tem de voltar com o TAMANHO. O laco de copia do rx_data
             ; decrementa BC ate zero - ja houve uma versao que devolvia
             ; sempre 0, e este teste nao percebia porque so olhava o
             ; conteudo. Foi assim que o LOAD do BASIC quebrou.
             ld  hl, -13          ; "CONTEUDO-LIDO" tem 13 bytes
             add hl, bc
             ld  a, h
             or  l
             ld  hl, lenok
             jr  z, diz_len
             ld  hl, lenruim
diz_len:     call SYS_PRINT
""" + FIM + """
erro:        ld  hl, errmsg
             call SYS_PRINT
             jr  fim
caminho:     db  "/leitura.txt", 0
nl:          db  13, 10, 0
errmsg:      db  "READ ERRO", 13, 10, 0
lenok:       db  "LEN-OK", 13, 10, 0
lenruim:     db  "LEN-RUIM", 13, 10, 0
""")
    saida, _ = roda(b)
    assert "CONTEUDO-LIDO" in saida, f"saida: {saida!r}"
    assert "LEN-OK" in saida, f"BC nao voltou com o tamanho: {saida!r}"
    return "conteudo e tamanho (BC) chegaram ao Z80"


@teste
def t15_list():
    """15h: lista diretorio"""
    b = monta("t15", PRELUDIO + """
             ld  hl, caminho
             ld  de, 3000h
             call SYS_LIST
             jr  c, erro
             xor a
             ld  (de), a
             ld  hl, 3000h
             call SYS_PRINT
             ld  hl, nl
             call SYS_PRINT
""" + FIM + """
erro:        ld  hl, errmsg
             call SYS_PRINT
             jr  fim
caminho:     db  "/", 0
nl:          db  13, 10, 0
errmsg:      db  "LIST ERRO", 13, 10, 0
""")
    saida, _ = roda(b)
    assert "leitura.txt" in saida and "|" in saida, f"saida: {saida!r}"
    return "listagem separada por '|' recebida"


@teste
def t14_copy():
    """14h: copia arquivo"""
    b = monta("t14", PRELUDIO + """
             ld  hl, orig
             ld  de, dest
             call SYS_COPY
             jr  c, erro
             ld  hl, okmsg
             call SYS_PRINT
""" + FIM + """
erro:        ld  hl, errmsg
             call SYS_PRINT
             jr  fim
orig:        db  "/leitura.txt", 0
dest:        db  "/copia.txt", 0
okmsg:       db  "COPY OK", 13, 10, 0
errmsg:      db  "COPY ERRO", 13, 10, 0
""")
    saida, _ = roda(b)
    assert "COPY OK" in saida, f"saida: {saida!r}"
    assert open(os.path.join(SDROOT, "copia.txt"), "rb").read() == b"CONTEUDO-LIDO"
    return "copia criada com o mesmo conteudo"


@teste
def t13_delete():
    """13h: apaga arquivo"""
    b = monta("t13", PRELUDIO + """
             ld  hl, alvo
             call SYS_DELETE
             jr  c, erro
             ld  hl, okmsg
             call SYS_PRINT
""" + FIM + """
erro:        ld  hl, errmsg
             call SYS_PRINT
             jr  fim
alvo:        db  "/copia.txt", 0
okmsg:       db  "DELETE OK", 13, 10, 0
errmsg:      db  "DELETE ERRO", 13, 10, 0
""")
    saida, _ = roda(b)
    assert "DELETE OK" in saida, f"saida: {saida!r}"
    assert not os.path.exists(os.path.join(SDROOT, "copia.txt")), "arquivo continua la"
    return "arquivo removido do cartao"


@teste
def t13_delete_erro():
    """13h: erro ao apagar arquivo inexistente"""
    b = monta("t13e", PRELUDIO + """
             ld  hl, alvo
             call SYS_DELETE
             jr  c, erro
             ld  hl, okmsg
             call SYS_PRINT
""" + FIM + """
erro:        ld  hl, errmsg
             call SYS_PRINT
             jr  fim
alvo:        db  "/nao-existe.txt", 0
okmsg:       db  "DELETE OK", 13, 10, 0
errmsg:      db  "DELETE ERRO", 13, 10, 0
""")
    saida, _ = roda(b)
    assert "DELETE ERRO" in saida, f"saida: {saida!r}"
    return "FFh virou carry=1 e o Z80 detectou o erro"


@teste
def t21_wifi():
    """21h: conecta ao WiFi"""
    b = monta("t21", PRELUDIO + """
             ld  hl, ssid
             ld  de, senha
             call SYS_WIFION
             jr  c, erro
             ld  hl, okmsg
             call SYS_PRINT
""" + FIM + """
erro:        ld  hl, errmsg
             call SYS_PRINT
             jr  fim
ssid:        db  "MinhaRede", 0
senha:       db  "segredo123", 0
okmsg:       db  "WIFI OK", 13, 10, 0
errmsg:      db  "WIFI ERRO", 13, 10, 0
""")
    saida, esp = roda(b)
    assert "WIFI OK" in saida, f"saida: {saida!r}"
    assert esp.wifi == "MinhaRede", f"ssid recebido: {esp.wifi!r}"
    return "SSID e senha chegaram separados por '|'"


@teste
def t02_getchar():
    """02h: recebe um caractere do terminal"""
    b = monta("t02", PRELUDIO + """
             call SYS_GETCHAR
             ld  (ch), a
             ld  hl, pre
             call SYS_PRINT
             ld  hl, ch
             call SYS_PRINT
             ld  hl, nl
             call SYS_PRINT
""" + FIM + """
pre:         db  "TECLA=", 0
ch:          db  0, 0
nl:          db  13, 10, 0
""")
    saida, _ = roda(b, entrada=b"Z")
    assert "TECLA=Z" in saida, f"saida: {saida!r}"
    return "caractere enviado pelo host chegou ao Z80"


if __name__ == "__main__":
    shutil.rmtree(SDROOT, ignore_errors=True)
    os.makedirs(SDROOT, exist_ok=True)
    alvos = sys.argv[1:]
    falhas = 0
    for fn in TESTES:
        if alvos and not any(a in fn.__name__ for a in alvos):
            continue
        nome = fn.__name__
        try:
            detalhe = fn()
            print(f"  OK   {nome:16} {fn.__doc__.strip()}  -> {detalhe}")
        except Exception as e:                           # noqa: BLE001
            falhas += 1
            print(f"  FALHA {nome:16} {fn.__doc__.strip()}\n        {e}")
    print(f"\n{len(TESTES) - falhas}/{len(TESTES)} testes passaram")
    sys.exit(1 if falhas else 0)
