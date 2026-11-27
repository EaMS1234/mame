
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
             call SYS_READFILE
             jr  c, erro
             xor a                ; NUL ao final do que foi lido
             ld  (de), a
             ld  hl, 3000h
             call SYS_PRINT
             ld  hl, nl
             call SYS_PRINT
             ; BC tem de voltar com o TAMANHO. O laco de copia do rx_data
             ; decrementa BC ate zero - ja houve uma versao que devolvia
             ; sempre 0, e este teste nao percebia porque so olhava o
             ; conteudo. Foi assim que o LOAD do BASIC quebrou.
             ld  hl, -13          ; "CONTEUDO-LIDO" tem 13 bytes
             add hl, bc
             ld  a, h
             or  l
             ld  hl, lenok
             jr  z, diz_len
             ld  hl, lenruim
diz_len:     call SYS_PRINT

fim:         jr  fim

erro:        ld  hl, errmsg
             call SYS_PRINT
             jr  fim
caminho:     db  "/leitura.txt", 0
nl:          db  13, 10, 0
errmsg:      db  "READ ERRO", 13, 10, 0
lenok:       db  "LEN-OK", 13, 10, 0
lenruim:     db  "LEN-RUIM", 13, 10, 0
