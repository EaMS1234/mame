# Teste de sinal de vida do Z80

**Rode este sketch antes do firmware.** Ele nao carrega programa nenhum: so
escuta o Z80 e conta o que ouviu.

```
esp32_teste/esp32_teste.ino
```

Mesmos pinos do firmware. Nenhuma biblioteca a instalar.

## O que esperar

Ao ligar ou resetar, a BIOS manda `10h` + `/boot.bin`. Se chegar legivel:

```
[teste] BANNER RECEBIDO em 115200 baud.
        A placa esta boa: alimentacao, clock, EEPROM,
        decodificador, SIO, conversor de nivel e fiacao.
```

Oito coisas validadas por um teste.

## Se o baud estiver errado

O sketch **varre varias taxas** (115200, 230400, 57600, 38400, 19200, 9600) e
diz qual funcionou. Isso resolve a duvida em aberto do clock do SIO:

| se funcionar em | significa | conserto |
|---|---|---|
| **115200** | clock de 3,6864 MHz | nada, esta certo |
| **230400** | clock de 7,3728 MHz | `84h` → `0C4h` no `sio_init` do `bios.asm`, e `BAUD*32` → `BAUD*64` no `56k.cpp` |

## Sobre o reset

O banner so sai **uma vez por reset**, entao testar varios bauds exige
resetar o Z80 entre as tentativas.

- Sem fio no reset (`PINO_RESET = -1`, padrao): o sketch pede para voce
  apertar o botao e espera 5 s.
- Com um fio do ESP32 no RESET da placa: ajuste `PINO_RESET` e ele faz
  sozinho. O pino volta a alta impedancia depois do pulso, em vez de mandar
  3,3 V contra o pull-up de 5 V.

## Depois do banner

Vira passagem direta: o que o Z80 mandar aparece no monitor serial, e o que
voce digitar vai para o Z80. Da para ver a BIOS repetindo o pedido do
`/boot.bin`, ja que ninguem esta respondendo.
