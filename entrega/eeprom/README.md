# Gravador de EEPROM pelo proprio Z80

Grava a BIOS na EEPROM sem tirar o chip da placa.

```bash
./build-gravador.sh
cp roms/gravador/gravador.bin /caminho/do/cartao/boot.bin
```

Ligue a placa. Ele imprime o andamento e confere byte a byte:

```
Gravando a BIOS na EEPROM...
Conferindo...
OK - BIOS gravada. Resete a placa.
```

## ANTES: a modificacao no hardware

O `/WE` da EEPROM costuma vir preso no VCC de fabrica - escrita sempre
bloqueada. Para isto funcionar ele precisa ir para o **MEMWR**, o mesmo
sinal que serve a RAM.

**So funciona com EEPROM.** Um **2764** e EPROM apagavel por luz UV e precisa
de 12-21 V no VPP: nao da para gravar em circuito, de jeito nenhum. Precisa
ser **28C64** ou parente, que grava com 5 V.

> **Recomendacao: ponha um jumper ou chave no `/WE`.**
>
> Com ele ligado direto no MEMWR, QUALQUER escrita acidental em `$0000-$1FFF`
> destroi a BIOS - um `POKE` errado no BASIC, um ponteiro solto em assembly.
> Hoje a ROM e protegida por construcao; depois da modificacao, nao e mais.
> Com um jumper voce habilita so na hora de gravar.

## Duas coisas que o codigo resolve e nao sao obvias

**Ele nao usa a BIOS.** No instante em que comeca a escrever em `$0000`, os
vetores `RST 08h`/`RST 10h` e as chamadas de sistema estao sendo
sobrescritos - chamar qualquer um no meio seria pular para lixo. Por isso
ele fala com o SIO direto, e monta os quadros `[01h][caractere][04h]` por
conta propria.

**EEPROM nao grava na hora.** Depois de cada byte o chip entra num ciclo
interno de alguns milissegundos. Enquanto nao termina, ler o endereco
devolve o **bit 7 invertido** do que foi escrito - e o *data polling* do
fabricante. Escrever sem esperar perde a maioria dos bytes. O codigo espera
byte a byte, com limite para nao travar para sempre.

## Se falhar

```
FALHOU: o chip nao respondeu em $0000
```
O chip nunca completou o ciclo. Causas, em ordem:

1. `/WE` ainda nao esta ligado ao MEMWR
2. o chip e EPROM (2764), nao EEPROM
3. **protecao por software ligada** - alguns 28C64 saem de fabrica exigindo
   uma sequencia de destravamento antes de aceitar escrita

A 3 tem conserto, mas nao fizemos: a sequencia de destravamento, se o chip
NAO estiver protegido, grava tres bytes de lixo no lugar. So vale acrescentar
depois de confirmar que o chip tem a protecao.

```
FALHOU: leu diferente do gravado em $0123
```
A escrita aconteceu mas o dado saiu errado. Normalmente e tempo de ciclo ou
ruido na placa - protoboard a 3,7 MHz sem capacitor de desacoplamento em
cada CI e candidato.

## Como foi testado

No emulador, `$0000-$1FFF` e somente leitura, entao o gravador de verdade nao
roda la. O build gera tambem um **`gravador_teste.bin`**, identico menos o
destino: grava em `$6000`, que e RAM.

Isso exercita a copia, o data polling, a conferencia e as mensagens. O que
**nao** da para testar e o tempo de ciclo real da EEPROM - isso so na placa.

Foi esse teste que pegou o primeiro bug: `grava_byte` usava `C` como
temporario, e `C` e o byte baixo do contador `BC` do laco de fora. Depois do
primeiro byte o laco perdia a conta e saia escrevendo memoria afora.
