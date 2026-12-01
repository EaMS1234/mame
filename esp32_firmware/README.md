# Firmware do ESP32

Traducao do `esp32.py` (que roda contra o emulador) para Arduino/C++.
Se algo divergir, o `esp32.py` e a referencia — ele e testado.

## 1. Ligacao

A placa usa **Z80 SIO** (nao o 68B50 do esquematico original) e, pelas fotos,
**nao tem MAX232 nem DB9**. Os pinos TxD/RxD do SIO sao TTL de 5 V direto —
nao ha RS-232 no meio, entao **nao existe o risco de ±12 V**.

Resta a diferenca **5 V (SIO) × 3,3 V (ESP32)**, e a placa ja tem um modulo
**Level Converter** para isso.

```
SIO TxD ──[ Level Converter ]──► GPIO16 (RX do ESP32)
SIO RxD ◄──[ Level Converter ]── GPIO17 (TX do ESP32)
```

Confira no modulo:

| pino | vai em |
|---|---|
| **HV** | 5 V (lado do Z80) |
| **LV** | 3,3 V (lado do ESP32) |
| **GND** | terra comum dos dois |

**Erro classico:** deixar o `LV` sem os 3,3 V. O modulo nao conduz e o sintoma
("nao chega nada") parece defeito de software. Meca antes de culpar o firmware.

Confirme tambem **qual canal** do modulo esta em cada direcao.

Cartao SD por SPI; o chip select esta em `PINO_CS = 5`. Confira os tres pinos
no topo do `.ino` com quem montou a placa.

> Se um dia ligarem num DB9 com MAX232, ai sim: ±12 V queima o ESP32 na hora.
> Ligue sempre no lado TTL, antes do MAX232.

## 2. Arduino IDE

1. **Arquivo > Preferencias > URLs adicionais para gerenciadores de placas:**
   `https://espressif.github.io/arduino-esp32/package_esp32_index.json`
2. **Ferramentas > Placa > Gerenciador de placas** → instale **esp32**
3. **Ferramentas > Placa** → a sua (ex.: *ESP32 Dev Module*)
4. **Ferramentas > Porta** → a porta USB do ESP32
5. Abra `esp32_firmware.ino` e clique em **Carregar**

As bibliotecas `SD` e `SPI` ja vem com o core — nao precisa instalar nada.

## 3. Cartao SD

Formate em FAT32 e copie:

| de | para |
|---|---|
| `roms/basic56k/basic56.bin` | `/boot.bin`  ← **renomeie** |
| `roms/basic56k/calc.bas` | `/calc.bas` |

## 4. Ordem para ligar (evita debugar duas coisas juntas)

**Passo 1 — teste de sinal de vida.** Grave a `bios.bin` na EEPROM e carregue
o sketch **`esp32_teste/esp32_teste.ino`**, nao este. Ele nao carrega nada:
so escuta o Z80 e procura o banner `10h` + `/boot.bin`.

Se o banner aparecer, a placa inteira esta validada de uma vez — alimentacao,
clock, EEPROM, decodificador de enderecos, SIO, conversor de nivel, fiacao e
baud. E ele ainda **varre varias taxas** e diz qual funcionou, resolvendo a
duvida do clock do SIO (3,6864 ou 7,3728 MHz).

Se nao aparecer, ele imprime a lista do que verificar.

**Passo 2 —** so entao grave este firmware.

## 5. Uma limitacao que vem do protocolo

`MODO_TERMINAL = true` (padrao) serve apenas os opcodes abaixo de `20h`.
Motivo: os de rede, bluetooth e timer colidem com ASCII imprimivel — `21h` e
`!`, `41h` e `A`. Com o BASIC escrevendo texto cru pela mesma serial, um `A`
seria lido como "leia o timer".

Entao: **arquivos e terminal funcionam; rede, bluetooth e timer nao.** Para
programas em assembly que so falam o protocolo e nao imprimem texto, mude
para `false` e tudo funciona.

Resolver isso de verdade exige mudar o enquadramento do protocolo — e um dos
pontos a levar para a equipe.
