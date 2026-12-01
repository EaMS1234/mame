"""Testa os comandos de rede e bluetooth do BASIC de ponta a ponta.

O TCP e real: sobe um servidor Python de verdade e confere se a mensagem
que o BASIC mandou chegou nele.
"""
import socket, sys, threading, time
sys.path.insert(0,"/home/vini/projetos/mame")
from esp32 import Esp32
from serial import MameSerial

PORTA_ALVO = 9123          # onde o nosso servidor escuta
PORTA_ESCUTA = 9124        # onde o TLISTEN vai abrir

recebido = []
srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("127.0.0.1", PORTA_ALVO)); srv.listen(2)
def servidor():
    while True:
        try: c,_ = srv.accept()
        except OSError: return
        with c:
            d = c.recv(1024)
            if d: recebido.append(d)
threading.Thread(target=servidor, daemon=True).start()

class Tela:
    def __init__(self): self.b=[]; self.l=threading.Lock()
    def write(self,t):
        with self.l: self.b.append(t)
    def flush(self): pass
    def t(self):
        with self.l: return "".join(self.b)

s=MameSerial(line_ending="\r"); s.begin("127.0.0.1",4000); s.setTimeout(3000)
tela=Tela(); esp=Esp32(s, verbose=True, out=tela)
esp.boot("roms/basic56k/basic56.bin")
threading.Thread(target=esp.serve, kwargs={"terminal":True}, daemon=True).start()
def espera(a,lim=40):
    f=time.monotonic()+lim
    while time.monotonic()<f:
        if a in tela.t(): return True
        time.sleep(0.02)
    return False
def tipo(t,p=0.004):
    for c in t: s.write(c); time.sleep(p)
espera("Memory top"); tipo("57343\r"); espera("Ok")
time.sleep(0.3)

falhas=[]
def checa(nome, ok, detalhe):
    print(f"  {'OK    ' if ok else 'FALHOU'} {nome}: {detalhe}")
    if not ok: falhas.append(nome)

def roda(cmd, pausa=2.0):
    m=len(tela.t()); tipo(cmd+"\r"); time.sleep(pausa)
    return tela.t()[m:].replace("\r","")

print("\n--- rede ---")
# 1. TSEND sem WiFi tem de falhar
out = roda(f'TSEND "antes","127.0.0.1",{PORTA_ALVO}')
checa("tsend sem wifi", "Erro" in out and not recebido,
      "recusado como esperado" if "Erro" in out else f"saida: {out!r}")

# 2. conecta
out = roda('WON "MinhaRede","senha123"')
checa("won", "Erro" not in out, f"aceito ({out.strip()!r})")

# 3. TSEND de verdade
n0=len(recebido)
out = roda(f'TSEND "ola z80","127.0.0.1",{PORTA_ALVO}', 3.0)
time.sleep(0.6)
chegou = recebido[n0:] if len(recebido)>n0 else []
checa("tsend com wifi", chegou and b"ola z80" in chegou[0],
      f"servidor recebeu {chegou[0]!r}" if chegou else f"nada chegou; saida {out!r}")

# 4. TLISTEN abre socket de verdade
out = roda(f'TLISTEN {PORTA_ESCUTA}')
aberto=False
try:
    with socket.create_connection(("127.0.0.1", PORTA_ESCUTA), timeout=2) as c:
        c.sendall(b"pacote de fora"); aberto=True
except OSError as e:
    out += f" [conexao falhou: {e}]"
time.sleep(0.5)
checa("tlisten", aberto, "consegui conectar na porta aberta pelo BASIC"
      if aberto else f"porta nao abriu; {out!r}")

# 5. TSTOP fecha
roda("TSTOP")
time.sleep(0.9)
fechou=False
try:
    socket.create_connection(("127.0.0.1", PORTA_ESCUTA), timeout=1).close()
except OSError:
    fechou=True
checa("tstop", fechou, "porta recusa conexao depois do TSTOP")

# 6. WOFF volta a barrar
roda("WOFF")
n1=len(recebido)
out = roda(f'TSEND "depois","127.0.0.1",{PORTA_ALVO}')
checa("woff", "Erro" in out and len(recebido)==n1, "TSEND bloqueado de novo")

print("\n--- bluetooth ---")
out = roda('BTON "meufone"')
checa("bton", "Erro" not in out, f"aceito ({out.strip()!r})")
out = roda("BTOFF")
checa("btoff", "Erro" not in out, "desligado")

srv.close(); s.close()
print(f"\n{'FALHAS: '+', '.join(falhas) if falhas else 'todos os testes de rede passaram'}")
