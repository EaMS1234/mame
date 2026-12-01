# protocolo esp32

> **Esta versao substitui o `Protocolo.pdf`, que ficou desatualizado.**
> A estrutura e o conteudo sao os mesmos; mudaram os pontos que a
> implementacao provou errados ou incompletos. Cada um esta marcado com
> **[ATUALIZADO]** e o motivo.
>
> Resumo do que mudou:
>
> | item | antes | agora |
> |---|---|---|
> | regiao do `/boot.bin` | `$2000-$3FFF` (8 KiB) | `$2000-$5FFF` (16 KiB) |
> | `ORG 0008h` | manda o byte cru | manda enquadrado como `01h` |
> | resposta de `11h` e `15h` | bytes ate acabar | `00h` + tamanho (4) + dados |
> | payload de `12h` | caminho + `\|` + bytes | caminho + `\|` + tamanho (4) + bytes |
> | `13h` | dizia `OPCODE: 12` | `OPCODE: 13` (era erro de digitacao) |
> | `24h` | `TSTOP PORT` | nao leva porta |
> | `23h` | avisa por `CALL (HL)` | nao implementado; falta opcode de recepcao |
> | `CD` | listado como comando | nao tem opcode; resolvido no Z80 |

---

## Definicoes e convencoes importantes

### Mapa de memoria

Durante a execucao, a memoria deve ficar algo tipo:

- **`$0000-$1FFF` (8 KiB, EEPROM):** BIOS, somente leitura. Contem as
  interrupcoes e as chamadas de sistema pra comunicacao com o ESP32, alem de
  um bootloader pra carregar a imagem de boot na RAM.
  - `ORG 0000h`: Inicializacao
  - `ORG 0008h`: Tx byte **[ATUALIZADO]** — ver abaixo
  - `ORG 0010h`: Rx byte
  - `ORG 0018h`: Status do SIO
  - `ORG 0040h`: inicio da tabela de chamadas de sistema (3 bytes por entrada)
- **`$2000-$5FFF` (16 KiB, SRAM): [ATUALIZADO]** imagem `/boot.bin`
  (MICROSOFT BASIC ou outro programa) rodando da memoria RAM.
- **`$6000-$FFFF` (40 KiB, SRAM):** livre

> **[ATUALIZADO] Por que a regiao de boot dobrou.**
> O limite de 8 KiB nao vinha do hardware: o bootloader calculava o endereco
> com `set 5, h`, que e um **OR** e nao uma soma. Acima de 8 KiB ele gravava
> em endereco errado **em silencio**. Hoje soma de verdade, e o limite virou
> o tamanho da regiao. Testado com imagem de 16376 bytes.
>
> Custo: o upload leva ~36 s para 16 KiB, contra ~20 s para 8 KiB. Imagem
> maior custa tempo de boot.

> **[ATUALIZADO] `ORG 0008h` agora enquadra.**
> Antes mandava o byte cru. O problema aparece quando o Z80 mistura texto
> solto com pedidos de protocolo no mesmo fio: os opcodes de rede batem em
> ASCII imprimivel (`!` e `21h`, `"` e `22h`, `A` e `41h`), e o ESP32 nao tem
> como saber qual e qual. Digitar uma aspa derrubava o terminal.
>
> Agora o `RST 08h` manda `[01h][caractere][04h]`, ou seja, **todo byte que
> vem do Z80 e protocolo**. Custa 3 bytes por caractere: a saida cai de 4740
> para 2418 caracteres por segundo. Em troca, a ambiguidade acaba e os 16
> opcodes funcionam.
>
> Consequencia para quem escreve programa: **qualquer rotina propria de
> impressao precisa enquadrar.** Byte cru e lido como opcode e some.

### Vetores de E/S (Z80 SIO/0)

- `00h`: dados, canal A
- `01h`: dados, canal B
- `02h`: controle, canal A
- `03h`: controle, canal B

### Configuracao do Z80 SIO/0

- 8 bits (sem paridade por enquanto)
- x32 clock (alvo de 115200 bps em 3.6864 MHz)
- Interrupcoes desativadas

> **Atencao ao clock.** O SIO nao tem registrador de baud rate: o que vale e
> `clock nos pinos TxCA/RxCA / divisor do WR4`. O x32 so da 115200 se o SIO
> receber 3,6864 MHz. Se a placa levar 7,3728 MHz ate la, o divisor tem de
> ser x64 (`WR4 = 0C4h`) ou tudo vira lixo.

### Sistema de Arquivos

Os arquivos e pastas sao lidos de um cartao SD com o ESP32. A BIOS so pede
ao ESP um arquivo ou pasta, e este passa pra ela o seu conteudo.

- `/`: raiz do cartao de memoria
- `/root/`: raiz dos arquivos do BASIC
- `/boot.bin`: imagem a ser carregada pelo bootloader
- `/config.ini`: configuracao persistente do ESP32 (rede wifi, dispositivo
  bluetooth etc.)

### Comunicacao serial (protocolo para troca de mensagens)

