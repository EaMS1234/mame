10 PRINT
20 PRINT "=== CALCULADORA Z80 ==="
30 PRINT "digite F em qualquer pergunta para sair"
40 PRINT
50 INPUT "1o numero       ";A$
60 IF A$="F" THEN 900
70 A=VAL(A$)
80 INPUT "operacao + - * /";O$
90 IF O$="F" THEN 900
100 V=0
110 IF O$="+" THEN V=1
120 IF O$="-" THEN V=1
130 IF O$="*" THEN V=1
140 IF O$="/" THEN V=1
150 IF V=1 THEN 200
160 PRINT "   nao conheco a operacao ";O$
170 PRINT: GOTO 50
200 INPUT "2o numero       ";B$
210 IF B$="F" THEN 900
220 B=VAL(B$)
230 IF O$="+" THEN R=A+B
240 IF O$="-" THEN R=A-B
250 IF O$="*" THEN R=A*B
260 IF O$="/" THEN 300
270 PRINT
280 PRINT "   ";A;O$;B;"=";R
290 PRINT: GOTO 50
300 IF B<>0 THEN R=A/B: GOTO 270
310 PRINT
320 PRINT "   nao da para dividir por zero"
330 PRINT: GOTO 50
900 PRINT
910 PRINT "ate mais"
920 END
