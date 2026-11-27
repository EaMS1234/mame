/* =========================================================================
   Firmware do ESP32 para o computador Z80
   =========================================================================

   O ESP32 faz dois papeis, nesta ordem:

     1. CARREGADOR - ao ligar, o Z80 pede "/boot.bin". Lemos esse arquivo do
        cartao SD e mandamos byte a byte, conferindo o eco de cada pacote.

     2. SERVIDOR + PONTE - depois disso o Z80 passa a pedir coisas (imprimir,
        ler e gravar arquivo, WiFi, timer). Atendemos. E o que nao for opcode
        e texto: repassamos para a USB, e o que vier da USB vai para o Z80.

   Este arquivo e a traducao do esp32.py, que roda contra o emulador e serve
   de especificacao. Se algo aqui divergir, o esp32.py e a referencia.

   -------------------------------------------------------------------------
   LIGACAO COM A PLACA (confira antes de energizar)
   -------------------------------------------------------------------------
   A placa de vocês usa Z80 SIO (nao o 68B50 do esquematico original do Grant
   Searle) e, pelas fotos, NAO tem MAX232 nem conector DB9. Ou seja: os pinos
   TxD/RxD do SIO sao TTL de 5 V direto, sem RS-232 no meio. Nao existe o
   risco de +-12 V.

   Resta a diferenca 5 V (SIO) x 3,3 V (ESP32), e para isso a placa ja tem um
   modulo "Level Converter". Confira nele:

     HV  -> 5 V   (lado do Z80)
     LV  -> 3,3 V (lado do ESP32)
     GND -> terra comum dos dois

   Erro classico: deixar o LV sem os 3,3 V. O modulo simplesmente nao conduz,
   e o sintoma ("nao chega nada") parece defeito de software. Meca antes de
   culpar o firmware.

     SIO TxD --[ Level Converter ]--> PINO_RX do ESP32
     SIO RxD <--[ Level Converter ]-- PINO_TX do ESP32

   Se um dia ligarem num DB9 com MAX232, ai sim: +-12 V queima o ESP32. Ligue
   sempre no lado TTL.

   ========================================================================= */

#include <SPI.h>
#include <SD.h>

// ---------------------------------------------------------------- ajustes
// TODO: confira estes pinos com quem montou a placa.
static const int PINO_RX  = 16;   // entra o TxD do Z80 (via divisor!)
static const int PINO_TX  = 17;   // sai para o RxD do Z80
static const int PINO_CS  = 5;    // chip select do cartao SD

// Taxas tentadas, na ordem. O baud do SIO sai de "clock / divisor do WR4" e
// ninguem confirmou qual clock chega la: 3,6864 MHz da 115200 com o x32 da
// BIOS, 7,3728 MHz exigiria x64. Em vez de obrigar a editar isto na bancada,
// tentamos as duas. A que funcionar fica.
static const uint32_t BAUDS[] = {115200, 230400};
static const int N_BAUDS = sizeof(BAUDS) / sizeof(BAUDS[0]);

static const int PINO_RESET = -1;  // -1 = reset do Z80 na mao (opcional)

// Depois de subir o BASIC, responder sozinho ao "Memory top?".
//
// O BASIC pergunta ate onde pode usar a RAM. Respondendo Enter ele toma tudo
// ate $FFFF e a pilha desce do topo - em cima do buffer do LOAD/SAVE, que
// mora em $E000-$FEFF. O estrago e silencioso e so aparece depois. Com
// 57343 ($DFFF) os dois nunca se encontram.
static const bool RESPONDE_MEMORY_TOP = true;
static const char MEMORY_TOP[] = "57343";

/* MODO_TERMINAL
   ------------
   O protocolo tem um furo: os opcodes de rede, bluetooth e timer colidem com
   ASCII imprimivel - 21h e '!', 22h e '"', 25h e '%', 31h e '1', 41h e 'A'.
   Enquanto o Z80 so falava o protocolo isso nao aparecia, porque tudo era
   opcode. Mas o BASIC escreve texto cru pela serial: ali um 'A' seria lido
   como "leia o timer".

   Com MODO_TERMINAL = true servimos apenas os opcodes abaixo de 20h (que sao
   caracteres de controle e nenhum programa imprime) e tratamos o resto como
   texto. E o que o BASIC precisa. Rede, bluetooth e timer ficam indisponiveis.

   Com false, todo byte e opcode: use para programas em assembly que falam
   so o protocolo e nao imprimem texto cru. */
