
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
             ld  de, dados
             ld  bc, 8
             call SYS_WRITEFL
             jr  c, erro
             ld  hl, okmsg
             call SYS_PRINT

fim:         jr  fim

erro:        ld  hl, errmsg
             call SYS_PRINT
             jr  fim
caminho:     db  "/saida.txt", 0
dados:       db  "ESCRITO!"
okmsg:       db  "WRITE OK", 13, 10, 0
errmsg:      db  "WRITE ERRO", 13, 10, 0
