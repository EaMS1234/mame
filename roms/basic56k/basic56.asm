; ============================================================================
; basic56.asm - NASCOM MS BASIC 4.7c como programa de boot
;
; Fonte: feilipu/NASCOM_BASIC_4.7, rc2014_NascomBasic56k/bas56k.asm
;
; O BASIC nao vai para a EEPROM: ele vive no cartao SD como /boot.bin e o
; bootloader da BIOS o carrega em $2000 a cada ligada. Gasta 8 KiB de RAM,
; mas atualizar o BASIC passa a ser copiar um arquivo em vez de tirar o
; chip da placa e usar o gravador.
;
; Isso funciona porque o BASIC conversa com a serial exatamente pelos
; vetores que a nossa BIOS oferece:
;
;     JP $0008   envia o caractere em A      <- bios_tx
;     RST 10H    recebe um caractere em A    <- bios_rx
;     RST 18H    tem byte esperando?         <- bios_status (Z=1 se nao)
; ============================================================================

            ORG     2000h           ; onde o bootloader carrega a imagem

; A area de trabalho do BASIC tem de ficar ACIMA do codigo. O endereco e
; calculado pelo build-basic56.sh e sai em build/wrkspc.inc: ele monta uma
; vez para medir o codigo e arredonda para o proximo limite de 256 bytes.
;
; Fazer assim, em vez de fixar um valor, significa que crescer o BASIC nao
; desperdica RAM: a area de trabalho acompanha o fim do codigo. Com a regiao
; de boot em 16 KiB, um valor fixo custaria ate 8 KiB de memoria de programa.
            include "build/wrkspc.inc"

            include "nascom56.asm"

; ============================================================================
; Comandos do protocolo
;
; O Protocolo.pdf lista 15 comandos de BASIC. O HLOAD ja existe neste fonte;
; os outros 14 estao aqui.
;
; A BIOS ja implementa o protocolo inteiro na tabela de chamadas em $0040.
; Entao cada comando daqui so precisa ler os argumentos e chamar o endereco
; certo - nao ha protocolo duplicado neste arquivo.
;
; Buffers e variaveis moram ACIMA da memoria que o BASIC usa ($E000+), e nao
; dentro da imagem: a regiao de boot tem 8 KiB e cada byte conta. Para isso o
; "Memory top?" precisa ser respondido com 57343 ($DFFF) - o firmware do
; ESP32 ja faz isso sozinho.
; ============================================================================

; --- chamadas de sistema da BIOS ---
S_READ      equ     0046h           ; HL=caminho DE=buffer -> BC=tamanho
S_WRITE     equ     0049h           ; HL=caminho DE=dados BC=tamanho
S_DELETE    equ     004Ch           ; HL=caminho
S_COPY      equ     004Fh           ; HL=origem DE=destino
S_LIST      equ     0052h           ; HL=caminho DE=buffer -> BC=tamanho
S_MKDIR     equ     0055h           ; HL=caminho
S_WON       equ     0058h           ; HL=ssid DE=senha
S_WOFF      equ     005Bh
S_TOPEN     equ     005Eh           ; DE=porta
S_TCLOSE    equ     0061h
S_BTON      equ     0067h           ; HL=dispositivo
S_BTOFF     equ     006Ah

; --- area de trabalho, fora da imagem ---
; Tudo acima da memoria que o BASIC usa. O "Memory top?" e respondido com
; 57343 ($DFFF), e dai para cima e nosso.
FBUF        equ     0E000h          ; texto de arquivo (LOAD/SAVE)
FBEND       equ     0F800h          ; fim dele: 6144 bytes
BUF1        equ     0F800h          ; caminho ja resolvido com o CWD
BUF2        equ     0F880h          ; segundo argumento
SCR         equ     0F900h          ; rascunho do primeiro argumento
CWD         equ     0F980h          ; diretorio corrente (comando CD)
IPB         equ     0FA00h          ; ip(4) + porta(2) para o TSEND
RECN        equ     0FA20h          ; onde o GETN deixa o numero lido
CWDOK       equ     0FA08h          ; 0A5h = o CWD foi definido
FPTR        equ     0FA09h          ; LOAD: proxima linha a servir
FEND        equ     0FA0Bh          ; LOAD: fim do texto
FNEW        equ     0FA0Dh          ; LOAD: ja injetou o NEW?
SVPTR       equ     0FA0Eh          ; SAVE: onde gravar o proximo byte
SVFULL      equ     0FA10h          ; SAVE: estourou o buffer?
SVTX        equ     0FA11h          ; SAVE: 3 bytes originais do OUT_TX
SVOK        equ     0FA14h          ; SAVE: 3 bytes originais do PRNTOK
LDIN        equ     0FA17h          ; LOAD: 3 bytes originais do RINPUT

