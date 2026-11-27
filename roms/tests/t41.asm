
SYS_PRINT    EQU 0040h
SYS_GETCHAR  EQU 0043h
SYS_READFILE EQU 0046h
SYS_WRITEFL  EQU 0049h
SYS_DELETE   EQU 004Ch
SYS_COPY     EQU 004Fh
SYS_LIST     EQU 0052h
SYS_MKDIR    EQU 0055h
SYS_WIFION   EQU 0058h
SYS_TIMER    EQU 006Dh
             ORG 2000h

             ld  de, buf
             call SYS_TIMER
             ld  hl, buf          ; algum dos 4 bytes tem de ser != 0
             ld  a, (hl)
             inc hl
             or  (hl)
             inc hl
             or  (hl)
             inc hl
             or  (hl)
             jr  z, zero
             ld  hl, okmsg
             call SYS_PRINT

fim:         jr  fim

zero:        ld  hl, zmsg
             call SYS_PRINT
             jr  fim
okmsg:       db  "TIMER OK", 13, 10, 0
zmsg:        db  "TIMER ZERO", 13, 10, 0
buf:         ds  4
