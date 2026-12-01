# Computador Z80 + ESP32 — guia rápido

Qual arquivo fica onde, como rodar no emulador e no hardware, e quanto espaço
sobrou. Para escrever jogos, veja `roms/basic56k/JOGOS.md`.
Os detalhes de cada parte estão em `roms/basic56k/README.md` e nos
comentários de `roms/8bits_56k/bios.asm`.

## Qual arquivo fica onde

São duas camadas, e é fácil confundir: `/boot.bin` **não** é o seu programa,
é a *máquina* que roda o seu programa.

```
ROM (chip)      BIOS .................. gravada uma vez, nunca muda
cartão SD
  /boot.bin     o BASIC ............... o interpretador
  /calc.bas     o SEU programa ........ é isto que você escreve
  /jogo.bas     outro programa seu
```

Ao ligar, o Z80 pede `/boot.bin` e recebe o BASIC. Daí em diante você usa
`LOAD "/calc.bas"` e `RUN` para os seus programas, e `SAVE "/calc.bas"` para
gravar de volta.

| Arquivo | Vai para | Como chega lá |
|---|---|---|
| `roms/8bits_56k/bios.asm` → `bios.bin` | **ROM**, `$0000-$1FFF` | gravador de EEPROM, **uma vez** |
| `roms/basic56k/basic56.bin` | **cartão SD** como `/boot.bin` | copiar o arquivo |
| seus `.bas` | **cartão SD**, qualquer nome | `SAVE "/x.bas"` ou copiar do PC |
| `esp32.py` | **firmware do ESP32** | *ainda não escrito* — ver abaixo |

Só um arquivo é gravado em chip: a BIOS. Todo o resto vive no cartão SD e
pode ser trocado sem ferramenta nenhuma. Era esse o objetivo do esquema.

### E se eu não quiser BASIC?

Dá para pôr um programa em **assembly** direto como `/boot.bin` — é o que o
`roms/hello.bin` faz, e é como a BIOS foi testada. Aí a máquina é dedicada a
esse único programa e você tem os 56 KiB inteiros. Não é o caminho para
programas em BASIC; é a alternativa a ele.

## Rodar no emulador

```bash
BASIC=1 ./run.sh                      # BASIC, interativo
BASIC=roms/basic56k/demo.bas ./run.sh # BASIC + digita o programa e roda
./run.sh roms/hello.bin               # um programa em assembly
```

O "cartão SD" é o diretório `./sdcard/`. Ctrl+C encerra.

Remontar depois de mexer no código:

```bash
./build-rom.sh        # BIOS -> ROM -> religa o MAME   (~16 s)
./build-basic56.sh    # BASIC -> basic56.bin           (~2 s)
./build-gravador.sh   # gravador de EEPROM pelo Z80
```

Testes:

```bash
python3 test_syscalls.py     # 11 syscalls da BIOS
./run-basic-test.sh          # ciclo LIST/SAVE/NEW/LOAD/RUN do BASIC
./run-rede-test.sh           # WON/TSEND/TLISTEN/TSTOP/WOFF/BTON/BTOFF
```

## Rodar no hardware

O mesmo, com três diferenças:

| passo | emulador | hardware |
|---|---|---|
| ROM | `./build-rom.sh` | **gravador de EEPROM**, uma vez só |
| cartão SD | diretório `./sdcard/` | cartão de verdade |
| host da serial | `esp32.py` | **firmware do ESP32** |

O ESP32 faz dois papéis, nessa ordem:

1. **Carregar.** Ao ligar, o Z80 envia `10h` + `/boot.bin`. O ESP32 lê esse
   arquivo do cartão e devolve em pacotes de 3 bytes (`N_lo`, `N_hi`, dado),
   recebendo o eco de cada um. O eco é o controle de fluxo — sem ele os bytes
   se perdem.
2. **Servir.** Depois do `DEADBEEF` o Z80 salta para `$2000` e passa a pedir
   coisas: imprimir, ler/gravar arquivo, WiFi, timer. O ESP32 responde.

**Esse firmware ainda não existe.** O `esp32.py` é a especificação executável
dele: faz exatamente isso, em Python, contra o emulador.

Com o firmware pronto, você conecta um terminal serial (minicom, PuTTY) na
USB do ESP32 e usa a máquina.

## Mapa de memória e espaço livre

```
$0000 ┌────────────────────────────┐
      │ ROM — BIOS                 │  721 de 8192 bytes   (91% livre)
      │   $0000 reset              │
      │   $0008/$0010/$0018 RSTs   │
      │   $0040.. 16 syscalls      │
$1FFF └────────────────────────────┘
$2000 ┌────────────────────────────┐
      │ boot.bin (vem do cartão)   │  BASIC: 8367 de 16384
      │ BASIC ocupa $2000-$40AE    │  (8013 livres)
$5FFF └────────────────────────────┘
$4100 ┌────────────────────────────┐  (dentro da região de boot, mas
      │ área de trabalho do BASIC  │   acima do código: o build calcula)
      │ programa e variáveis       │
      │                            │  ~40 KB livres  ← PRINT FRE(0)
$DFFF └────────────────────────────┘
$E000 ┌────────────────────────────┐
      │ buffers do LOAD/SAVE e CD  │
$FFFF └────────────────────────────┘
```

Rodando um programa em **assembly** em vez do BASIC, tudo de `$2000` até
`$FFFF` é seu: **56 KiB**, dos quais até 16 KiB para o código carregado.

Três limites que não dá para esticar sem mexer no hardware:

- **ROM de 8 KiB.** O decodificador de endereços (74LS32) faz um OR de A13,
  A14 e A15: zero nos três liga a ROM. Isso é um fio, não software.
- **boot.bin de 16 KiB** (`$2000-$5FFF`). O bootloader soma o offset ao
  endereço base, então o limite é o tamanho da região e não um truque de
  bits. O `serial.py` e o firmware barram o upload acima disso.
- **6144 bytes por arquivo no LOAD/SAVE.** É o buffer em `$E000-$F7FF`;
  acima dele ficam os buffers de caminho e o diretório corrente do `CD`.