S_TSEND     equ     0064h           ; HL=[ip(4)][porta(2)] DE=texto

; ---------------------------------------------------------------- auxiliares

; Le um literal entre aspas de (HL) para (DE), terminando com NUL.
; So aceita literal: LOAD "/x.bas" funciona, LOAD A$ nao.
arg_str:
ar_sp:      ld      a, (hl)
            cp      ' '
            jr      nz, ar_asp
            inc     hl
            jr      ar_sp
ar_asp:     cp      '"'
            jp      nz, SNERR
            inc     hl
            ld      b, 62
ar_cp:      ld      a, (hl)
            or      a
            jr      z, ar_fim
            cp      '"'
            jr      z, ar_f2
            ld      (de), a
            inc     de
            inc     hl
            djnz    ar_cp
ar_f2:      inc     hl
ar_fim:     xor     a
            ld      (de), a
            ret

; um_arg: le o caminho e resolve contra o diretorio corrente.
;
; O caminho resolvido fica SEMPRE em BUF1; HL volta apontando para o codigo,
; nao para o caminho. Antes ele devolvia HL=BUF1, e ai um comando que ainda
; precisasse ler o resto da linha - como o PUTN, que tem um segundo
; argumento - lia a virgula de dentro do buffer. Dava ?SN Error.
;
; Regra: caminho que comeca com '/' e absoluto e ignora o CWD. Qualquer
; outro e relativo e ganha o prefixo. "CD" com string vazia limpa.
um_arg:     ld      de, SCR
            call    arg_str
            push    hl              ; guarda o ponteiro do codigo
            ld      a, (CWDOK)
            cp      0A5h
            jr      nz, ua_cru      ; nunca houve CD
            ld      a, (SCR)
            cp      '/'
            jr      z, ua_cru       ; absoluto
            ld      a, (CWD)
            or      a
            jr      z, ua_cru       ; CWD vazio
            ld      hl, CWD         ; BUF1 = CWD + '/' + SCR
            ld      de, BUF1
            call    cola
            ld      a, '/'
            ld      (de), a
            inc     de
            ld      hl, SCR
            call    cola
            xor     a
            ld      (de), a
            pop     hl              ; HL = ponteiro do CODIGO, nao o caminho
            ret
ua_cru:     pop     hl              ; sem prefixo: copia SCR para BUF1
            push    hl              ; assim TODO chamador le de BUF1, e nao
            ld      hl, SCR         ; precisa guardar o ponteiro devolvido
            ld      de, BUF1
            call    cola
            xor     a
            ld      (de), a
            pop     hl              ; HL = ponteiro do CODIGO, nao o caminho
            ret

; copia a string NUL-terminada (HL) para (DE), sem o NUL. DE fica no fim.
cola:       ld      a, (hl)
            or      a
            ret     z
            ld      (de), a
            inc     de
            inc     hl
            jr      cola

dois_arg:   ld      de, BUF1
            call    arg_str
            ld      a, (hl)
            cp      ','
            jp      nz, SNERR
            inc     hl
            ld      de, BUF2
            call    arg_str
            ld      hl, BUF1
            ld      de, BUF2
            ret

; Fim de comando.
;
; RET, e nao "JP PRNTOK". O PRNTOK imprime "Ok" e volta ao MODO COMANDO -
; em modo direto parece certo, mas dentro de um programa ENCERRA o programa.
; Era o que fazia o jogo morrer na primeira linha que usasse um destes
; comandos. Quem chama deve ter o ponteiro do codigo em HL.
status:     ret     nc
st_err:     push    hl
            ld      hl, msg_err
            call    PRS
            pop     hl
            ret

; Apaga o caractere anterior na tela: volta, escreve espaco, volta.
; Substitui o eco do caractere apagado que o DODEL fazia - ver traduz56.py.
; OUTC preserva BC e HL, que o chamador ainda usa.
APAGA_TELA: ld      a, 08h
            call    OUTC
            ld      a, ' '
            call    OUTC
            ld      a, 08h
            jp      OUTC

