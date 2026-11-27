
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

             ld  hl, caminho
             ld  de, 3000h
             call SYS_LIST
             jr  c, erro
             xor a
             ld  (de), a
             ld  hl, 3000h
             call SYS_PRINT
             ld  hl, nl
             call SYS_PRINT

fim:         jr  fim

erro:        ld  hl, errmsg
             call SYS_PRINT
             jr  fim
caminho:     db  "/", 0
nl:          db  13, 10, 0
errmsg:      db  "LIST ERRO", 13, 10, 0
