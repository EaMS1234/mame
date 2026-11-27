# Entrega para o hardware

Tudo que sai do PC e vai para a placa. Siga na ordem — cada passo valida o
anterior, e se algo falhar voce sabe exatamente onde.

Esta pasta e **gerada**: se recompilar a BIOS ou o BASIC, rode
`./build-entrega.sh` na raiz do projeto para refazê-la.

---

## Passo 0 — material

- Gravador de EEPROM (para o chip da ROM)
- Cartao SD, formatado em **FAT32**
- Arduino IDE com suporte a ESP32:
  - **Arquivo > Preferencias > URLs adicionais:**
    `https://espressif.github.io/arduino-esp32/package_esp32_index.json`
  - **Ferramentas > Placa > Gerenciador de placas** → instale **esp32**
  - **Ferramentas > Placa** → a sua (ex.: *ESP32 Dev Module*)

Nenhuma biblioteca a instalar: `SD` e `SPI` ja vem com o core.

---

## Passo 1 — gravar a EEPROM

```
eeprom/bios_x32_115200.bin      <<< grave ESTA
eeprom/bios_x64_115200.bin          reserva, ver abaixo
```

Sao a **mesma BIOS**, diferindo em **um unico byte**: o divisor do clock do
SIO. O baud nao e um numero que se escreve num registrador — ele sai de
`clock nos pinos TxCA/RxCA / divisor do WR4`:

| imagem | divisor | da 115200 se o clock do SIO for |
|---|---|---|
| `bios_x32_115200.bin` | x32 | **3,6864 MHz** |
| `bios_x64_115200.bin` | x64 | **7,3728 MHz** |

Ninguem confirmou na placa qual clock chega ao SIO, e trocar isso exige
recompilar com o pasmo — coisa que nao se faz na bancada. Por isso as duas
vao prontas.

**Comece pela `x32`.** O Passo 2 diz se era a certa.

O `bios.asm` e o fonte, so para referencia. Isto se faz **uma vez**: dai em
diante tudo muda pelo cartao SD.

## Passo 2 — testar se a placa esta viva

```
esp32_teste/esp32_teste.ino
```

Carregue **este** sketch, nao o firmware. Ele nao carrega programa nenhum:
so escuta o Z80 e procura o banner `10h` + `/boot.bin` que a BIOS manda ao
ligar.

Confira antes os pinos no topo do arquivo:

```cpp
static const int PINO_RX    = 16;   // entra o TxD do Z80
static const int PINO_TX    = 17;   // sai para o RxD do Z80
static const int PINO_RESET = -1;   // -1 = reset na mao
```

Abra o **Monitor Serial a 115200**. Dando certo:

```
[teste] BANNER RECEBIDO em 115200 baud.
        A placa esta boa: alimentacao, clock, EEPROM,
        decodificador, SIO, conversor de nivel e fiacao.
```

**Oito coisas validadas por um teste.** Se nao vier, o proprio sketch imprime
a lista do que verificar, e distingue "chegaram bytes mas embaralhados"
(problema de baud) de "silencio total" (alimentacao, clock ou ROM).

Ele tambem **varre varias taxas**. Se o banner aparecer em **230400** em vez
de 115200, o clock do SIO e 7,3728 MHz: **grave a `bios_x64_115200.bin`** e
volte ao Passo 2. Nao precisa compilar nada.

**Nao passe adiante enquanto este passo nao der certo.** Depois dele, so
sobra software.

---

## Passo 3 — preparar o cartao SD

Copie o **conteudo** de `cartao_sd/` para a raiz do cartao:

| arquivo | o que e |
|---|---|
| `boot.bin` | o **BASIC** (7943 bytes). O nome e obrigatorio: e o que a BIOS pede, literalmente |
| `calc.bas` | a calculadora |
| `demo.bas` | demonstracao de aritmetica, lacos e strings |

O cartao deve ficar assim:

```
/boot.bin
/calc.bas
/demo.bas
```

Nao ponha dentro de pasta.

---

## Passo 4 — gravar o firmware

```
esp32_firmware/esp32_firmware.ino
```

Os mesmos pinos do Passo 2, mais o do cartao:

```cpp
static const int PINO_CS = 5;    // chip select do SD
```

Ele se vira sozinho em tres situacoes que, de outro modo, exigiriam editar
codigo na bancada:

- **Baud** — procura o Z80 em 115200 e depois em 230400, e avisa qual achou.
- **Cartao falhou** — se o SD nao iniciar ou nao houver `/boot.bin`, ele
  carrega um programa de emergencia embutido que imprime `Hello do Z80!`.
  Se isso aparecer, estao provados BIOS, SIO, upload, eco e syscall — e
  sobra o cartao como unico suspeito.
- **"Memory top?"** — responde `57343` por voce. Respondendo Enter, o BASIC
  tomaria a RAM ate `$FFFF` e a pilha desceria em cima do buffer do
  LOAD/SAVE, corrompendo em silencio.

Ao ligar, o esperado no Monitor Serial:

```
[esp32] cartao SD ok
[esp32] procurando o Z80 em 115200 baud
[esp32] banner recebido em 115200 baud; enviando a imagem
[esp32] imagem carregada (7947 bytes); Z80 executando a partir de $2000

Z80 BASIC Ver 4.7b5
Copyright (C) 1978 Microsoft
Memory top?
[esp32] respondi 57343 ao "Memory top?"
40292 Bytes free
Ready
```

O upload demora uns **19 segundos** — sao 7947 pacotes, um por byte, cada um
com eco de confirmacao. E a velocidade real, nao e travamento.

## Passo 5 — a calculadora

No `Ready`, digite:

```basic
LOAD "/calc.bas"
RUN
```

E usar:

```
=== CALCULADORA Z80 ===
digite F em qualquer pergunta para sair

1o numero       ? 12
operacao + - * /? *
2o numero       ? 12

    12 * 12 = 144
```

Vale testar `10 / 4` (da `2.5` — tem ponto flutuante de verdade) e `7 / 0`
(o erro esta tratado).

Outros comandos no `Ready`:

| comando | faz |
|---|---|
| `LOAD "/demo.bas"` | carrega a outra demonstracao |
| `LIST` | mostra o programa |
| `SAVE "/meu.bas"` | grava no cartao |
| `NEW` | apaga da memoria |
| `10 PRINT "oi"` | digite linhas numeradas para escrever o seu |

**Ctrl+C** interrompe um programa que esta rodando.

---

## Se algo der errado

| sintoma | onde olhar |
|---|---|
| nada no monitor serial | Passo 2. Alimentacao, EEPROM, cristal, RX/TX trocados |
| lixo em vez de texto | baud. O Passo 2 descobre a taxa certa |
| `cartao SD nao inicializou` | fiacao do SPI e o `PINO_CS` |
| `nao achei /boot.bin` | o arquivo tem de estar na **raiz** e com esse nome |
| `falha de eco no offset ...` | ruido na serial. Protoboard: capacitor de 100nF em cada CI, e confira o terra |
| trava depois de um tempo | entrada solta no Z80. `WAIT`, `BUSRQ`, `NMI` e `INT` precisam de pull-up |

O `SOMAS.txt` tem o sha256 de cada arquivo, caso queira conferir se a copia
para o cartao saiu intacta.