copia3:     ld      bc, 3
            ldir
            ret

; HL = rotina nova, DE = onde escrever o JP
poe_jp:     ex      de, hl
            ld      (hl), 0C3h
            inc     hl
            ld      (hl), e
            inc     hl
            ld      (hl), d
            ret

; ------------------------------------------------------------- comandos

P_DELETE:   call    um_arg
            push    hl              ; guarda o ponteiro do codigo
            ld      hl, BUF1
            call    S_DELETE
            pop     hl
            jp      status

P_MKDIR:    call    um_arg
            call    S_MKDIR
            jp      status

P_BTON:     call    um_arg
            call    S_BTON
            jp      status

P_COPY:     call    dois_arg
            push    hl
            ld      hl, BUF1
            ld      de, BUF2
            call    S_COPY
            pop     hl
            jp      status

P_WON:      call    dois_arg
            call    S_WON
            jp      status

; 22h, 32h e 24h nao devolvem resposta: so avisam e voltam.
P_WOFF:     push    hl
            call    S_WOFF
            pop     hl
            ret
P_BTOFF:    push    hl
            call    S_BTOFF
            pop     hl
            ret

P_TLISTEN:  call    GETNUM          ; avalia a porta
            call    DEINT           ; FPREG -> DE
            push    hl
            call    S_TOPEN
            pop     hl
            jp      status

P_TSTOP:    push    hl
            call    S_TCLOSE        ; 24h nao leva porta
            pop     hl
            ret

; FILES: o ESP32 devolve os nomes separados por '|'. Trocamos por CRLF
; para a listagem sair legivel.
; FILES: o ESP32 devolve os nomes separados por '|'. Imprimimos assim
; mesmo - trocar por quebra de linha custava 14 bytes que a regiao de boot
; nao tem.
P_FILES:    call    um_arg
            push    hl              ; guarda o ponteiro do codigo
            ld      hl, BUF1
            ld      de, FBUF
            call    S_LIST
            jr      c, fi_err
            ld      hl, FBUF
            add     hl, bc
            ld      (hl), 0         ; PRS quer NUL no fim
            ld      hl, FBUF
            call    PRS
            call    PRNTCRLF
            pop     hl
            ret
fi_err:     pop     hl
            jp      st_err

; --------------------------------------------------------------- LOAD
;
; Le o arquivo e troca o vetor de entrada de linha (RINPUT, em RAM) por uma
; rotina nossa, que serve as linhas do arquivo. O interpretador nao percebe
; diferenca: o tokenizador, a insercao ordenada por numero de linha e os
; erros de sintaxe sao os de sempre. A primeira linha servida e "NEW".
P_LOAD:     call    um_arg
            ld      hl, BUF1
            ld      de, FBUF
            call    S_READ
            jp      c, st_err
            ld      a, b            ; cabe no buffer? (BC < 1F00h)
            cp      1Fh
            jr      c, ld_ok
            ld      hl, msg_big
            call    PRS
            jp      PRNTOK
ld_ok:      ld      hl, FBUF
            ld      (FPTR), hl
            add     hl, bc
            ld      (FEND), hl
            xor     a
            ld      (FNEW), a
            ld      hl, RINPUT      ; guarda o vetor original
            ld      de, LDIN
            call    copia3
            ld      hl, LD_LINHA    ; e desvia para nos
            ld      de, RINPUT
            call    poe_jp
            jp      PRNTOK

; Contrato igual ao do TTYLIN: enche BUFFER, termina com 0, devolve
; HL = BUFFER-1 e CF=0 (ver ENDINP no fonte original).
LD_LINHA:   ld      a, (FNEW)
            or      a
            jr      nz, ld_prox
            inc     a
            ld      (FNEW), a
            ld      hl, BUFFER      ; injeta "NEW"
            ld      (hl), 'N'
            inc     hl
            ld      (hl), 'E'
            inc     hl
            ld      (hl), 'W'
            inc     hl
            jr      ld_fim
ld_prox:    ld      hl, (FPTR)
            ld      de, (FEND)
            or      a
            sbc     hl, de
            jr      c, ld_cp
            ld      hl, LDIN        ; acabou: devolve o teclado
            ld      de, RINPUT
            call    copia3
            ld      hl, BUFFER
            jr      ld_fim
