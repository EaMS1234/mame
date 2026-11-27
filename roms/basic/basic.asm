; ============================================================================
; basic.asm - NASCOM MS BASIC 4.7 como programa de boot (boot.bin)
;
; O BASIC de prateleira ocupa a ROM INTEIRA ($0000-$1FD9, 8154 de 8192 bytes)
; e reivindica o $2000 para a sua area de trabalho. Nessa forma ele e
; incompativel com a nossa BIOS: sem espaco em ROM, a tabela de syscalls do
; $0040 fica embaixo do codigo dele, e a area de trabalho cai exatamente onde
; o boot.bin carrega.
;
; A solucao: NAO colocar o BASIC na ROM. Ele vira so mais um programa no
; cartao SD, carregado em $2000 como qualquer outro. Isso funciona porque o
; BASIC conversa com a serial exatamente pelos vetores que a nossa BIOS ja
; oferece:
;
;     JP $0008   envia o caractere em A      <- bios_tx
;     RST 10H    recebe um caractere em A    <- bios_rx
;     RST 18H    tem byte esperando?         <- bios_status (Z=1 se nao)
;
; Nao e coincidencia: o Protocolo.pdf herdou essa convencao deste BASIC.
;
; Montar:  ./build-basic.sh
; ============================================================================

BASCLD      equ     2000h           ; onde o bootloader carrega a imagem.
                                    ; O fonte do Searle deriva TUDO disto:
                                    ;   org     BASCLD
                                    ;   WRKSPC  equ  BASCLD+20D0H  -> $40D0
                                    ; Entao a area de trabalho cai acima do
                                    ; codigo, e o teste de memoria do BASIC
                                    ; varre dali ate $FFFF sem se sobrescrever.

; Simbolos que o fonte do Searle espera do arquivo hospedeiro (minicomp.asm,
; que nao usamos): sao so caracteres de controle.
CR          equ     0Dh             ; carriage return
LF          equ     0Ah             ; line feed
EOS         equ     00h             ; terminador de string
CS          equ     0Ch             ; form feed - "limpa tela" do comando CLS

            include "nascom_basic.asm"

; ============================================================================
; LOAD e SAVE
;
; Acrescentados por nos. Os tokens reaproveitam SET e RESET, que no BASIC do
; Searle eram "reflections" mortas (JP 0000h) - ver traduz.py. Assim nenhum
; token se desloca e o resto do fonte fica intocado.
;
;       SAVE "/prog.bas"     grava o programa como TEXTO
;       LOAD "/prog.bas"     le um texto e o digita no interpretador
;
; O formato e TEXTO, nao o programa tokenizado. Custa alguns bytes a mais no
; cartao, mas significa que um .bas editado no PC carrega direto, e que um
; programa salvo aqui pode ser lido no PC. Era o ponto da coisa toda.
;
; COMO O LOAD FUNCIONA
; O laco de comandos le cada linha chamando GETLIN (= TTYLIN, ler da serial).
; Como a nossa imagem esta em RAM, o LOAD reescreve os 3 primeiros bytes de
; GETLIN ("LD HL,BUFFER") para um "JP LD_LINE", e passa a servir as linhas do
; arquivo. O interpretador nao percebe diferenca: o
; tokenizador, a insercao ordenada por numero de linha e os erros de sintaxe
; sao exatamente os de sempre. A primeira linha servida e "NEW", para o
; programa anterior sair do caminho - o mesmo efeito de voce digitar NEW.
;
; COMO O SAVE FUNCIONA
; Todo caractere de saida passa por MONOUT, que e um "JP 0008h" DENTRO DA
; NOSSA IMAGEM - e a imagem esta em RAM. Entao o SAVE reescreve esses 3
; bytes para desviar a saida do LIST para um buffer, chama o LIST de
; verdade, e devolve os bytes ao lugar. Zero duplicacao do destokenizador.
; O mesmo truque e usado em PRNTOK para recuperar o controle no fim, porque
; o LIST termina saltando para la em vez de retornar.
; ============================================================================

SYS_READFILE  equ   0046h           ; HL=caminho, DE=buffer -> BC=tamanho, CF=erro
SYS_WRITEFILE equ   0049h           ; HL=caminho, DE=dados, BC=tamanho -> CF=erro

FBUF          equ   0E000h          ; buffer do texto do arquivo
FBEND         equ   0FF00h          ; fim dele (7936 bytes)
;
; O buffer vive ACIMA de toda a memoria que o BASIC usa. Para isso o
; "Memory top?" precisa ser respondido com 57343 ($DFFF) - o basic_run.py ja
; faz isso. Respondendo com Enter (autodetecta ate $FFFF), a pilha do BASIC
; desce do topo e colide com este buffer em programas grandes.
;
; $E000 e o endereco mais ALTO possivel para um buffer de 8 KiB, e por isso o
; mais barato: cada byte abaixo dele seria um byte a menos para os programas.
; Com $DFFF de topo sobram 40292 bytes livres no BASIC; com $BFFF seriam
; 32100.

