# Como escrever jogos em BASIC nesta maquina

Tudo aqui foi aprendido quebrando a cara no Snake. Cada regra existe porque
sem ela alguma coisa falha de um jeito que nao e obvio.

---

## 1. Tome o teclado para voce

```basic
6   POKE -16,1    ' no inicio
596 POKE -16,0    ' ao sair
```

**Sem isto metade das teclas some.** O interpretador checa Ctrl+C entre cada
comando (`RUNCNT` -> `TSTBRK`), e essa checagem **le a tecla pendente e a
descarta** se nao for Ctrl+C, Esc ou Ctrl+S. Seu `INP` disputa cada tecla com
o interpretador e perde na maioria das vezes.

O `POKE -16,1` liga um sinalizador na BIOS (`BRKOFF`, `$FFF0`) que faz o
`RST 18h` sempre responder "sem tecla". Medido: 4 de 8 teclas antes, 8 de 8
depois.

**Preco:** Ctrl+C para de interromper o programa. Ofereca sua propria saida
(no Snake e o `Q`) e devolva o teclado ao terminar.

## 2. Leia tecla sem travar

```basic
210 IF (INP(2) AND 1)=0 THEN 260   ' tem tecla?
220 K=INP(0)                       ' le
```

`INP(2)` e o status do SIO, bit 0 = tem byte. `INP(0)` e o dado.

**Nao use `INPUT`** num jogo: ele trava ate o Enter.

## 3. Esvazie o teclado antes de perguntar

```basic
575 IF (INP(2) AND 1)<>0 THEN K=INP(0): GOTO 575
580 PRINT "Outra? (s/n) ";
```

As teclas que o jogador apertou durante a partida ficam no buffer. Sem
esvaziar, uma delas responde a pergunta sozinha e o jogo encerra.

## 4. Esconda o cursor

```basic
110 PRINT E$;"2J";E$;"?25l";   ' limpa e esconde
596 PRINT E$;"?25h";           ' devolve ao sair
```

O cursor piscando no meio da arena atrapalha a leitura.

## 5. Nunca redesenhe a tela toda

A saida roda a **2418 caracteres por segundo**. Tela cheia de 40x20 sao 800
caracteres = 0,33 s = 3 quadros por segundo.

Desenhando so o que mudou, com posicionamento de cursor, da **61 quadros por
segundo** com um objeto. Orcamento medido:

| objetos redesenhados | quadros/s |
|---|---|
| 1 (Snake) | ~60 |
| 3 (Pong) | ~25 |
| 4 (Tetris) | ~20 |
| 20 (Invaders) | ~8 |

## 6. Pre-calcule os numeros do ANSI

```basic
910 E$=CHR$(27)+"["
920 DIM N$(40)
930 FOR I=1 TO 40: N$(I)=MID$(STR$(I),2): NEXT I
...
470 PRINT E$;N$(Y+2);";";N$(X+1);"H*";
```

**`PRINT` de numero poe um espaco na frente** (reservado para o sinal) e
estraga o escape. `MID$(STR$(I),2)` tira esse espaco - mas fazer isso a cada
quadro e lento. Monte a tabela uma vez.

## 7. Reserve espaco de string

```basic
5 CLEAR 500
```

O BASIC reserva **50 bytes** de string por padrao. Montar a tabela do item 6
estoura com `?OS Error`.

## 8. Colisao por grade, nao por varredura

```basic
60 DIM GR(31,19)
280 IF GR(X,Y)=1 THEN 500     ' bateu em si mesmo
460 GR(X,Y)=1                 ' marca
310 GR(TX,TY)=0               ' libera a cauda
```

Varrer o corpo a cada quadro sao dezenas de comparacoes e derruba o jogo.
Consultar a grade e uma operacao.

## 9. Proporcao da tela: use 2 colunas por celula

A celula do terminal e cerca de **duas vezes mais alta que larga**. Uma arena
"quadrada" em celulas sai esticada.

```basic
470 PRINT E$;N$(Y+2);";";N$(X*2);"H**";
320 PRINT E$;N$(TY+2);";";N$(TX*2);"H  ";
```

Cada celula do jogo ocupa 2 colunas e 1 linha, e fica quase quadrada. Uma
arena de 30 vira 60 colunas, que cabe nos 80 do terminal. Custa ~6
caracteres a mais por quadro, de 24 - irrelevante.

## 10. Guardar numero entre partidas

```basic
50  GETN "/snake.rec": RE=DEEK(-1504)
550 PUTN "/snake.rec",RE
```

`SAVE` grava o **programa**, nao dados, e `LOAD` substitui o programa - entao
nenhum dos dois serve para recorde. O `GETN` le um numero do cartao e deixa
em `$FFF0-16` (=`-1504` como inteiro com sinal, que e o que o `DEEK` aceita);
o `PUTN` grava.

Arquivo que nao existe devolve 0, de proposito: e o que um recorde quer na
primeira vez.

## 11. Velocidade

```basic
480 FOR D=1 TO 60: NEXT D
```

Sem isso o jogo roda rapido demais para jogar. Ajuste esse numero.

---

## Ao testar de fora (automacao)

**Nao case com texto que tambem aparece no programa digitado.** Perdi horas
porque o teste procurava `"Pontos:"` e achava o ECO da linha 610 sendo
digitada, nao o jogo rodando.

Sincronize em algo que so existe em execucao - o `\x1b[2J` do limpa-tela, por
exemplo.

E **espere o eco de cada caractere** ao digitar o programa: e o unico
controle de fluxo que existe. Mandar as cegas a 3 ms por caractere perde
bytes, e uma linha entra como `72` em vez de `720`.