static const bool MODO_TERMINAL = true;

// ------------------------------------------------------------- constantes
static const uint8_t EOT  = 0x04;    // fim de requisicao
static const uint8_t SEP  = 0x7C;    // '|' separador de argumentos
static const uint8_t OK   = 0x00;
static const uint8_t ERRO = 0xFF;

static const char *BOOT = "/boot.bin";

// Programa de emergencia, usado se o cartao SD falhar ou nao tiver boot.bin.
// E o roms/hello.bin: imprime "Hello do Z80!" pela syscall 01h e para.
//
// Serve para separar os problemas. Se ele rodar, estao provados a BIOS, o
// SIO, o protocolo de upload, o eco e a syscall de impressao - e sobra o
// cartao SD como unico suspeito. Sem isto, "nao aconteceu nada" poderia ser
// qualquer coisa.
static const uint8_t SOCORRO[] = {
  0x21, 0x08, 0x20, 0xCD, 0x40, 0x00, 0x18, 0xFE, 0x48, 0x65, 0x6C, 0x6C,
  0x6F, 0x20, 0x64, 0x6F, 0x20, 0x5A, 0x38, 0x30, 0x21, 0x0D, 0x0A, 0x00,
};

HardwareSerial Z80(1);
static uint32_t baudEmUso = 0;
static bool esperandoMemoryTop = false;

// ------------------------------------------------------------- utilidades

// Le exatamente um byte do Z80, bloqueando.
static uint8_t rxByte() {
  while (!Z80.available()) {
    // Enquanto espera o Z80, nao deixe a USB parada: e por ela que voce
    // digita. Sem isto o teclado fica travado durante um INPUT do BASIC.
    while (Serial.available()) Z80.write((uint8_t)Serial.read());
    delay(0);
  }
  return (uint8_t)Z80.read();
}

// Le ate o EOT. Devolve false se estourar o limite do buffer.
static bool rxAteEOT(char *destino, size_t limite) {
  size_t n = 0;
  for (;;) {
    uint8_t b = rxByte();
    if (b == EOT) { destino[n] = 0; return true; }
    if (n + 1 >= limite) return false;
    destino[n++] = (char)b;
  }
}

// Resposta de 11h e 15h: 00h + tamanho (4 bytes little-endian) + os bytes.
// O protocolo original dizia "manda os bytes e pronto", o que e impossivel:
// nao da para saber onde o arquivo acaba, e um arquivo contendo FFh seria
// confundido com erro. Esta extensao esta documentada no bios.asm.
static void enviaTamanho(uint32_t n) {
  Z80.write((uint8_t)(n & 0xFF));
  Z80.write((uint8_t)((n >> 8) & 0xFF));
  Z80.write((uint8_t)((n >> 16) & 0xFF));
  Z80.write((uint8_t)((n >> 24) & 0xFF));
}

// Impede que o Z80 escape do cartao com "..". Exige caminho absoluto.
static bool caminhoValido(const char *p) {
  if (p[0] != '/') return false;
  return strstr(p, "..") == NULL;
}

static void log(const char *msg) { Serial.print("[esp32] "); Serial.println(msg); }

// ------------------------------------------------------------- carregador

static bool enviaPacote(uint32_t n, uint8_t dado) {
  uint8_t pacote[3] = {(uint8_t)(n & 0xFF), (uint8_t)(n >> 8), dado};
  Z80.write(pacote, 3);
  for (int i = 0; i < 3; i++) {
    uint8_t eco = rxByte();
    if (eco != pacote[i]) {
      Serial.printf("[esp32] falha de eco no offset 0x%04X: enviei %02X, voltou %02X\r\n",
                    (unsigned)n, pacote[i], eco);
      return false;
    }
  }
  return true;
}

