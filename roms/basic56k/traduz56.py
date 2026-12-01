#!/usr/bin/env python3
"""
Traduz o bas56k.asm (NASCOM BASIC 4.7c do feilipu, sintaxe z88dk) para a
sintaxe do pasmo, e solta o BASIC do endereco fixo em que ele nasceu.

O fonte original fica INTOCADO. Todas as nossas mudancas moram aqui e no
basic56.asm, entao da para ver o que e nosso sem caçar num diff de 200 KB,
e da para atualizar o upstream sem perder o trabalho.
"""
import re
import sys

# Comandos do protocolo, na ordem. A ordem e a MESMA em WORDS e em WORDTB:
# o token e a posicao na lista, nao o nome.
COMANDOS = [
    "LOAD", "SAVE", "DELETE", "FILES", "MKDIR", "CD", "COPY",
    "WON", "WOFF", "TLISTEN", "TSTOP", "TSEND", "BTON", "BTOFF",
    # Persistir um numero. O SAVE grava o PROGRAMA e o LOAD o substitui,
    # entao um programa em execucao nao tem como guardar nem reler um valor
    # - recorde de jogo, configuracao, o que for. Estes dois resolvem.
    "GETN", "PUTN",
]

PARES = {"HL": ("H", "L"), "BC": ("B", "C"), "DE": ("D", "E")}


def ld16(m):
    """LD HL,BC e parentes: pseudo-instrucao do z88dk, nao existe no Z80.

    Vira duas transferencias de 8 bits. Mesmo tamanho (2 bytes) e "LD r,r'"
    nao mexe em flag, entao a troca e exata.
    """
    rotulo, dst, src, com = m.group(1) or "", m.group(2).upper(), m.group(3).upper(), m.group(4)
    cabeca = f"{rotulo:<12}" if rotulo else " " * 12
    com = (com or "").strip()
    # Byte ALTO primeiro: e a ordem que o z88dk emite. Entre pares
    # distintos tanto faz, mas assim o binario sai identico ao oficial - o
    # que transforma a comparacao com o .hex publicado numa prova de que a
    # traducao esta correta.
    return (f"{cabeca}LD      {PARES[dst][0]},{PARES[src][0]}"
            f"{'            ' + com if com else ''}\n"
            f"{' ' * 12}LD      {PARES[dst][1]},{PARES[src][1]}")


def pos_inc(m):
    """(HL+) e (DE+): pos-incremento do z88dk. Acessa e depois avanca.

    Aparece nos dois sentidos - "LD E,(HL+)" e "LD (DE+),A". Vira o acesso
    normal seguido de INC. Mesmo tamanho, e nem LD nem INC de 16 bits mexem
    em flag.
    """
    rotulo, reg_le, par_le, par_esc, reg_esc, com = m.groups()
    par = (par_le or par_esc).upper()
    cabeca = f"{rotulo:<12}" if rotulo else " " * 12
    com = (com or "").strip()
    ops = f"{reg_le.upper()},({par})" if reg_le else f"({par}),{reg_esc.upper()}"
    return (f"{cabeca}LD      {ops}"
            f"{'       ' + com if com else ''}\n"
            f"{' ' * 12}INC     {par}")


