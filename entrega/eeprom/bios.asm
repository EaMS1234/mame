; ============================================================================
; bios.asm - ROM $0000-$1FFF do computador Z80 + ESP32
;
; Substitui o bootloader.asm original, mantendo o mesmo protocolo de upload,
; mas adicionando o que o Protocolo.pdf exige:
;   - vetores RST em $0000/$0008/$0010/$0018
;   - tabela de chamadas de sistema em enderecos fixos a partir de $0040
;   - rotinas que falam o protocolo [opcode][payload][EOT] com o ESP32
;
; Montar:  pasmo --bin roms/8bits_56k/bios.asm roms/8bits_56k/bios.bin
; ============================================================================

SIO_AD      EQU     00h             ; canal A - dados
SIO_BD      EQU     01h             ; canal B - dados
SIO_AC      EQU     02h             ; canal A - controle/status
SIO_BC      EQU     03h             ; canal B - controle/status

; Divisor do clock do SIO. Ver o bloco grande antes de sio_init: o baud sai
; de "clock nos pinos TxCA/RxCA / divisor", entao isto DEPENDE DA PLACA.
;   84h  = x32 -> 115200 com clock de 3,6864 MHz   <<< padrao
;   0C4h = x64 -> 115200 com clock de 7,3728 MHz
; O build-entrega.sh gera as duas versoes trocando esta linha.
SIO_WR4     EQU     84h

; Sinalizador: com 1 aqui, o RST 18h sempre responde "sem tecla".
;
; Existe porque o MS BASIC checa Ctrl+C entre CADA comando do programa
; (RUNCNT -> TSTBRK), e essa checagem LE a tecla pendente e a DESCARTA se
; nao for Ctrl+C, Esc ou Ctrl+S. Um programa que leia o teclado por conta
; propria (INP) disputa cada tecla com o interpretador e perde metade.
;
; Com o sinalizador ligado o TSTBRK nunca ve tecla, e o programa fica com
; todas. O preco e que Ctrl+C para de interromper o programa - quem liga
; precisa oferecer a propria saida. Em BASIC: POKE -16,1 liga, POKE -16,0
; desliga.
BRKOFF      EQU     0FFF0h

LOAD_BASE   EQU     2000h           ; onde o boot.bin e carregado
EOT         EQU     04h             ; fim de requisicao
SEP         EQU     7Ch             ; '|' separador de argumentos
OK          EQU     00h
ERRO        EQU     0FFh

; ============================================================================
; VETORES
; ============================================================================
            ORG     0000h
            di
            jp      bios_init

            ORG     0008h           ; RST 08h: imprime A
            jp      bios_putchar

            ORG     0010h           ; RST 10h: recebe em A
            jp      bios_rx

            ORG     0018h           ; RST 18h: status do SIO em A
            jp      bios_status

            ORG     0038h           ; IM 1 - nao usamos interrupcoes
            ei
            ret

; ============================================================================
; TABELA DE CHAMADAS DE SISTEMA (enderecos fixos, conforme o protocolo)
; ============================================================================
            ORG     0040h
            jp      sys_print       ; 0040h  opcode 01h
            jp      sys_getchar     ; 0043h  opcode 02h
            jp      sys_readfile    ; 0046h  opcode 11h
            jp      sys_writefile   ; 0049h  opcode 12h
            jp      sys_delete      ; 004Ch  opcode 13h
            jp      sys_copy        ; 004Fh  opcode 14h
            jp      sys_list        ; 0052h  opcode 15h
            jp      sys_mkdir       ; 0055h  opcode 16h
            jp      sys_wifi_on     ; 0058h  opcode 21h
            jp      sys_wifi_off    ; 005Bh  opcode 22h
            jp      sys_tcp_open    ; 005Eh  opcode 23h
            jp      sys_tcp_close   ; 0061h  opcode 24h
            jp      sys_tcp_send    ; 0064h  opcode 25h
            jp      sys_bt_on       ; 0067h  opcode 31h
            jp      sys_bt_off      ; 006Ah  opcode 32h
            jp      sys_timer       ; 006Dh  opcode 41h