static const uint8_t MAGICA[4] = {0xDE, 0xAD, 0xBE, 0xEF};

static bool enviaEmbutido() {
  Serial.println("[esp32] enviando o programa de emergencia (Hello do Z80)");
  uint32_t n = 0;
  for (; n < sizeof(SOCORRO); n++)
    if (!enviaPacote(n, SOCORRO[n])) return false;
  for (int i = 0; i < 4; i++, n++)
    if (!enviaPacote(n, MAGICA[i])) return false;
  return true;
}

static bool enviaImagem() {
  File f = SD.open(BOOT, FILE_READ);
  if (!f) { Serial.println("[esp32] nao achei /boot.bin no cartao"); return false; }

  uint32_t total = f.size();
  if (total > 8188) {          // 8192 da regiao menos os 4 do DEADBEEF
    Serial.println("[esp32] /boot.bin nao cabe em $2000-$3FFF (max 8188 bytes)");
    f.close();
    return false;
  }

  // Se o arquivo ja termina em DE AD BE EF, nao acrescentamos de novo.
  bool temMagica = false;
  if (total >= 4) {
    uint8_t fim[4];
    f.seek(total - 4);
    f.read(fim, 4);
    temMagica = !memcmp(fim, MAGICA, 4);
    f.seek(0);
  }

  uint32_t n = 0;
  for (; n < total; n++) {
    int dado = f.read();
    if (dado < 0) break;
    if (!enviaPacote(n, (uint8_t)dado)) { f.close(); return false; }
  }
  f.close();
  if (!temMagica)
    for (int i = 0; i < 4; i++, n++)
      if (!enviaPacote(n, MAGICA[i])) return false;

  Serial.printf("[esp32] imagem carregada (%u bytes); Z80 executando a partir de $2000\r\n",
                (unsigned)n);
  esperandoMemoryTop = RESPONDE_MEMORY_TOP;
  return true;
}

// --------------------------------------------------------------- opcodes

static void opLerArquivo() {                       // 11h
  char caminho[128];
  if (!rxAteEOT(caminho, sizeof(caminho)) || !caminhoValido(caminho)) {
    Z80.write(ERRO); return;
  }
  File f = SD.open(caminho, FILE_READ);
  if (!f) { Z80.write(ERRO); return; }
  Z80.write(OK);
  enviaTamanho(f.size());
  while (f.available()) Z80.write((uint8_t)f.read());
  f.close();
}

static void opGravarArquivo() {                    // 12h: caminho|tam(4)+dados
  char caminho[128];
  size_t n = 0;
  for (;;) {                                       // le ate o separador '|'
    uint8_t b = rxByte();
    if (b == SEP) { caminho[n] = 0; break; }
    if (n + 1 >= sizeof(caminho)) { caminho[n] = 0; break; }
    caminho[n++] = (char)b;
  }
  uint32_t tam = 0;
  for (int i = 0; i < 4; i++) tam |= ((uint32_t)rxByte()) << (8 * i);

  // O arquivo e gravado enquanto chega: nao cabe tudo na RAM do ESP32 se um
  // dia alguem mandar algo grande, e assim nao ha copia intermediaria.
  SD.remove(caminho);
  File f = caminhoValido(caminho) ? SD.open(caminho, FILE_WRITE) : File();
  for (uint32_t i = 0; i < tam; i++) {
    uint8_t b = rxByte();
    if (f) f.write(b);
  }
  uint8_t fim = rxByte();                          // consome o EOT final
  if (f) f.close();
  Z80.write((f && fim == EOT) ? OK : ERRO);
}

static void opApagar() {                           // 13h
  char caminho[128];
  if (!rxAteEOT(caminho, sizeof(caminho)) || !caminhoValido(caminho)) {
    Z80.write(ERRO); return;
  }
  bool ok = SD.remove(caminho) || SD.rmdir(caminho);
  Z80.write(ok ? OK : ERRO);
}