def traduz(texto: str, com_protocolo: bool = True) -> str:
    # --- sintaxe ---------------------------------------------------------
    # z88dk "DEFC NOME = VALOR" -> pasmo "NOME equ VALOR"
    texto = re.sub(r"^[ \t]*DEFC[ \t]+(\w+)[ \t]*=[ \t]*([^\n]+?)[ \t]*$", r"\1 equ \2",
                   texto, flags=re.MULTILINE)

    # PUBLIC so exporta simbolo para o linker do z88dk; o pasmo monta tudo
    # num arquivo so.
    texto = re.sub(r"^[ \t]*PUBLIC[ \t][^\n]*$", "; (PUBLIC removido)", texto,
                   flags=re.MULTILINE)

    # "$1234" aqui e hexadecimal; no pasmo "$" sozinho e o endereco atual.
    # Exigir um digito hex depois preserva "ZERBYT equ $-1" e as strings do
    # proprio BASIC ("STR$", "CHR$"), onde vem aspas ou operador.
    texto = re.sub(r"\$([0-9A-Fa-f])", r"0x\1", texto)

    # --- instrucoes que o Z80 nao tem ------------------------------------
    texto = re.sub(r"^([A-Za-z_]\w*:)?[ \t]+ld[ \t]+(HL|BC|DE)[ \t]*,[ \t]*(HL|BC|DE)[ \t]*(;[^\n]*)?$",
                   ld16, texto, flags=re.MULTILINE | re.IGNORECASE)
    texto = re.sub(
        r"^([A-Za-z_]\w*:)?[ \t]*ld[ \t]+(?:([A-EHL])[ \t]*,[ \t]*\((HL|DE|BC)\+\)"
        r"|\((HL|DE|BC)\+\)[ \t]*,[ \t]*([A-EHL]))[ \t]*(;[^\n]*)?$",
        pos_inc, texto, flags=re.MULTILINE | re.IGNORECASE)

    # --- precedencia do menos unario -------------------------------------
    # O pasmo avalia "-24-8" como -(24-8) = -16 (0F0h). O correto, e o que o
    # z88dk faz, e (-24)-8 = -32 (0E0h).
    #
    # Isso NAO e detalhe: a unica ocorrencia esta no "CP -24-8" do BNORM, a
    # deteccao de "o numero e zero?" na normalizacao de ponto flutuante. Com
    # a constante errada o BASIC zera o expoente na hora errada, e o sintoma
    # e o LIST imprimir "0" em todo numero de linha enquanto PRINT funciona.
    #
    # Reescrevemos so quando o menos unario e seguido de outro operador, que
    # e exatamente o caso ambiguo. "LD DE,-50" fica como esta.
    texto = re.sub(r"([ \t,])-([0-9][0-9A-Fa-f]*H?)[ \t]*([-+])",
                   r"\1(0-\2)\3", texto)

    # --- espaco reservado -------------------------------------------------
    # O z88dk enche DEFS com 0FFh; o pasmo, com 0. E so padding, nunca
    # executado, mas igualar deixa o binario identico ao oficial - e e essa
    # identidade que prova que a traducao esta correta.
    texto = re.sub(r"^([ \t]*)DEFS[ \t]+(\d+)([ \t]*;[^\n]*)?$",
                   r"\1DEFS    \2, 0FFh\3", texto, flags=re.MULTILINE)

    # --- comandos do protocolo -------------------------------------------
    # Com com_protocolo=False sai o BASIC PURO, que e o que o build compara
    # byte a byte com o .hex oficial. Assim a prova de fidelidade continua
    # valendo mesmo depois de acrescentarmos comandos.
    # O Protocolo.pdf lista 15 comandos de BASIC. O HLOAD ja existe neste
    # fonte - foi o motivo de escolhe-lo. Os outros 14 entram aqui.
    #
    # Eles vao DEPOIS do NEW, que e o ultimo "statement". O despacho do
    # BASIC (ONJMP) trata como comando todo token entre ZEND e o ultimo da
    # faixa, e usa "token - ZEND" como indice em WORDTB - ou seja, os
    # comandos precisam ser contiguos. Por isso entram ali e nao no fim.
    #
    # Consequencia: todo token ACIMA de NEW desloca 14 posicoes. As equates
    # ZTAB..ZLEFT sao ajustadas logo abaixo. As comparacoes espalhadas pelo
    # fonte sao todas DIFERENCAS entre equates (ZLTH+1-ZGTR, ZOR+1-ZPLUS,
    # 2*(ZLEFT-ZSGN)-1), entao sobrevivem a um deslocamento uniforme.
    if com_protocolo:
        # --- apagar na tela ---------------------------------------------------
        # O DODEL do BASIC ecoa o caractere APAGADO de volta. Era o certo em
        # teletipo: no papel nao se apaga, entao reimprimir mostrava o que saiu.
        # Num terminal de video isso escreve os caracteres de novo - apagar
        # "123" imprime "123321".
        #
        # Trocamos o eco por BS-espaco-BS, que apaga de verdade em qualquer
        # terminal. O buffer do BASIC ja estava correto; so a tela e que era de
        # outra epoca.
        texto = texto.replace(
            "        LD      A,(HL)          ; Get deleted byte\n"
            "        CALL    OUTC            ; Echo it",
            "        CALL    APAGA_TELA      ; <<< apaga de verdade (basic56.asm)",
            1)

        texto = texto.replace(
            '        DEFB    \'N\'+80H,"EW"\n',
            '        DEFB    \'N\'+80H,"EW"\n' +
            "".join(f'        DEFB    \'{n[0]}\'+80H,"{n[1:]}"\n' for n in COMANDOS),
            1)
        texto = texto.replace(
            "        DEFW    NEW\n",
            "        DEFW    NEW\n" +
            "".join(f"        DEFW    P_{n}\n" for n in COMANDOS),
            1)

        # Faixa do despacho: era ate NEW, agora vai ate o ultimo comando novo.
        texto = texto.replace(
            "        CP      ZNEW+1-ZEND     ; END to NEW ?",
            f"        CP      ZNEW+{len(COMANDOS)+1}-ZEND  ; END ate o ultimo do protocolo",
            1)

        # Desloca as equates de token acima de NEW (0A3H).
        def desloca(m):
            nome, valor, com = m.group(1), int(m.group(2), 16), m.group(3) or ""
            if valor > 0xA3:
                return f"{nome} equ 0{valor + len(COMANDOS):02X}H{com}"
            return m.group(0)

        texto = re.sub(r"^(Z[A-Z0-9]+) equ 0([0-9A-F]{2})H([ \t]*;[^\n]*)?$",
                       desloca, texto, flags=re.MULTILINE)

    # --- gancho de saida --------------------------------------------------
    # Todo caractere que o BASIC imprime sai pelo "JP $0008" no fim do OUTC,
    # mas essa instrucao nao tem rotulo no fonte original. O SAVE precisa
    # desviar a saida do LIST para um buffer, entao damos um nome a ela.
    # Como a imagem roda em RAM, da para reescrever esses 3 bytes.
    texto = texto.replace(
        "        JP      0x0008           ; Send it via RST 08",
        "OUT_TX:\n        JP      0x0008           ; Send it via RST 08", 1)

    # --- relocacao -------------------------------------------------------
    # O ORG e o WRKSPC passam a ser do basic56.asm. Sem isso o BASIC fica
    # preso a ROM em 0240h com area de trabalho em 2200h.
    texto = re.sub(r"^[ \t]*ORG[ \t]+0240H[^\n]*$",
                   "; ORG removido: quem define e o basic56.asm", texto,
                   flags=re.MULTILINE)
    texto = re.sub(r"^WRKSPC equ[ \t]+2200H[^\n]*$",
                   "; WRKSPC removido: quem define e o basic56.asm", texto,
                   flags=re.MULTILINE)

    # --- colisao de nome -------------------------------------------------
    # "IF" e palavra reservada do pasmo (montagem condicional); o BASIC usa
    # como rotulo do comando IF. Trocamos so onde e rotulo, sem tocar em
    # AND/OR/NOT, que tambem sao operadores do pasmo.
    # "END:" na ultima linha e rotulo morto - ninguem referencia. Para o
    # pasmo, END e diretiva de fim de montagem, entao ele engasga.
    texto = re.sub(r"^END:[ \t]*$", "; (rotulo END removido: diretiva no pasmo)",
                   texto, flags=re.MULTILINE)

    texto = re.sub(r"^IF\b", "BAS_IF", texto, flags=re.MULTILINE)
    texto = re.sub(r"^([ \t]*DEFW[ \t]+)IF([ \t]*(?:;[^\n]*)?)$", r"\1BAS_IF\2", texto,
                   flags=re.MULTILINE)
    return texto


if __name__ == "__main__":
    origem, destino = sys.argv[1], sys.argv[2]
    puro = "--puro" in sys.argv
    bruto = open(origem, encoding="latin-1").read().replace("\r\n", "\n")
    open(destino, "w", encoding="latin-1").write(traduz(bruto, com_protocolo=not puro))
    print(f"{origem} -> {destino}")
