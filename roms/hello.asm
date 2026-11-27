; ============================================================================
; hello.asm - exemplo minimo usando a BIOS
;
; Com a BIOS ($0000-$1FFF) no lugar, o programa carregado nao precisa mais
; configurar o SIO: a serial ja chega pronta, e basta chamar a syscall.
;
; Montar com:  pasmo --bin roms/hello.asm roms/hello.bin
; ============================================================================

SYS_PRINT   EQU     0040h           ; opcode 01h: imprime string NUL-terminada

            ORG     2000h

            ld      hl, msg
            call    SYS_PRINT

fim:        jr      fim

msg:        db      "Hello do Z80!", 13, 10, 0
