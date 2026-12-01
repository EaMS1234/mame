; ============================================================================
; gravador.asm - grava a BIOS na EEPROM usando o proprio Z80
;
; Sobe como /boot.bin pelo bootloader, roda da RAM em $2000 e copia a imagem
; da BIOS para a EEPROM em $0000.
;
; PRE-REQUISITO DE HARDWARE
; O /WE da EEPROM precisa estar ligado ao MEMWR, o mesmo sinal que serve a
; RAM. De fabrica ele costuma ficar presa no VCC, e ai a escrita e sempre
; bloqueada. So funciona com EEPROM (28C64 e parentes): uma EPROM 2764
; precisa de 12-21V no VPP e NAO pode ser gravada em circuito.
;
; DUAS COISAS QUE NAO SAO OBVIAS
;
; 1. Este programa NAO pode usar a BIOS. No instante em que comeca a escrever
;    em $0000, os vetores RST 08h/10h/18h e as chamadas de sistema estao
;    sendo sobrescritos - chamar qualquer um deles no meio seria pular para
;    lixo. Por isso ele fala com o SIO direto, com rotina propria.
;
; 2. EEPROM nao grava na hora. Depois de cada byte o chip entra num ciclo
;    interno de alguns milissegundos e so entao o dado vale. Enquanto nao
;    termina, ler o endereco devolve o BIT 7 INVERTIDO do que foi escrito -
;    e o "data polling" do fabricante. Escrever sem esperar perde a maioria
;    dos bytes.
;
; A imagem vem logo depois do codigo: [tamanho 2 bytes][bytes da BIOS].
; Quem monta isso e o build-gravador.sh.
; ============================================================================

DESTINO     equ     6000h           ; inicio da EEPROM (o build troca para
                                    ; testar em RAM, ver build-gravador.sh)
SIO_AD      equ     00h             ; canal A - dados
SIO_AC      equ     02h             ; canal A - controle/status
CR          equ     0Dh
LF          equ     0Ah

            org     2000h

inicio:     di                      ; nada de interrupcao no meio da gravacao
            ld      hl, msg_ini
            call    puts

            ; --- grava ---
            ld      hl, imagem
            ld      c, (hl)         ; BC = tamanho
            inc     hl
            ld      b, (hl)
            inc     hl              ; HL = primeiro byte da imagem
            ld      de, DESTINO
grava_lp:   ld      a, b
            or      c
            jr      z, confere      ; acabou
            ld      a, (hl)
            call    grava_byte
            jr      c, erro_tempo
            inc     hl
            inc     de
            dec     bc
            jr      grava_lp

            ; --- confere byte a byte ---
confere:    ld      hl, msg_conf
            call    puts
            ld      hl, imagem
            ld      c, (hl)
            inc     hl
            ld      b, (hl)
            inc     hl
            ld      de, DESTINO
conf_lp:    ld      a, b
            or      c
            jr      z, pronto
            ld      a, (de)
            cp      (hl)
            jr      nz, erro_dado
            inc     hl
            inc     de
            dec     bc
            jr      conf_lp

pronto:     ld      hl, msg_ok
            call    puts
fim:        jr      fim

erro_tempo: ld      hl, msg_tempo
            call    puts
            jr      diz_end
erro_dado:  ld      hl, msg_dif
            call    puts
diz_end:    ld      a, d            ; mostra onde parou
            call    hex8
            ld      a, e
            call    hex8
            ld      hl, msg_cr
            call    puts
            jr      fim

; ----------------------------------------------------------------------------
; grava_byte - A = dado, DE = endereco. CF=1 se o chip nao respondeu.
;
; Escreve e espera o ciclo interno terminar pelo data polling: ler o mesmo
; endereco devolve o bit 7 invertido ate o dado valer. O contador existe
; para nao travar para sempre se o /WE nao estiver ligado ou se a protecao
; por software do chip estiver ativa - nesses casos nada e gravado e o bit 7
; nunca bate.
; ----------------------------------------------------------------------------
grava_byte: ld      (de), a
            push    bc              ; BC e o CONTADOR do laco de fora;
            push    hl              ; HL e o ponteiro da imagem
            ld      c, a            ; o que esperamos ler
            ld      hl, 0           ; ~65 mil tentativas antes de desistir
gb_pol:     ld      a, (de)
            xor     c
            and     80h             ; bit 7 ja parou de inverter?
            jr      z, gb_ok
            dec     hl
            ld      a, h
            or      l
            jr      nz, gb_pol
            pop     hl
            pop     bc
            scf                     ; desistiu
            ret
gb_ok:      pop     hl              ; pop nao mexe em flag, entao o CF=0
            pop     bc              ; deixado pelo "and" sobrevive
            ret

; ----------------------------------------------------------------------------
; Serial propria. NAO usa RST 08h: a BIOS esta sendo sobrescrita.
; ----------------------------------------------------------------------------
; putc - imprime um caractere ENQUADRADO como a syscall 01h.
;
; O host so aceita protocolo: [01h][caractere][04h]. Byte cru e lido como
; opcode e some. Nao da para usar o RST 08h da BIOS, que faz isso pronto -
; ela esta sendo sobrescrita - entao montamos o quadro aqui.
putc:       push    af
            ld      a, 01h
            call    txa
            pop     af
            push    af
            call    txa
            ld      a, 04h          ; EOT
            call    txa
            pop     af
            ret

txa:        push    af
txa_w:      in      a, (SIO_AC)
            bit     2, a            ; Tx Buffer Empty?
            jr      z, txa_w
            pop     af
            out     (SIO_AD), a
            ret

puts:       ld      a, (hl)
            or      a
            ret     z
            call    putc
            inc     hl
            jr      puts

hex8:       push    af              ; A em dois digitos hexadecimais
            rra
            rra
            rra
            rra
            call    hex4
            pop     af
hex4:       and     0Fh
            add     a, '0'
            cp      '9'+1
            jr      c, hex_tx
            add     a, 7
hex_tx:     jp      putc

msg_ini:    defb    "Gravando a BIOS na EEPROM...", CR, LF, 0
msg_conf:   defb    "Conferindo...", CR, LF, 0
msg_ok:     defb    "OK - BIOS gravada. Resete a placa.", CR, LF, 0
msg_tempo:  defb    "FALHOU: o chip nao respondeu em $", 0
msg_dif:    defb    "FALHOU: leu diferente do gravado em $", 0
msg_cr:     defb    CR, LF
            defb    "Confira o /WE, e se o chip e EEPROM mesmo.", CR, LF, 0

imagem:                             ; o build-gravador.sh cola aqui:
                                    ;   [tamanho 2 bytes][bytes da BIOS]
