# NASCOM MS BASIC 4.7 como programa de boot

## Como rodar

```bash
BASIC=1 ./run.sh                      # so o BASIC, interativo
BASIC=roms/basic/demo.bas ./run.sh    # digita o programa e roda
./build-basic.sh                      # remonta (so se mexer no fonte)
```

Responda o `Memory top?` com **Enter** (autodetecta). Deve aparecer:

```
Z80 BASIC Ver 4.7b5
Copyright (C) 1978 Microsoft
48486 Bytes free
Ready
```

Ctrl+C encerra.

## Por que nao esta na ROM

O BASIC de prateleira para a configuracao de 56K ocupa **8154 dos 8192 bytes**
da ROM (38 bytes livres), tem codigo em `$0040` - onde fica a nossa tabela de
syscalls - e coloca a sua area de trabalho em `$2000`, exatamente onde o
`boot.bin` carrega. Nessa forma, BIOS e BASIC sao mutuamente exclusivos.

Carregando-o como `boot.bin` os dois convivem, porque o BASIC conversa com a
serial justamente pelos vetores que a BIOS oferece:

| BASIC usa | BIOS fornece |
|---|---|
| `JP $0008` - envia o caractere em A | `bios_tx` |
| `RST 10H` - recebe um caractere em A | `bios_rx` |
| `RST 18H` - tem byte esperando? (`RET Z`) | `bios_status` |

Nao e coincidencia: o `Protocolo.pdf` herdou essa convencao deste BASIC.

Relocado assim ele ainda fica **menor** (7405 bytes, 783 de folga na regiao de
boot) e com **mais** memoria livre que o original: 48486 bytes contra os 32382
da versao de 32K.

## O fonte

- `nascom_basic_orig.asm` - fonte do Grant Searle, intocado. Microsoft BASIC
  4.7 de 1978 para o NASCOM, com o codigo de monitor/teclado/video removido.
- `traduz.py` - converte para a sintaxe do pasmo. Sao 5 substituicoes: as
  diretivas `.BYTE/.WORD/.EQU/.ORG`, o prefixo hexadecimal `$`, e o rotulo
  `IF`, que colide com palavra reservada do pasmo.
- `basic.asm` - define `BASCLD = $2000` (o fonte deriva tudo disto) e inclui o
  fonte traduzido.
- `nascom_basic.asm`, `basic.bin` - gerados; nao edite.

## Limitacoes conhecidas

**Nao existe controle de fluxo na serial.** Digitando no terminal esta tudo
bem, mas **colar** um programa perde caracteres: a 115200 os bytes chegam mais
rapido do que o Z80 a 3,6 MHz consegue consumir, e o buffer do SIO estoura.
`PRINT 2+3` colado chega como `PRINT2`. Para carregar programas, use o cartao
SD em vez de colar.

**`PRINT FRE(0)` mostra -17050.** E um bug de 1978: o resultado e um inteiro de
16 bits com sinal, e 48486 nao cabe. O banner mostra o valor certo.

**`MONITR` (`JP $0000`) reinicia o bootloader.** No BASIC original isso caia no
monitor da maquina. Aqui o `$0000` e a BIOS, entao a maquina volta a pedir o
`/boot.bin` - ou seja, recarrega o BASIC. Funciona, so demora os ~17 s do
upload.


## LOAD e SAVE

Acrescentados por nos - o BASIC do Searle nao tinha comandos de arquivo.

```basic
SAVE "/prog.bas"      grava o programa no cartao
LOAD "/prog.bas"      le de volta (faz NEW antes, como se espera)
```

Gravam **texto**, nao o programa tokenizado. Custa alguns bytes a mais no
cartao, mas significa que um `.bas` editado no PC carrega direto, e que um
programa salvo aqui pode ser lido e editado no PC. Era o ponto da coisa toda.

### Como funcionam

Os dois exploram o fato de a imagem do BASIC estar em **RAM**, e por isso
poder reescrever a si mesma.

**LOAD** le o arquivo com a syscall `11h` e troca os 3 primeiros bytes de
`GETLIN` (a rotina que le uma linha da serial) por um `JP` para uma rotina
nossa, que serve as linhas do arquivo. O interpretador nao percebe diferenca:
o tokenizador, a insercao ordenada por numero de linha e os erros de sintaxe
sao os de sempre. A primeira linha servida e `NEW`. No fim, `GETLIN` volta ao
original e o teclado e seu de novo.

**SAVE** troca os 3 bytes de `MONOUT` (por onde passa todo caractere de
saida) por um desvio para um buffer, chama o `LIST` de verdade e devolve os
bytes ao lugar - zero duplicacao do destokenizador. O mesmo truque e usado em
`PRNTOK`, porque o `LIST` termina saltando para la em vez de retornar.