; ============================================================================
; PRIMITIVAS DE SERIAL
; ============================================================================
            ORG     0100h

; RST 08h - imprime um caractere.
;
; Vai ENQUADRADO como a syscall 01h: [01h][caractere][04h]. Nao e o byte
; cru.
;
; Motivo: com o byte cru, o fio carrega duas coisas misturadas - pedidos de
; protocolo e texto solto - e o host nao tem como saber qual e qual. Os
; opcodes de rede batem em ASCII imprimivel ('"' e 22h, 'A' e 41h), entao
; digitar uma aspa derrubava o terminal. Enquadrando, TODO byte no fio e
; protocolo e a ambiguidade acaba.
;
; Custa 3 bytes por caractere. O bios_tx cru continua existindo e e o que o
; bootloader e as proprias syscalls usam - eles ja montam o enquadramento.
;
; Preserva A e os flags, como a versao antiga.
bios_putchar:
            push    af
            ld      a, 01h
            call    bios_tx
            pop     af
            push    af
            call    bios_tx
            ld      a, EOT
            call    bios_tx
            pop     af
            ret

bios_tx:                            ; A = byte a transmitir. Preserva tudo.
            push    af
bios_tx_w:
            in      a, (SIO_AC)
            bit     2, a            ; Tx Buffer Empty?
            jr      z, bios_tx_w
            pop     af
            out     (SIO_AD), a
            ret

bios_rx:                            ; retorna A = byte recebido (bloqueante)
            in      a, (SIO_AC)
            rra                     ; bit 0 = Rx Character Available -> carry
            jr      nc, bios_rx
            in      a, (SIO_AD)
            ret

bios_status:                        ; retorna A=1 e Z=0 se ha byte esperando,
                                    ; A=0 e Z=1 se nao ha.
            ld      a, (BRKOFF)     ; o programa pediu o teclado so para ele?
            or      a
            jr      nz, bios_mudo
            in      a, (SIO_AC)
            and     01h             ; bit 0 = Rx Character Available
            ret                     ; DESVIO do protocolo: devolvemos 0/1 com os
                                    ; flags ajustados, nao o RR0 cru. Motivo: o
                                    ; "in a,(n)" NAO altera flags, e todo
                                    ; chamador quer testar "tem byte?" com um
                                    ; simples "ret z" / "jr z". O NASCOM BASIC
                                    ; faz exatamente isso (TSTBRK: RST 18H /
                                    ; RET Z), e com o RR0 cru ele enxergaria
                                    ; tecla pressionada o tempo todo.
bios_mudo:  xor     a               ; "sem tecla" - ver BRKOFF
            ret

; ---------------------------------------------------------------------------
; tx_str: transmite a string NUL-terminada apontada por HL (sem o NUL).
;         Retorna HL apontando para o NUL. Destroi A.
; ---------------------------------------------------------------------------
tx_str:
            ld      a, (hl)
            or      a
            ret     z
            call    bios_tx
            inc     hl
            jr      tx_str

; ---------------------------------------------------------------------------
; rx_status: le 1 byte de resposta. CF=0 se 00h (sucesso), CF=1 se qualquer
;            outra coisa (FFh = erro). Destroi A.
; ---------------------------------------------------------------------------
rx_status:
            call    bios_rx
            or      a               ; A == 00h ?
            ret     z               ; CF=0 (or a sempre limpa o carry)
            scf                     ; CF=1 -> erro
            ret

; ---------------------------------------------------------------------------
; rx_word: le 2 bytes little-endian da serial para HL. Destroi A.
; ---------------------------------------------------------------------------
rx_word:
            call    bios_rx
            ld      l, a
            call    bios_rx
            ld      h, a
            ret