static void opCopiar() {                           // 14h: origem|destino
  char arg[256];
  if (!rxAteEOT(arg, sizeof(arg))) { Z80.write(ERRO); return; }
  char *barra = strchr(arg, (char)SEP);
  if (!barra) { Z80.write(ERRO); return; }
  *barra = 0;
  const char *origem = arg, *destino = barra + 1;
  if (!caminhoValido(origem) || !caminhoValido(destino)) { Z80.write(ERRO); return; }

  File o = SD.open(origem, FILE_READ);
  if (!o) { Z80.write(ERRO); return; }
  SD.remove(destino);
  File d = SD.open(destino, FILE_WRITE);
  if (!d) { o.close(); Z80.write(ERRO); return; }
  uint8_t buf[256];
  while (o.available()) {
    size_t n = o.read(buf, sizeof(buf));
    d.write(buf, n);
  }
  o.close(); d.close();
  Z80.write(OK);
}

static void opListar() {                           // 15h
  char caminho[128];
  if (!rxAteEOT(caminho, sizeof(caminho)) || !caminhoValido(caminho)) {
    Z80.write(ERRO); return;
  }
  File dir = SD.open(caminho);
  if (!dir || !dir.isDirectory()) { Z80.write(ERRO); return; }

  String lista;
  for (File e = dir.openNextFile(); e; e = dir.openNextFile()) {
    const char *nome = e.name();
    const char *barra = strrchr(nome, '/');        // o core novo devolve o
    if (barra) nome = barra + 1;                   // caminho inteiro
    if (lista.length()) lista += '|';
    lista += nome;
    e.close();
  }
  dir.close();
  Z80.write(OK);
  enviaTamanho(lista.length());
  Z80.write((const uint8_t *)lista.c_str(), lista.length());
}

static void opCriarPasta() {                       // 16h
  char caminho[128];
  if (!rxAteEOT(caminho, sizeof(caminho)) || !caminhoValido(caminho)) {
    Z80.write(ERRO); return;
  }
  Z80.write(SD.mkdir(caminho) ? OK : ERRO);
}

// ----------------------------------------------------------------- laco

static void despacha(uint8_t op) {
  char arg[256];
  switch (op) {
    case 0x01:                                     // imprimir
      if (rxAteEOT(arg, sizeof(arg))) Serial.print(arg);
      break;
    case 0x11: opLerArquivo();   break;
    case 0x12: opGravarArquivo();break;
    case 0x13: opApagar();       break;
    case 0x14: opCopiar();       break;
    case 0x15: opListar();       break;
    case 0x16: opCriarPasta();   break;

    // --- TODO: rede e bluetooth. So funcionam com MODO_TERMINAL = false,
    //     porque os opcodes colidem com ASCII imprimivel. ---
    case 0x21: rxAteEOT(arg, sizeof(arg)); Z80.write(OK); break;   // wifi on
    case 0x22: rxAteEOT(arg, sizeof(arg)); break;                  // wifi off
    case 0x31: rxAteEOT(arg, sizeof(arg)); Z80.write(OK); break;   // bt on
    case 0x32: rxAteEOT(arg, sizeof(arg)); break;                  // bt off

    case 0x41:                                     // timer, 4 bytes LE
      rxAteEOT(arg, sizeof(arg));
      enviaTamanho(millis());
      break;

    default:
      Serial.printf("[esp32] opcode desconhecido %02Xh\n", op);
      break;
  }
}

static bool ehOpcodeDeProtocolo(uint8_t b) {
  if (MODO_TERMINAL) {
    // So os de controle, que nenhum programa imprime. CR, LF, BS e BEL nao
    // estao na lista, entao passam como texto.
    return b == 0x01 || b == 0x02 || (b >= 0x11 && b <= 0x16);
  }
  return true;
}

static void resetaZ80() {
  if (PINO_RESET < 0) {
    Serial.println("[esp32] aperte o RESET da placa do Z80 agora (5 s)...");
    delay(5000);
    return;
  }
  // RESET do Z80 e ativo em nivel baixo, com pull-up para 5 V. Puxamos para
  // baixo e voltamos o pino a ALTA IMPEDANCIA, em vez de mandar 3,3 V contra
  // o pull-up de 5 V.
  pinMode(PINO_RESET, OUTPUT);
  digitalWrite(PINO_RESET, LOW);
  delay(50);
  pinMode(PINO_RESET, INPUT);
  delay(50);
}

