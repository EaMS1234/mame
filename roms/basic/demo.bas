10 PRINT "=== DEMO Z80 + ESP32 ==="
20 PRINT
30 PRINT "aritmetica:"
40 PRINT "  2+3      =";2+3
50 PRINT "  10*7-4   =";10*7-4
60 PRINT "  355/113  =";355/113
70 PRINT "  SQR(2)   =";SQR(2)
80 PRINT
90 PRINT "tabuada do 7:"
100 FOR I=1 TO 10
110 PRINT "  7 x";I;"=";7*I
120 NEXT I
130 PRINT
140 PRINT "string:"
150 A$="z80"
160 PRINT "  maiuscula de ";A$;" tem";LEN(A$);"letras"
170 PRINT "  CHR$(65..70) = ";
180 FOR I=65 TO 70
190 PRINT CHR$(I);
200 NEXT I
210 PRINT
220 PRINT
230 PRINT "memoria livre:";FRE(0)
240 PRINT "=== fim ==="