ld_cp:      ld      hl, (FPTR)
            ld      de, BUFFER
            ld      b, 70           ; o buffer do BASIC tem 72
ld_c1:      ld      a, (hl)
            cp      0Dh
            jr      z, ld_eol
            cp      0Ah
            jr      z, ld_eol
            ld      (de), a
            inc     de
            inc     hl
            djnz    ld_c1
            jr      ld_sv
ld_eol:     inc     hl              ; consome CR, LF ou os dois
            ld      a, (hl)
            cp      0Dh
            jr      z, ld_e2
            cp      0Ah
            jr      nz, ld_sv
ld_e2:      inc     hl
ld_sv:      ld      (FPTR), hl
            ex      de, hl
ld_fim:     ld      (hl), 0
            ld      hl, BUFFER-1
            jp      PRNTCRLF        ; emite CRLF, preserva HL, retorna

; --------------------------------------------------------------- SAVE
;
; Todo caractere de saida passa pelo "JP $0008" do OUTC, que roda em RAM.
; O SAVE reescreve esses 3 bytes para desviar a saida do LIST para um
; buffer, chama o LIST de verdade e devolve os bytes ao lugar - zero
; duplicacao do destokenizador. O mesmo truque no PRNTOK recupera o
; controle, porque o LIST termina saltando para la em vez de retornar.
P_SAVE:     call    um_arg
            ld      hl, OUT_TX
            ld      de, SVTX
            call    copia3
            ld      hl, SV_CHAR
            ld      de, OUT_TX
            call    poe_jp
            ld      hl, PRNTOK
            ld      de, SVOK
            call    copia3
            ld      hl, SV_FIM
            ld      de, PRNTOK
            call    poe_jp
            ld      hl, FBUF
            ld      (SVPTR), hl
            xor     a
            ld      (SVFULL), a
            ld      hl, sv_nul      ; string de codigo vazia = LIST tudo
            call    LIST            ; o LIST descarta este retorno e termina
                                    ; saltando para PRNTOK, agora SV_FIM
SV_FIM:     ld      hl, (STRSPC)    ; a pilha do BASIC mora no topo da RAM
            ld      sp, hl
            ld      hl, SVTX        ; desfaz os dois desvios
            ld      de, OUT_TX
            call    copia3
            ld      hl, SVOK
            ld      de, PRNTOK
            call    copia3
            ld      a, (SVFULL)     ; coube?
            or      a
            jr      z, sv_grava
            ld      hl, msg_big     ; nao: recusa em vez de truncar
            call    PRS
            jp      PRNTOK
sv_grava:   ld      hl, (SVPTR)
            ld      de, FBUF
            or      a
            sbc     hl, de
            ld      b, h
            ld      c, l
            push    hl
            ld      hl, BUF1
            ld      de, FBUF
            call    S_WRITE
            pop     hl
            jp      status

; Entra no lugar do "JP $0008". Preserva A e os flags, como o original.
SV_CHAR:    push    hl
            ld      hl, (SVPTR)
            push    af
            ld      a, h
            cp      high FBEND
            jr      nc, sv_cheio
            pop     af
            ld      (hl), a
            inc     hl
            ld      (SVPTR), hl
            pop     hl
            ret
sv_cheio:   ld      a, 1            ; anota o estouro: gravar truncado
            ld      (SVFULL), a     ; dizendo "Ok" seria perder o programa
            pop     af
            pop     hl
            ret

sv_nul:     defb    0

; --------------------------------------------------------------- GETN
;     GETN "/arquivo"      le um numero do arquivo
;
; O valor fica em RECN, de onde o BASIC le com DEEK. Nao da para um comando
; devolver valor direto - isso exigiria acrescentar uma FUNCAO, que mexe em
; outra tabela de tokens. Com o DEEK sai de graca.
;
; Arquivo inexistente nao e erro: devolve 0. E o que um recorde quer na
; primeira vez que roda.
P_GETN:     call    um_arg
            push    hl              ; guarda o ponteiro do codigo
            ld      hl, 0
            ld      (RECN), hl      ; 0 se nao der certo
            ld      hl, BUF1
            ld      de, FBUF
            call    S_READ
            jr      c, gn_sai       ; sem arquivo = zero, sem reclamar
            ld      a, b
            or      c
            jr      z, gn_sai       ; vazio = zero
            ld      hl, FBUF        ; converte o texto decimal
            ld      de, 0           ; DE = acumulador, HL = ponteiro