; ---------------------------------------------------------------------------
; LOAD "caminho"
; ---------------------------------------------------------------------------
LD_LOAD:
            call    fs_path         ; caminho -> fpath
            ld      hl, fpath
            ld      de, FBUF
            call    SYS_READFILE
            jp      c, fs_erro
            ld      a, b            ; cabe no buffer? (BC < 1F00h)
            cp      1Fh
            jr      c, ld_ok
            ld      hl, msg_grande
            jp      fs_msg
ld_ok:
            ld      hl, FBUF        ; delimita o texto
            ld      (fptr), hl
            add     hl, bc
            ld      (fend), hl
            xor     a               ; ainda falta injetar o "NEW"
            ld      (fnew), a

            ld      hl, GETLIN      ; guarda os 3 bytes originais de GETLIN
            ld      de, ld_sav
            call    fs_copia3
            ld      hl, LD_LINE     ; e desvia para nos
            ld      de, GETLIN
            call    fs_patch
            jp      PRNTOK          ; a partir daqui o GETCMD nos chama

; LD_LINE - substitui TTYLIN enquanto houver arquivo.
; Contrato identico ao de TTYLIN: enche BUFFER, termina com 0, devolve
; HL = BUFFER-1 e CF=0 (ver o ENDINP do fonte original).
LD_LINE:
            ld      a, (fnew)       ; primeira chamada: injeta "NEW"
            or      a
            jr      nz, ld_linha
            inc     a
            ld      (fnew), a
            ld      hl, BUFFER
            ld      (hl), 'N'
            inc     hl
            ld      (hl), 'E'
            inc     hl
            ld      (hl), 'W'
            inc     hl
            jr      ld_fim

ld_linha:
            ld      hl, (fptr)
            ld      de, (fend)
            or      a               ; acabou o arquivo?
            sbc     hl, de
            jr      c, ld_copia
            ; acabou: devolve o teclado e entrega uma linha vazia. O GETCMD
            ; descarta a linha vazia e chama GETLIN outra vez - ja restaurado.
            ld      hl, ld_sav
            ld      de, GETLIN
            call    fs_rest3
            ld      hl, BUFFER
            jr      ld_fim

ld_copia:
            ld      hl, (fptr)
            ld      de, BUFFER
            ld      b, LINELEN      ; nao estoura o buffer de linha
ld_cp:
            ld      a, (hl)
            cp      0Dh             ; CR termina a linha
            jr      z, ld_eol
            cp      0Ah             ; LF termina a linha
            jr      z, ld_eol
            ld      (de), a
            inc     de
            inc     hl
            djnz    ld_cp
            jr      ld_salva
ld_eol:
            inc     hl              ; consome o terminador
            ld      a, (hl)         ; e o segundo, se for CRLF ou LFCR
            cp      0Dh
            jr      z, ld_eol2
            cp      0Ah
            jr      nz, ld_salva
ld_eol2:
            inc     hl
ld_salva:
            ld      (fptr), hl
            ex      de, hl          ; HL = fim do texto em BUFFER
ld_fim:
            ld      (hl), 0         ; termina o buffer
            ld      hl, BUFFER-1    ; contrato do TTYLIN
            jp      PRNTCRLF        ; emite CRLF, preserva HL, retorna

; ---------------------------------------------------------------------------
; SAVE "caminho"
; ---------------------------------------------------------------------------
SV_SAVE:
            call    fs_path
            ld      hl, MONOUT      ; guarda e desvia a saida de caractere
            ld      de, sv_mon
            call    fs_copia3
            ld      hl, SV_CHAR
            ld      de, MONOUT
            call    fs_patch
            ld      hl, PRNTOK      ; guarda e desvia o fim do LIST
            ld      de, sv_ok
            call    fs_copia3
            ld      hl, SV_DONE
            ld      de, PRNTOK
            call    fs_patch

            ld      hl, FBUF
            ld      (sv_ptr), hl
            xor     a
            ld      (sv_full), a    ; ainda nao estourou o buffer
            ld      hl, sv_vazio    ; string de codigo vazia = "LIST tudo"
            call    LIST            ; o LIST descarta este endereco de
                                    ; retorno ("POP BC") e termina saltando
                                    ; para PRNTOK, que agora e SV_DONE.
SV_DONE:
            ; Recoloca a pilha onde o BASIC a mantem: no fim do espaco de
            ; trabalho, crescendo para baixo a partir do topo da RAM. E
            ; exatamente o que o CLREG do proprio BASIC faz.
            ;
            ; NAO use "ld sp,STACK" aqui. STACK (WRKSPC+66h) e uma pilha
            ; TEMPORARIA de 102 bytes que o WARMST usa antes do CLREG; a
            ; partir dela a pilha desce direto sobre a area de trabalho e
            ; corrompe BASTXT, STRSPC e os vetores "JP 0000h" que moram
            ; ali - o SAVE funcionava e o comando SEGUINTE reiniciava a
            ; maquina.
            ld      hl, (STRSPC)
            ld      sp, hl
            ld      hl, sv_mon      ; desfaz os dois patches
            ld      de, MONOUT
            call    fs_rest3
            ld      hl, sv_ok
            ld      de, PRNTOK
            call    fs_rest3

            ld      a, (sv_full)    ; o listado coube no buffer?
            or      a
            jr      z, sv_grava
            ld      hl, msg_grande  ; nao: recusa em vez de truncar
            jp      fs_msg
