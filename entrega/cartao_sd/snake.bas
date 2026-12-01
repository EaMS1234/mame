5 CLEAR 900: REM o BASIC reserva so 50 bytes de string por padrao
6 POKE -16,1: REM teclado so para nos: ver BRKOFF na bios.asm
7 REM   sem isto o interpretador le a tecla antes do INP e descarta
10 REM ---- SNAKE ----  Z80 + ESP32
20 REM recorde guardado em /snake.rec pelo GETN/PUTN
30 LA=30: AL=18: REM largura e altura da arena
40 GOSUB 900: REM tabelas de string (ANSI)
50 GETN "/snake.rec": RE=DEEK(-1504)
60 DIM GX(600),GY(600),GR(31,19)
100 REM ---- inicio de partida ----
110 PRINT E$;"2J";E$;"?25l";: REM limpa a tela e esconde o cursor
120 GOSUB 800: REM moldura
130 FOR I=1 TO LA: FOR J=1 TO AL: GR(I,J)=0: NEXT J: NEXT I
140 CB=1: CA=1: TM=3
150 X=15: Y=9: DX=1: DY=0: PO=0
160 FOR I=1 TO TM: GX(I)=X: GY(I)=Y: GR(X,Y)=1: NEXT I
170 CB=TM: CA=1
180 GOSUB 700: REM fruta
190 GOSUB 600: REM placar
200 REM ---- laco principal ----
210 IF (INP(2) AND 1)=0 THEN 260
220 K=INP(0)
230 IF (K=87 OR K=119) AND DY=0 THEN DX=0: DY=-1
240 IF (K=83 OR K=115) AND DY=0 THEN DX=0: DY=1
250 IF (K=65 OR K=97) AND DX=0 THEN DX=-1: DY=0
255 IF (K=68 OR K=100) AND DX=0 THEN DX=1: DY=0
256 IF K=81 OR K=113 THEN 500
260 X=X+DX: Y=Y+DY
270 IF X<1 OR X>LA OR Y<1 OR Y>AL THEN 500
280 IF GR(X,Y)=1 THEN 500
290 REM ---- cresce ou anda ----
300 IF X=FX AND Y=FY THEN 400
310 TX=GX(CA): TY=GY(CA): GR(TX,TY)=0
320 PRINT E$;N$(TY+2);";";N$(TX*2);"H  ";
330 CA=CA+1: IF CA>600 THEN CA=1
340 GOTO 450
400 PO=PO+1: GOSUB 600: GOSUB 700
450 CB=CB+1: IF CB>600 THEN CB=1
460 GX(CB)=X: GY(CB)=Y: GR(X,Y)=1
470 PRINT E$;N$(Y+2);";";N$(X*2);"H**";
480 FOR D=1 TO 60: NEXT D: REM velocidade
490 GOTO 210
500 REM ---- fim de jogo ----
510 PRINT E$;N$(AL+4);";1H";
520 PRINT "Fim de jogo. Pontos:";PO
530 IF PO<=RE THEN 570
540 RE=PO
550 PUTN "/snake.rec",RE
560 PRINT "NOVO RECORDE!"
570 PRINT "Recorde:";RE
575 IF (INP(2) AND 1)<>0 THEN K=INP(0): GOTO 575
576 REM   joga fora as teclas que sobraram da partida; sem isto uma delas
577 REM   responde a pergunta sozinha e o jogo termina
580 PRINT "Outra? (s/n) ";
590 IF (INP(2) AND 1)=0 THEN 590
595 K=INP(0): IF K=83 OR K=115 THEN 110
596 POKE -16,0: PRINT E$;"?25h";: PRINT: END
600 REM ---- placar ----
610 PRINT E$;"1;1H";"Pontos:";PO;"  Recorde:";RE;"  (WASD, Q sai)   ";
620 RETURN
700 REM ---- nova fruta ----
710 FX=INT(RND(1)*LA)+1: FY=INT(RND(1)*AL)+1
720 IF GR(FX,FY)=1 THEN 710
730 PRINT E$;N$(FY+2);";";N$(FX*2);"H()";
740 RETURN
800 REM ---- moldura ----
810 PRINT E$;"2;1H+";
820 FOR I=1 TO LA*2: PRINT "-";: NEXT I
830 PRINT "+";
840 FOR J=1 TO AL
850 PRINT E$;N$(J+2);";1H|";E$;N$(J+2);";";N$(LA*2+2);"H|";
860 NEXT J
870 PRINT E$;N$(AL+3);";1H+";
880 FOR I=1 TO LA*2: PRINT "-";: NEXT I
890 PRINT "+";: RETURN
900 REM ---- tabelas ----
910 E$=CHR$(27)+"["
920 DIM N$(70)
930 FOR I=1 TO 70: N$(I)=MID$(STR$(I),2): NEXT I
940 RETURN