As mensagens sao enviadas pelo Z80 como strings puras para o ESP32 usando
comunicacao serial com baud de 115200. O primeiro byte da string representa
o opcode (uma acao que o ESP32 vai interpretar/executar), e o resto
representa o payload, com argumentos para execucao. O ultimo byte deve ser
`04` (EOT), para marcar o fim da requisicao.

Exemplo (todos os caracteres em hexadecimal):

```
01 4F 6C E1 2C 20 4D 75 6E 64 6F 21 00 04
 01: opcode da chamada imprimir mensagem
 4F ... 21: Ola, Mundo!
 04: EOT (end of transmission)

21 72 65 64 65 7C 73 65 6E 68 61 04
 21: opcode da chamada se conectar a rede wifi
 72 ... 61: rede|senha (argumentos separados por '|' (7C))
 04: EOT
```

Cada chamada de sistema responde de acordo com o solicitado.

**ATENCAO:** todos os numeros inteiros que contem mais de um byte serao
tratados como **little endian**! Isso inclui enderecos IP e portas.

As mensagens enviadas ao Z80 nao tem toda essa frescura, e simplesmente
devem aguardar a resposta, apos a execucao da tarefa. As respostas das
requisicoes nao tem OPCODE e nem EOT.

> **[ATUALIZADO] Respostas de tamanho variavel.**
> "Cada byte do arquivo em sequencia" e impossivel de implementar: nao ha
> como o Z80 saber onde o arquivo acaba, e um arquivo que contenha `FFh`
> seria confundido com erro. As chamadas que devolvem dados (`11h`, `15h`)
> passaram a responder **`00h` + tamanho (4 bytes) + os bytes**.
>
> Pelo mesmo motivo, o payload do `12h` leva o tamanho explicito: um arquivo
> binario pode conter `04h` e terminaria a requisicao no meio.

---

## Chamadas de Sistema da BIOS

Cada chamada de sistema deve ter um endereco especifico a partir de `$0000`
pra serem chamadas com os comandos `CALL` ou `JP`. Todos os OPCODES estao em
hexadecimal.

| endereco | opcode | chamada |
|---|---|---|
| `$0040` | `01h` | enviar caractere |
| `$0043` | `02h` | capturar caractere |
| `$0046` | `11h` | ler arquivo |
| `$0049` | `12h` | salvar arquivo |
| `$004C` | `13h` | apagar |
| `$004F` | `14h` | copiar |
| `$0052` | `15h` | listar |
| `$0055` | `16h` | criar diretorio |
| `$0058` | `21h` | conectar WiFi |
| `$005B` | `22h` | desconectar WiFi |
| `$005E` | `23h` | abrir socket TCP |
| `$0061` | `24h` | fechar socket TCP |
| `$0064` | `25h` | enviar TCP |
| `$0067` | `31h` | conectar bluetooth |
| `$006A` | `32h` | desconectar bluetooth |
| `$006D` | `41h` | ler timer |

### TERMINAL

#### 01h enviar caractere (TTY)

Envia ao ESP32 uma string ou caractere para ser impresso no terminal.

Requisicao:
- OPCODE: `01`
- PAYLOAD: caractere

Nao ha resposta esperada.

> **[ATUALIZADO]** E tambem por aqui que passa o `RST 08h`, um caractere por
> quadro. Ver "Mapa de memoria".

#### 02h capturar caractere (TTY)

Aguarda um caractere vindo do ESP32.

Nao ha requisicao a ser enviada. A resposta e simplesmente um caractere.

### Arquivos e pastas

Algumas observacoes:

- Se uma pasta ou arquivo forem criados e o caminho ate a pasta-pai nao
  existir, o caminho sera criado;
- O proprio ESP32 faz a verificacao se um determinado caminho e arquivo ou
  diretorio;
- O erro ainda sera retornado se:
  1. o cartao SD nao estiver inserido
  2. tentar ler, copiar ou deletar um arquivo ou pasta que nao exista

#### 11h ler arquivo

Requisicao:
- OPCODE: `11`
- PAYLOAD: caminho do arquivo

Resposta **[ATUALIZADO]**:
- Sucesso: `00h` + tamanho (4 bytes) + cada byte do arquivo
- Falha: `FFh`

#### 12h salvar arquivo

Se o arquivo existir, ele sera substituido.

Requisicao **[ATUALIZADO]**:
- OPCODE: `12`
- PAYLOAD: caminho do arquivo + `|` + tamanho (4 bytes) + os bytes

Resposta:
- Sucesso: `00h`
- Falha: `FFh`

#### 13h apagar arquivo ou diretorio

Requisicao:
- OPCODE: `13` **[ATUALIZADO]** — o documento antigo dizia `12`, erro de
  digitacao
- PAYLOAD: caminho do arquivo ou diretorio

Resposta:
- Sucesso: `00h`
- Falha: `FFh`

#### 14h copiar arquivo ou diretorio

Se o arquivo ou diretorio existir, ele sera substituido.

Requisicao:
- OPCODE: `14`
- PAYLOAD: caminho original + `|` + caminho alvo

Resposta:
- Sucesso: `00h`
- Falha: `FFh`

#### 15h listar arquivos ou diretorio

Requisicao:
- OPCODE: `15`
- PAYLOAD: caminho do diretorio