static bool esperaBanner(uint32_t limite_ms) {
  const char alvo[] = "\x10/boot.bin";
  const size_t tam = sizeof(alvo) - 1;
  size_t casados = 0;
  uint32_t t0 = millis();
  while (millis() - t0 < limite_ms) {
    if (!Z80.available()) { delay(1); continue; }
    uint8_t b = (uint8_t)Z80.read();
    casados = (b == (uint8_t)alvo[casados]) ? casados + 1
            : (b == (uint8_t)alvo[0] ? 1 : 0);
    if (casados == tam) return true;
  }
  return false;
}

void setup() {
  Serial.begin(115200);                            // USB: o seu terminal
  delay(300);
  Serial.println();
  log("iniciando");

  bool temSD = SD.begin(PINO_CS);
  if (!temSD)
    log("AVISO: cartao SD nao inicializou - vou usar o programa de emergencia");
  else
    log("cartao SD ok");

  // Procura o banner em cada taxa. O banner so sai uma vez por reset do Z80,
  // entao e preciso reseta-lo entre as tentativas - automatico se PINO_RESET
  // estiver ligado, na mao caso contrario.
  for (int i = 0; i < N_BAUDS && !baudEmUso; i++) {
    Serial.printf("[esp32] procurando o Z80 em %u baud\r\n", (unsigned)BAUDS[i]);
    Z80.begin(BAUDS[i], SERIAL_8N1, PINO_RX, PINO_TX);
    delay(50);
    while (Z80.available()) Z80.read();
    if (i > 0 || PINO_RESET >= 0) resetaZ80();
    if (esperaBanner(8000)) baudEmUso = BAUDS[i];
  }

  if (!baudEmUso) {
    log("ERRO: o Z80 nao se anunciou em nenhuma taxa.");
    log("  - a BIOS esta gravada na EEPROM?");
    log("  - RX e TX estao trocados?");
    log("  - o Level Converter tem HV=5V, LV=3,3V e GND comum?");
    log("  rode o esp32_teste para um diagnostico detalhado.");
    Z80.begin(BAUDS[0], SERIAL_8N1, PINO_RX, PINO_TX);
    return;
  }

  Serial.printf("[esp32] banner recebido em %u baud; enviando a imagem\r\n",
                (unsigned)baudEmUso);
  if (baudEmUso != BAUDS[0])
    Serial.printf("[esp32] ATENCAO: %u, nao %u. O clock do SIO nao e o esperado - "
                  "grave a outra BIOS (bios_x64_115200.bin).\r\n",
                  (unsigned)baudEmUso, (unsigned)BAUDS[0]);

  if (!temSD || !enviaImagem()) enviaEmbutido();
}

void loop() {
  // Da USB para o Z80: e assim que voce digita.
  while (Serial.available()) Z80.write((uint8_t)Serial.read());

  // Do Z80: ou e um pedido, ou e texto para a tela.
  if (Z80.available()) {
    uint8_t b = (uint8_t)Z80.read();
    if (ehOpcodeDeProtocolo(b)) { despacha(b); return; }

    Serial.write(b);

    // O BASIC acabou de perguntar "Memory top?" - respondemos por voce.
    // Ver o comentario em RESPONDE_MEMORY_TOP: a resposta errada corrompe o
    // LOAD/SAVE de um jeito que so aparece depois.
    if (esperandoMemoryTop) {
      static const char alvo[] = "Memory top";
      static size_t casados = 0;
      casados = (b == (uint8_t)alvo[casados]) ? casados + 1
              : (b == (uint8_t)alvo[0] ? 1 : 0);
      if (casados == sizeof(alvo) - 1) {
        delay(50);
        for (const char *c = MEMORY_TOP; *c; c++) { Z80.write((uint8_t)*c); delay(3); }
        Z80.write('\r');
        Serial.printf("\r\n[esp32] respondi %s ao \"Memory top?\"\r\n", MEMORY_TOP);
        esperandoMemoryTop = false;
        casados = 0;
      }
    }
  }
}