; ---------------------------------------------------------------------------
; send_op_str  : A = opcode, HL = string  -> envia [op][str][EOT]
; send_op_2str : A = opcode, HL = str1, DE = str2 -> [op][s1]['|'][s2][EOT]
; send_op_only : A = opcode -> envia [op][EOT]
; ---------------------------------------------------------------------------
send_op_str:
            call    bios_tx
            call    tx_str
            ld      a, EOT
            jp      bios_tx

send_op_2str:
            call    bios_tx
            call    tx_str
            ld      a, SEP
            call    bios_tx
            ex      de, hl
            call    tx_str
            ld      a, EOT
            jp      bios_tx

send_op_only:
            call    bios_tx
            ld      a, EOT
            jp      bios_tx

; ---------------------------------------------------------------------------
; rx_data: le a resposta de um pedido que devolve bytes (11h e 15h).
;          DE = buffer destino.
;          Saida: CF=0 e BC = quantidade lida; CF=1 em caso de erro.
; ---------------------------------------------------------------------------
rx_data:
            call    rx_status
            ret     c
            call    rx_word         ; HL = 16 bits baixos do tamanho
            push    hl
            call    rx_word         ; HL = 16 bits altos (tem de ser 0)
            ld      a, h
            or      l
            pop     bc              ; BC = tamanho
            jr      nz, rx_data_big
            ld      a, b
            or      c
            ret     z               ; vazio: CF=0, BC=0
            push    bc              ; guarda o tamanho: o laco abaixo zera BC
rx_data_loop:
            call    bios_rx
            ld      (de), a
            inc     de
            dec     bc
            ld      a, b
            or      c
            jr      nz, rx_data_loop
            pop     bc              ; devolve o tamanho ao chamador
            or      a               ; A=0 aqui, entao isto so limpa o carry
            ret
rx_data_big:
            scf                     ; maior que 64 KiB: impossivel nesta maquina
            ret

; ============================================================================
; CHAMADAS DE SISTEMA
; ============================================================================

; --- 01h: imprime a string NUL-terminada em HL. Sem resposta. ---
sys_print:
            ld      a, 01h
            jp      send_op_str

; --- 02h: aguarda um caractere do terminal. Retorna em A. Sem requisicao. ---
sys_getchar:
            jp      bios_rx

; --- 11h: le arquivo. HL = caminho, DE = buffer. CF=0 e BC = tamanho. ---
sys_readfile:
            push    de
            ld      a, 11h
            call    send_op_str
            pop     de
            jp      rx_data

; --- 12h: salva arquivo. HL = caminho, DE = dados, BC = tamanho. CF=0 ok. ---
sys_writefile:
            push    bc
            push    de
            ld      a, 12h
            call    bios_tx
            call    tx_str
            ld      a, SEP
            call    bios_tx
            pop     de
            pop     bc
            ld      a, c            ; tamanho em 4 bytes little-endian
            call    bios_tx
            ld      a, b
            call    bios_tx
            xor     a
            call    bios_tx
            call    bios_tx
            ld      a, b
            or      c
            jr      z, sys_wf_end
sys_wf_loop:
            ld      a, (de)
            call    bios_tx
            inc     de
            dec     bc
            ld      a, b
            or      c
            jr      nz, sys_wf_loop
sys_wf_end:
            ld      a, EOT
            call    bios_tx
            jp      rx_status

; --- 13h: apaga arquivo ou diretorio. HL = caminho. CF=0 ok. ---
sys_delete:
            ld      a, 13h
            call    send_op_str
            jp      rx_status

; --- 14h: copia. HL = origem, DE = destino. CF=0 ok. ---
sys_copy:
            ld      a, 14h
            call    send_op_2str
            jp      rx_status

; --- 15h: lista diretorio. HL = caminho, DE = buffer. CF=0 e BC = tamanho. ---
sys_list:
            push    de
            ld      a, 15h
            call    send_op_str
            pop     de
            jp      rx_data

; --- 16h: cria diretorio. HL = caminho. CF=0 ok. ---
sys_mkdir:
            ld      a, 16h
            call    send_op_str
            jp      rx_status

