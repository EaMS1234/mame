#!/usr/bin/env python3
"""
Traduz o fonte do NASCOM BASIC 4.7 (sintaxe Zilog Macro Assembler, usada por
Grant Searle) para a sintaxe do pasmo, que e o assembler que usamos no resto
do projeto.

Sao apenas 5 substituicoes - o fonte usa so 4 diretivas:

    .BYTE -> defb      .WORD -> defw      .EQU -> equ      .ORG -> org
    $XXXX -> 0xXXXX    (o pasmo usa '$' para "endereco atual")

O cuidado com o '$': ele tambem aparece DENTRO de strings e constantes de
caractere do BASIC ("STR$", "CHR$", 'LEFT$', CHARTY: SUB '$'). Por isso a
substituicao exige um digito hexadecimal depois do '$' - nesses casos vem
sempre uma aspa, entao eles ficam intactos.
"""
import re
import sys

origem, destino = sys.argv[1], sys.argv[2]
texto = open(origem, encoding="latin-1").read().replace("\r\n", "\n")

for de, para in ((".BYTE", "defb"), (".WORD", "defw"),
                 (".EQU", "equ"), (".ORG", "org")):
    texto = texto.replace(de, para)

texto = re.sub(r"\$([0-9A-Fa-f])", r"0x\1", texto)
# O ".end" no fim do fonte encerraria a montagem ali - e o basic.asm
# continua DEPOIS do include, com o LOAD e o SAVE. Entao comentamos.
texto = re.sub(r"^\.end\b", "; end (removido: basic.asm continua apos o include)",
               texto, flags=re.MULTILINE)

# Um rotulo do BASIC colide com palavra reservada do pasmo: IF (assembly
# condicional). Renomeamos so nos dois lugares onde ele aparece como rotulo
# - a definicao no inicio da linha e a entrada na tabela WORDTB - para nao
# tocar nas instrucoes AND/OR/XOR/NOT, que tambem sao operadores do pasmo.
for rotulo in ("IF",):
    novo = "BAS_" + rotulo
    texto = re.sub(rf"^{rotulo}\b", novo, texto, flags=re.MULTILINE)
    texto = re.sub(rf"^(\s*defw\s+){rotulo}(\s*(?:;.*)?)$", rf"\g<1>{novo}\g<2>",
                   texto, flags=re.MULTILINE)

# ---------------------------------------------------------------------------
# LOAD e SAVE
#
# O BASIC do Searle nao tem comandos de arquivo - ele removeu os de cassete.
# Em vez de ACRESCENTAR dois comandos (o que deslocaria em 2 todos os tokens
# acima de NEW, e com eles 18 equates ZTAB..ZLEFT espalhadas pelo fonte),
# REAPROVEITAMOS dois comandos mortos:
#
#   SET   -> SAVE      ambos apontavam para "reflections" em RAM que sao
#   RESET -> LOAD      apenas "JP 0x0000" - ou seja, nao faziam nada. Pior:
#                      no nosso mapa $0000 e a BIOS, entao chamar SET hoje
#                      REINICIARIA a maquina.
#
# Como os tokens ficam nas mesmas posicoes, nada mais no fonte se move.
# As rotinas SV_SAVE e LD_LOAD estao em basic.asm.
# ---------------------------------------------------------------------------
TROCAS = [
    ('defb   \'S\'+80H,"ET"',    'defb   \'S\'+80H,"AVE"      ; era SET'),
    ('defb   \'R\'+80H,"ESET"',  'defb   \'L\'+80H,"OAD"      ; era RESET'),
    ('defw   PSET',             'defw   SV_SAVE           ; era PSET (morto)'),
    ('defw   RESET',            'defw   LD_LOAD           ; era RESET (morto)'),
]
# ---------------------------------------------------------------------------
# PRNTHL quebrado
#
# PRNTHL imprime um numero de 16 bits (HL) em decimal: e o que o LIST usa
# para o numero da linha e o que as mensagens de erro usam no "Error in NNN".
# Neste fonte ele esta QUEBRADO - sai sempre "0":
#
#     10 REM HELLO
#     20 REM BYE
#     LIST
#     0 REM HELLO          <<< deveria ser 10 e 20
#     0 REM BYE
#
# As duas linhas existem separadas, entao o armazenamento esta certo; so a
# impressao do numero falha. PRINT 1234 imprime " 1234 " corretamente, ou
# seja, a rotina geral de numeros esta boa. O defeito esta no caminho
# especifico do PRNTHL, que converte o inteiro para ponto flutuante com
# RETINT e deixa o expoente zerado - dai o NUMASC tomar o atalho "e zero,
# imprime 0".
#
# Nao vale a pena depurar aritmetica de ponto flutuante de 1978 para imprimir
# um numero de 16 bits. Trocamos a cabeca do PRNTHL por um salto para a nossa
# rotina (PRNTHL_NEW, em basic.asm), que faz divisoes sucessivas. O ponto de
# entrada NUMASC, logo abaixo, continua intacto - e por ele que o PRINT passa.
# ---------------------------------------------------------------------------
PRNTHL_VELHO = """PRNTHL: EX      DE,HL           ; Code string address to DE
        XOR     A
        LD      B,80H+24        ; 24 bits
        CALL    RETINT          ; Return the integer
        LD      HL,PRNUMS       ; Print number string
        PUSH    HL              ; Save for return
"""
PRNTHL_NOVO = """PRNTHL: jp      PRNTHL_NEW      ; <<< original quebrado; ver basic.asm
"""
if texto.count(PRNTHL_VELHO) != 1:
    raise SystemExit(f"esperava 1 PRNTHL, achei {texto.count(PRNTHL_VELHO)}")
texto = texto.replace(PRNTHL_VELHO, PRNTHL_NOVO)

for de, para in TROCAS:
    if texto.count(de) != 1:
        raise SystemExit(f"esperava 1 ocorrencia de {de!r}, achei {texto.count(de)}")
    texto = texto.replace(de, para)

open(destino, "w", encoding="latin-1").write(texto)
print(f"{origem} -> {destino}")