gn_lp:      ld      a, (hl)
            sub     '0'
            jr      c, gn_fim
            cp      10
            jr      nc, gn_fim
            push    hl              ; DE = DE*10 + digito
            push    af
            ld      h, d
            ld      l, e
            add     hl, hl          ; x2
            add     hl, hl          ; x4
            add     hl, de          ; x5
            add     hl, hl          ; x10
            pop     af
            ld      d, 0
            ld      e, a
            add     hl, de
            ex      de, hl          ; DE = total
            pop     hl
            inc     hl
            jr      gn_lp
gn_fim:     ld      (RECN), de
gn_sai:     pop     hl
            ret

; --------------------------------------------------------------- PUTN
;     PUTN "/arquivo", numero
P_PUTN:     call    um_arg          ; caminho -> BUF1, HL = codigo
            ld      a, (hl)
            cp      ','
            jp      nz, SNERR
            inc     hl
            call    GETNUM          ; avalia o numero
            call    DEINT           ; -> DE
            push    hl              ; guarda o ponteiro do codigo
            ld      hl, FBUF        ; converte DE em texto decimal
            ex      de, hl          ; HL = valor, DE = destino
            ld      bc, -10000
            call    pn_dig
            ld      bc, -1000
            call    pn_dig
            ld      bc, -100
            call    pn_dig
            ld      bc, -10
            call    pn_dig
            ld      a, l            ; a unidade
            add     a, '0'
            ld      (de), a
            inc     de
            ld      hl, FBUF        ; BC = quantos digitos sairam
            ex      de, hl
            or      a
            sbc     hl, de
            ld      b, h
            ld      c, l
            ld      hl, BUF1
            ld      de, FBUF
            call    S_WRITE
            pop     hl
            jp      status

; Um digito: quantas vezes BC (potencia NEGATIVA) cabe em HL.
; Sai sempre, inclusive zero a esquerda - e arquivo, nao tela.
pn_dig:     ld      a, '0'-1
pn_lp:      inc     a
            add     hl, bc          ; subtrai a potencia
            jr      c, pn_lp        ; ainda deu: conta mais um
            sbc     hl, bc          ; passou: desfaz (CF=0 aqui)
            ld      (de), a
            inc     de
            ret

; --------------------------------------------------------------- CD
; Guarda o diretorio corrente. Nao ha syscall para isso - o prefixo e
; aplicado aqui, no Z80, pelo um_arg.
P_CD:       ld      de, CWD
            call    arg_str
            ld      a, 0A5h
            ld      (CWDOK), a
            ret

; --------------------------------------------------------------- TSEND
;     TSEND "mensagem","1.2.3.4",porta
P_TSEND:    ld      de, BUF2        ; mensagem
            call    arg_str
            ld      a, (hl)
            cp      ','
            jp      nz, SNERR
            inc     hl
            ld      de, SCR         ; ip como texto
            call    arg_str
            ld      a, (hl)
            cp      ','
            jp      nz, SNERR
            inc     hl              ; passa da virgula
            call    GETNUM          ; avalia a expressao da porta
            call    DEINT           ; FPREG -> DE
            ld      (IPB+4), de     ; little-endian, como o ESP32 espera
            push    hl
            call    ip_bytes
            pop     hl
            ld      hl, IPB
            ld      de, BUF2
            call    S_TSEND
            jp      status

; "1.2.3.4" em SCR -> 4 bytes em IPB
ip_bytes:   ld      hl, SCR
            ld      de, IPB
            ld      b, 4
ip_oct:     ld      c, 0
ip_dig:     ld      a, (hl)
            sub     '0'
            jr      c, ip_fim
            cp      10
            jr      nc, ip_fim
            ld      a, c            ; c = c*10 + digito
            add     a, a
            ld      c, a
            add     a, a
            add     a, a
            add     a, c
            ld      c, a
            ld      a, (hl)
            sub     '0'
            add     a, c
            ld      c, a
            inc     hl
            jr      ip_dig
ip_fim:     ld      a, c
            ld      (de), a
            inc     de
            ld      a, (hl)
            cp      '.'
            jr      nz, ip_pr
            inc     hl
ip_pr:      djnz    ip_oct
            ret

msg_err:    defb    "Erro", CR, LF, 0
msg_big:    defb    "Grande", CR, LF, 0