### Limites

- **Maximo 7936 bytes por arquivo.** O buffer fica em `$E000-$FEFF`, acima de
  toda a memoria que o BASIC usa. Por isso o `basic_run.py` responde `57343`
  (`$DFFF`) ao `Memory top?`; com `Enter` (autodetecta ate `$FFFF`) a pilha do
  BASIC desce do topo e colide com o buffer.
- **Reservar esse espaco custa memoria de programa:** 48486 bytes livres sem
  LOAD/SAVE, 40292 com. Sao os 8 KiB do buffer.
- **So literal entre aspas**: `LOAD "/x.bas"` funciona, `LOAD A$` nao.
- O arquivo gravado comeca com uma linha em branco (o primeiro CRLF do
  `LIST`). O `LOAD` ignora linhas vazias, entao nao atrapalha.

## Dois bugs que achamos e corrigimos

**`PRNTHL` imprimia sempre `0`.** E a rotina que mostra o numero da linha no
`LIST` e no `Error in NNN`. `LIST` de um programa com as linhas 10 e 20
mostrava `0` nas duas - as linhas existiam separadas, so a impressao do numero
falhava (`PRINT 1234` sempre esteve certo). O defeito esta no caminho
`PRNTHL`→`RETINT`, que converte o inteiro para ponto flutuante e deixa o
expoente zerado. Trocamos a cabeca do `PRNTHL` por uma rotina propria de
divisoes sucessivas (`PRNTHL_NEW`); o ponto de entrada `NUMASC`, por onde o
`PRINT` passa, continua intacto. **Este bug vem do fonte, nao da relocacao** -
vale avisar quem mantem essa versao.

**`rx_data` da BIOS devolvia `BC = 0`.** O laco de copia decrementa `BC` ate
zero, entao as syscalls `11h` e `15h` nunca devolviam o tamanho que a propria
documentacao delas promete. Foi o que quebrou o `LOAD` na primeira tentativa:
ele lia o arquivo e concluia que tinha 0 bytes. O teste `t11_read` nao pegava
porque so conferia o conteudo; agora confere o `BC` tambem.

## Por que este fonte, e nao o oficial

Existe uma versao canonica e mantida do NASCOM BASIC 4.7 para a configuracao
de 56K: <https://github.com/feilipu/NASCOM_BASIC_4.7/tree/master/rc2014_NascomBasic56k>
(versao 4.7c, contra a 4.7b5 daqui). Avaliamos trocar e decidimos ficar com
este. Os motivos, para nao se reabrir a discussao do zero:

**1. Nao resolveria o bug do `PRNTHL`.** Um diff normalizado do codigo inteiro
mostra 166 blocos de divergencia entre os dois — mas `PRNTHL`, `RETINT`,
`CONPOS` e `BNORM` sao **identicos**. O defeito vem de outra divergencia do
fork, nao da rotina. Trocar de fonte nao o consertaria.

**2. O oficial nao e relocavel.** E a razao de termos escolhido este:

| | oficial | este |
|---|---|---|
| origem | `ORG 0240H` fixo | `ORG BASCLD` — parametrizado |
| area de trabalho | `WRKSPC = 2200H` fixo | `WRKSPC = BASCLD+20D0H` |
| serial | ACIA por interrupcao, via `RST_38` | polling por `RST 08/10/18` |

A ultima linha e a decisiva: este fonte ja fala exatamente a convencao que a
nossa BIOS oferece. O oficial traria uma camada de I/O por interrupcao que
precisaria ser arrancada e substituida.

**3. Este tem mais slots de comando livres**, que e o que estamos gastando.
O oficial ocupa `MOKE`, `MEEK` e `HLOAD` onde aqui estao livres `SCREEN`,
`SET`, `RESET`, `TEST` e `CLRMEM` — e `SET`/`RESET` viraram o `LOAD`/`SAVE`.

Se um dia valer a pena trocar, o custo e: novo tradutor de sintaxe (z88dk),
relocar na mao o que aqui e um `EQU`, substituir a camada de serial, refazer
o `LOAD`/`SAVE` e as trocas de tabela, e retestar tudo.

### Uma fragilidade herdada deste fork

Na inicializacao da area de trabalho, o fork trocou o `LDIR` do original por
um laco com contador de **8 bits**:

| oficial | este |
|---|---|
| `LD BC,INITBE-INITAB+3` + `LDIR` | `LD B,INITBE-INITAB+3` + `DEC B` |

Hoje e seguro: a tabela tem cerca de 111 bytes e cabe em 8 bits. Mas se
alguem crescer a area de trabalho alem de 255 bytes, a copia **trunca em
silencio** e metade do BASIC inicializa com lixo. Se mexer em `INITAB`,
confira o tamanho.