; --- 21h: conecta ao WiFi. HL = SSID, DE = senha. CF=0 ok. ---
sys_wifi_on:
            ld      a, 21h
            call    send_op_2str
            jp      rx_status

; --- 22h: desconecta do WiFi. Sem resposta. ---
sys_wifi_off:
            ld      a, 22h
            jp      send_op_only

; --- 23h: abre socket TCP. DE = porta. CF=0 ok.
;     ATENCAO: o callback via CALL (HL) descrito no protocolo NAO esta
;     implementado - depende de interrupcoes, que estao desligadas. ---
sys_tcp_open:
            ld      a, 23h
            call    bios_tx
            ld      a, e
            call    bios_tx
            ld      a, d
            call    bios_tx
            ld      a, EOT
            call    bios_tx
            jp      rx_status

; --- 24h: fecha socket TCP. Sem resposta. ---
sys_tcp_close:
            ld      a, 24h
            jp      send_op_only

; --- 25h: envia TCP. HL = bloco [ip(4)][porta(2)], DE = texto. CF=0 ok. ---
sys_tcp_send:
            ld      a, 25h
            call    bios_tx
            ld      b, 4            ; ip
sys_ts_ip:
            ld      a, (hl)
            call    bios_tx
            inc     hl
            djnz    sys_ts_ip
            ld      a, SEP
            call    bios_tx
            ld      b, 2            ; porta
sys_ts_port:
            ld      a, (hl)
            call    bios_tx
            inc     hl
            djnz    sys_ts_port
            ex      de, hl
            call    tx_str
            ld      a, EOT
            call    bios_tx
            jp      rx_status

; --- 31h: conecta HID bluetooth. HL = nome. CF=0 ok. ---
sys_bt_on:
            ld      a, 31h
            call    send_op_str
            jp      rx_status

; --- 32h: encerra bluetooth. Sem resposta. ---
sys_bt_off:
            ld      a, 32h
            jp      send_op_only

; --- 41h: le o timer. DE = buffer de 4 bytes (little-endian). ---
sys_timer:
            ld      a, 41h
            call    send_op_only
            ld      b, 4
sys_tm_loop:
            call    bios_rx
            ld      (de), a
            inc     de
            djnz    sys_tm_loop
            ret

; ============================================================================
; INICIALIZACAO E BOOTLOADER
;
; O protocolo de upload (pacotes de 3 bytes com eco) foi mantido byte a byte
; igual ao bootloader.asm original, para o serial.py continuar funcionando
; sem alteracao. A unica mudanca: antes do JP, o SIO e RECONFIGURADO, para
; que o programa carregado ja possa usar RST 08h / RST 10h direto.
; ============================================================================
bios_init:
            di
            ld      sp, 0000h       ; pilha no topo da RAM

            xor     a               ; a RAM comeca com lixo: sem isto o
            ld      (BRKOFF), a     ; Ctrl+C poderia nascer desligado

            ld      a, 18h          ; reset do canal B (mantem INT inativa)
            out     (SIO_BC), a

            call    sio_setup       ; configura o canal A

            exx                     ; zera a janela de 32 bits do DEADBEEF
            ld      hl, 0000h
            ld      d, h
            ld      e, l
            exx

            ld      hl, boot_str    ; anuncia-se: 10h + "/boot.bin"
            call    tx_str

