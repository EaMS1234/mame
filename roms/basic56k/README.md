# NASCOM MS BASIC 4.7c

Substitui o `roms/basic/`. Fonte: [feilipu/NASCOM_BASIC_4.7](https://github.com/feilipu/NASCOM_BASIC_4.7),
`rc2014_NascomBasic56k/bas56k.asm` — a versao canonica e mantida.

## Como montar e rodar

```bash
./build-basic56.sh                  # monta e se auto-verifica
BASIC=1 ./run.sh                    # sobe no emulador
```

Responda o `Memory top?` com **57343**. O firmware do ESP32 faz isso sozinho.

## A traducao e provada, nao estimada

O build monta **duas vezes**:

1. **prova** — o fonte puro, no endereco original, comparado byte a byte com
   o `rc2014_56k.hex` publicado pelo feilipu;
2. **imagem** — com os nossos comandos, relocada para `$2000`.

```
prova: 7578 bytes identicos ao rc2014_56k.hex oficial
```

Se alguem mexer no `traduz56.py` e quebrar a fidelidade, o build quebra.

## Por que nao vai para a EEPROM

O BASIC mora no cartao como `/boot.bin` e o bootloader da BIOS o carrega em
`$2000` a cada ligada. Gasta 8 KiB de RAM, mas atualizar passa a ser copiar
um arquivo — em vez de tirar o chip da placa e usar o gravador.

Funciona porque este BASIC ja fala a convencao da nossa BIOS:

| BASIC usa | BIOS fornece |
|---|---|
| `JP $0008` — envia o caractere em A | `bios_tx` |
| `RST 10H` — recebe um caractere em A | `bios_rx` |
| `RST 18H` — tem byte esperando? | `bios_status` |

O `int56k.asm` do upstream (driver de ACIA por interrupcao) **nao e usado**.

## Comandos do protocolo

O `Protocolo.pdf` lista 15 comandos. O `HLOAD` ja vem neste fonte — foi o
motivo de escolhe-lo. Os outros 14 estao no `basic56.asm`.

| comando | syscall | estado |
|---|---|---|
| `LOAD "/x.bas"` | 11h | testado |
| `SAVE "/x.bas"` | 12h | testado |
| `DELETE "/x"` | 13h | testado |
| `COPY "/a","/b"` | 14h | testado |
| `FILES "/"` | 15h | testado |
| `MKDIR "/d"` | 16h | testado |
| `HLOAD` | — | nativo do upstream |
| `WON "ssid","senha"` | 21h | escrito, sem teste |
| `WOFF` | 22h | escrito, sem teste |
| `TLISTEN porta` | 23h | escrito, sem teste |
| `TSTOP` | 24h | escrito, sem teste |
| `BTON "disp"` | 31h | escrito, sem teste |
| `BTOFF` | 32h | escrito, sem teste |
| `CD "/d"` | — | testado |
| `TSEND msg,ip,porta` | 25h | enquadramento conferido |

Os de rede nao tem teste porque **o firmware do ESP32 nao serve esses
opcodes** quando o terminal esta em uso: `21h` e `!`, `41h` e `A`, e por ai.
E o furo de enquadramento do protocolo, nao um defeito daqui.

`CD` e `TSEND` ficaram de fora por **falta de espaco** (ver abaixo). `CD`
precisaria guardar um diretorio corrente e prefixar caminhos; `TSEND`
precisaria converter `"1.2.3.4"` em 4 bytes. Os dois dao erro de sintaxe.

## Espaco

```
regiao de boot     16384      (era 8192)
BASIC puro          7578
tabelas e comandos   789
                  ------
sobra               8013
```

A regiao de boot foi de 8 para 16 KiB. O limite antigo nao era do hardware:
o bootloader calculava o endereco com `set 5,h`, que e um **OR** e nao uma
soma, entao so funcionava enquanto o offset cabia em 13 bits - e acima disso
gravava em endereco errado **em silencio**. Hoje soma de verdade.

A area de trabalho (`WRKSPC`) nao e mais um valor fixo: o `build-basic56.sh`
monta uma vez para medir o codigo e poe a area logo acima dele, arredondando
para 256 bytes. Assim crescer o BASIC nao desperdica RAM - com um valor fixo,
a regiao de 16 KiB custaria ate 8 KiB de memoria de programa.

### Sobre o CD

Nao ha syscall de "mudar diretorio": o prefixo e aplicado no Z80.

- `CD "/sub"` faz os caminhos relativos resolverem sob `/sub`
- caminho que comeca com `/` **ignora** o prefixo
- `CD ""` limpa

## Os arquivos

| arquivo | o que e |
|---|---|
| `bas56k_orig.asm` | fonte do feilipu, **intocado** |
| `traduz56.py` | z88dk -> pasmo, relocacao e comandos do protocolo |
| `basic56.asm` | `ORG $2000`, `WRKSPC $4000` e os 14 comandos |
| `rc2014_56k_oficial.hex` | referencia da prova de fidelidade |
| `nascom56.asm`, `basic56.bin`, `build/` | gerados |

Como no diretorio antigo, o fonte de terceiro fica intocado e todas as
nossas mudancas vivem em dois arquivos. Da para ver o que e nosso sem caçar
num diff de 200 KB, e da para atualizar o upstream sem perder o trabalho.

## O bug que esta port corrigiu

O `pasmo` avalia `-24-8` como `-(24-8)` = `0F0h`; o correto e `(-24)-8` =
`0E0h`. A unica ocorrencia esta no `CP -24-8` do `BNORM`, a deteccao de "o
numero e zero?" na normalizacao de ponto flutuante.

O sintoma visivel era o `LIST` imprimir `0` em todo numero de linha, mas o
`BNORM` e usado por **toda** a aritmetica. O `roms/basic/` antigo tem esse
bug; este nao.