Resposta **[ATUALIZADO]**:
- Sucesso: `00h` + tamanho (4 bytes) + nomes separados por `|`
- Falha: `FFh`

#### 16h criar diretorio

Requisicao:
- OPCODE: `16`
- PAYLOAD: caminho do diretorio

Resposta:
- Sucesso: `00h`
- Falha: `FFh`

### Redes wifi

#### 21h conectar ao WiFi

Requisicao:
- OPCODE: `21`
- PAYLOAD: nome da rede + `|` + senha

Resposta:
- Sucesso: `00h`
- Falha: `FFh`

#### 22h desconectar do WiFi

Requisicao:
- OPCODE: `22`
- PAYLOAD: *vazio*

Nao ha resposta esperada.

#### 23h abrir socket TCP

Requisicao:
- OPCODE: `23`
- PAYLOAD: porta (2 bytes totalizando 16 bits)

Resposta:
- Sucesso: `00h`
- Falha: `FFh`

> **[ATUALIZADO] O aviso por `CALL (HL)` nao esta implementado.**
> Ele depende de interrupcao, e elas estao desativadas (ver "Configuracao do
> Z80 SIO/0"). Hoje o `23h` abre a porta e devolve o status, e so.
>
> **Consequencia: mandar TCP funciona, receber nao.** O pacote chega ao
> ESP32 e fica la - nao existe opcode para o Z80 vir buscar.
>
> **Falta decidir.** Duas saidas:
> 1. um opcode de polling ("tem dado? quantos?" e "me da"), que funciona sem
>    interrupcao e e pouco codigo;
> 2. ligar as interrupcoes e implementar o `CALL (HL)` como no desenho
>    original, que e mais trabalho e mexe na configuracao do SIO.

#### 24h fechar socket TCP

Requisicao:
- OPCODE: `24`
- PAYLOAD: *vazio* **[ATUALIZADO]** — o comando de BASIC `TSTOP PORT` sugere
  uma porta, mas a chamada nao leva payload. Ou o comando perde o operando,
  ou a chamada passa a aceitar a porta. **Falta decidir.**

Nao ha resposta esperada.

#### 25h enviar mensagem TCP

Requisicao:
- OPCODE: `25`
- PAYLOAD: ip (4 bytes) + `|` + porta (2 bytes) + conteudo de texto do
  pacote (sem frame nem cabecalho)

Resposta:
- Sucesso: `00h`
- Falha: `FFh`

### Bluetooth (opcional, se sobrar tempo)

#### 31h conectar ao HID bluetooth

Requisicao:
- OPCODE: `31`
- PAYLOAD: nome do dispositivo

Resposta:
- Sucesso: `00h`
- Falha: `FFh`

#### 32h desconectar dispositivo bluetooth

Requisicao:
- OPCODE: `32`
- PAYLOAD: *vazio*

Nao ha resposta esperada.

### Timer

#### 41h ler timer

Requisicao:
- OPCODE: `41`
- PAYLOAD: *vazio*

Resposta: 4 bytes, milissegundos desde que o ESP32 ligou, little endian.

---

## Comandos do BASIC a serem implementados

Todos implementados, exceto onde indicado. Caminho entre aspas.

| comando | chamada | estado |
|---|---|---|
| `HLOAD` | — | nativo do BASIC 4.7c |
| `LOAD "/x.bas"` | `11h` | testado |
| `SAVE "/x.bas"` | `12h` | testado |
| `DELETE "/x"` | `13h` | testado |
| `FILES "/"` | `15h` | testado |
| `MKDIR "/d"` | `16h` | testado |
| `CD "/sub"` | — **[ATUALIZADO]** | testado, ver abaixo |
| `COPY "/a","/b"` | `14h` | testado |
| `WON "ssid","senha"` | `21h` | testado |
| `WOFF` | `22h` | testado |
| `TLISTEN porta` | `23h` | testado (abre a porta; nao recebe) |
| `TSTOP` | `24h` | testado, **sem o operando PORT** |
| `TSEND "msg","ip",porta` | `25h` | testado |
| `BTON "disp"` | `31h` | testado |
| `BTOFF` | `32h` | testado |

> **[ATUALIZADO] `CD` nao tem opcode.** Nao existe chamada de "mudar
> diretorio" na lista, entao o prefixo e aplicado no proprio Z80, antes de
> montar a requisicao. Regras:
> - `CD "/sub"` faz os caminhos **relativos** resolverem sob `/sub`
> - caminho que comeca com `/` **ignora** o prefixo
> - `CD ""` limpa
>
> Se o time preferir que o ESP32 guarde o diretorio corrente, e preciso um
> opcode novo.

### Observacoes de sintaxe

Os comandos aceitam **literal entre aspas**, nao variavel de string:
`LOAD "/x.bas"` funciona, `LOAD A$` nao. Foi o que coube no espaco.

Os codigos de erro do documento original (`24h` operando faltando, `18h` nao
e inteiro, `08h` erro de arquivo) nao foram implementados individualmente: o
BASIC responde `Erro` para falha de E/S e usa o `?SN Error` dele para
sintaxe.