rx_packet:
            call    bios_rx         ; N baixo
            ld      b, a
            call    bios_rx         ; N alto
            ld      c, a
            call    bios_rx         ; dado
            ld      d, a

            ld      l, b            ; HL = N
            ld      h, c
            ld      a, h            ; HL = LOAD_BASE + N
            add     a, high LOAD_BASE
            ld      h, a            ; soma de verdade, nao "set 5,h".
                                    ; Soma no H, e nao "add hl,de": DE nao
                                    ; esta livre - D carrega o byte de dado
                                    ; que ainda vai ser gravado e ecoado.
                                    ; LOAD_BASE termina em 00h, entao somar
                                    ; o byte alto e exato.
                                    ; O "set 5,h" era um OR: funcionava so
                                    ; enquanto N cabia em 13 bits, e acima
                                    ; disso gravava em endereco errado EM
                                    ; SILENCIO. Com a soma, N vai ate 16
                                    ; bits e a regiao de boot pode crescer.
            ld      (hl), d

            ld      a, b            ; ecoa os 3 bytes de volta
            call    bios_tx
            ld      a, c
            call    bios_tx
            ld      a, d
            call    bios_tx

            ld      a, b            ; fim por N == 7FFFh?
            inc     a
            jr      nz, check_magic
            ld      a, c
            cp      7Fh
            jr      z, boot_jump

check_magic:                        ; fim pelos ultimos 4 bytes == DEADBEEF
            ld      a, d
            exx
            ld      d, e
            ld      e, h
            ld      h, l
            ld      l, a
            ld      a, d
            cp      0DEh
            jr      nz, magic_miss
            ld      a, e
            cp      0ADh
            jr      nz, magic_miss
            ld      a, h
            cp      0BEh
            jr      nz, magic_miss
            ld      a, l
            cp      0EFh
            jr      z, boot_jump_x
magic_miss:
            exx
            jr      rx_packet

boot_jump_x:
            exx
boot_jump:
            di
            ; NAO resetamos o SIO aqui (o bootloader original resetava).
            ; O reset cortava o eco do ultimo pacote no meio, gerando bytes
            ; de lixo, e ainda obrigava o programa carregado a reconfigurar
            ; a serial. Deixando o SIO intacto, o eco sai completo e o
            ; programa ja encontra RST 08h/10h funcionando.
            ld      sp, 0000h
            jp      LOAD_BASE

; ---------------------------------------------------------------------------
sio_setup:
            ld      hl, sio_init
            ld      b, sio_init_end - sio_init
            ld      c, SIO_AC
            otir
            ret

; ---------------------------------------------------------------------------
; ATENCAO - o baud rate depende do CLOCK DA PLACA, nao deste arquivo.
;
; O Z80 SIO nao tem registrador de baud rate. Ele faz:
;
;       baud = clock nos pinos TxCA/RxCA  /  divisor do WR4
;
; Com o divisor x32 abaixo, 115200 exige um clock de 3,6864 MHz no SIO.
; Se a placa alimentar o SIO com 7,3728 MHz (o cristal do esquematico
; original do Grant Searle vai direto para os pinos de clock do serial),
; este x32 produziria 230400 - o DOBRO - e nada seria entendido. O sintoma
; e "nao aparece nada" ou lixo na tela, que nao aponta para a causa.
;
;       clock 3,6864 MHz  ->  x32  ->  WR4 = 84h   <<< e o nosso caso
;       clock 7,3728 MHz  ->  x64  ->  WR4 = 0C4h
;
; Em 26/11/2026 a equipe indicou 3,6864 MHz, mas SEM confirmacao na placa.
; Para confirmar: ver o que chega nos pinos TxCA/RxCA do SIO - se vem
; direto do oscilador sao 7,3728 MHz; se passa por um divisor, 3,6864.
; Se o clock mudar, troque 84h por 0C4h aqui e BAUD*32 por BAUD*64 em
; src/mame/computador_8bits/56k.cpp.
; ---------------------------------------------------------------------------
sio_init:
            db      18h             ; WR0: Channel Reset
            db      04h, SIO_WR4    ; WR4: divisor, 1 stop bit, sem paridade
            db      03h, 0C1h       ; WR3: Rx 8 bits, Rx Enable
            db      05h, 0EAh       ; WR5: DTR, Tx 8 bits, Tx Enable, RTS
            db      01h, 00h        ; WR1: interrupcoes desabilitadas
sio_init_end:

boot_str:
            db      10h, "/boot.bin", 0