sv_grava:
            ld      hl, (sv_ptr)    ; BC = quantos bytes o LIST produziu
            ld      de, FBUF
            or      a
            sbc     hl, de
            ld      b, h
            ld      c, l
            ld      hl, fpath
            ld      de, FBUF
            call    SYS_WRITEFILE
            jp      c, fs_erro
            ld      hl, msg_salvo
            jp      fs_msg

; SV_CHAR - entra no lugar de MONOUT. Preserva A e os flags, como o
; "JP 0008h" original (bios_tx preserva tudo).
SV_CHAR:
            push    hl
            ld      hl, (sv_ptr)
            push    af
            ld      a, h            ; buffer cheio? entao descarta
            cp      high FBEND
            jr      nc, sv_cheio
            pop     af
            ld      (hl), a
            inc     hl
            ld      (sv_ptr), hl
            pop     hl
            ret
sv_cheio:                           ; buffer cheio: descarta o byte, mas
            ld      a, 1            ; ANOTA - gravar um arquivo truncado
            ld      (sv_full), a    ; dizendo "Gravado" seria perder o
            pop     af              ; programa do usuario em silencio
            pop     hl
            ret

sv_vazio:   defb    0

; ---------------------------------------------------------------------------
; auxiliares
; ---------------------------------------------------------------------------

; fs_path - le o literal entre aspas apontado por HL para fpath.
; Aceita so literal ("/x.bas"), nao variavel de string - e o que cabe.
fs_path:
fs_sp:      ld      a, (hl)
            cp      ' '
            jr      nz, fs_asp
            inc     hl
            jr      fs_sp
fs_asp:     cp      '"'
            jp      nz, SNERR       ; Syntax Error, como qualquer outro
            inc     hl
            push    de
            ld      de, fpath
            ld      b, 39           ; cabe no fpath, com o NUL
fs_cp:      ld      a, (hl)
            or      a
            jr      z, fs_fim
            cp      '"'
            jr      z, fs_fim2
            ld      (de), a
            inc     de
            inc     hl
            djnz    fs_cp
fs_fim2:    inc     hl
fs_fim:     xor     a
            ld      (de), a
            pop     de
            ret

fs_copia3:  ld      bc, 3           ; HL -> DE, 3 bytes
            ldir
            ret

fs_rest3:   ld      bc, 3
            ldir
            ret

fs_patch:   ex      de, hl          ; HL = destino, DE = rotina nova
            ld      (hl), 0C3h      ; JP
            inc     hl
            ld      (hl), e
            inc     hl
            ld      (hl), d
            ret

fs_erro:    ld      hl, msg_erro
fs_msg:     call    PRS
            jp      PRNTOK

msg_erro:   defb    "Erro de arquivo", CR, LF, 0
msg_grande: defb    "Programa grande demais (max 7936)", CR, LF, 0
msg_salvo:  defb    "Gravado", CR, LF, 0

fpath:      defs    40
fptr:       defw    0
fend:       defw    0
fnew:       defb    0
ld_sav:     defs    3       ; 3 bytes originais de GETLIN
sv_ptr:     defw    0
sv_full:    defb    0       ; 1 = o LIST nao coube no buffer
sv_mon:     defs    3
sv_ok:      defs    3

; ---------------------------------------------------------------------------
; PRNTHL_NEW - imprime HL em decimal, sem zeros a esquerda.
;
; Substitui o PRNTHL do fonte, que esta quebrado e imprime sempre "0" (ver a
; explicacao em traduz.py). Divisoes sucessivas por 10000/1000/100/10, que e
; tudo que o caso de uso - numero de linha do LIST e do "Error in NNN" -
; precisa. Nao preserva registradores; o original tambem nao preservava.
; ---------------------------------------------------------------------------
PRNTHL_NEW:
            ld      b, 0            ; B=0 enquanto so vimos zeros a esquerda
            ld      de, 10000
            call    pn_dig
            ld      de, 1000
            call    pn_dig
            ld      de, 100
            call    pn_dig
            ld      de, 10
            call    pn_dig
            ld      a, l            ; a unidade sempre sai
            add     a, '0'
            jp      OUTC            ; o RET do OUTC volta para quem chamou

pn_dig:
            ld      c, '0'-1
pn_lp:
            inc     c
            or      a               ; limpa o carry para o sbc
            sbc     hl, de
            jr      nc, pn_lp
            add     hl, de          ; desfaz a ultima subtracao
            ld      a, c
            cp      '0'
            jr      nz, pn_out      ; digito significativo: imprime
            ld      a, b            ; zero a esquerda: so imprime se ja
            or      a               ; houve algum digito antes
            ret     z
            ld      a, c
pn_out:
            ld      b, 1
            jp      OUTC
