/* =========================================================================
   Teste de sinal de vida do Z80  —  rode ISTO antes do firmware
   =========================================================================

   Grave a BIOS na EEPROM, ligue a placa e carregue este sketch no ESP32.
   Ele nao carrega programa nenhum: so escuta o Z80 e conta o que ouviu.

   Ao ser ligado ou resetado, a BIOS manda 10h seguido de "/boot.bin" e
   depois fica esperando os pacotes de upload. Se esses bytes chegarem
   legiveis, ESTA TUDO CERTO de uma vez so:

       alimentacao . clock . EEPROM . decodificador de enderecos
       Z80 SIO . conversor de nivel . baud rate . fiacao RX/TX

   E se vier lixo, o teste descobre o baud sozinho (veja abaixo).

   -------------------------------------------------------------------------
   POR QUE ELE VARRE VARIOS BAUDS
   -------------------------------------------------------------------------
   O Z80 SIO nao tem registrador de baud rate. Ele faz:

       baud = clock nos pinos TxCA/RxCA  /  divisor do WR4

   A BIOS usa divisor x32, o que da 115200 com um clock de 3,6864 MHz. Se a
   placa alimentar o SIO com 7,3728 MHz (o cristal do esquematico original
   vai direto para os pinos de clock do serial), o mesmo x32 produz 230400 -
   o dobro - e so se ve lixo. Como ninguem confirmou isso na placa, aqui
   tentamos varias taxas ate uma delas produzir o banner.

   Se funcionar em 230400, o conserto e um byte: troque 84h por 0C4h no
   sio_init do bios.asm (e BAUD*32 por BAUD*64 no 56k.cpp).

   -------------------------------------------------------------------------
   LIGACAO
   -------------------------------------------------------------------------
   Os mesmos pinos do firmware, atraves do modulo Level Converter:

       SIO TxD --[ Level Converter ]--> PINO_RX
       SIO RxD <--[ Level Converter ]-- PINO_TX
       GND comum, HV=5V, LV=3,3V

   PINO_RESET e OPCIONAL. O banner so sai uma vez por reset, entao para
   testar varios bauds e preciso resetar o Z80 entre as tentativas. Se voce
   ligar um fio no RESET da placa, este sketch faz isso sozinho; se nao,
   ele pede para voce apertar o botao de reset.
   ========================================================================= */

// ---------------------------------------------------------------- ajustes
static const int PINO_RX    = 16;   // entra o TxD do Z80
static const int PINO_TX    = 17;   // sai para o RxD do Z80
static const int PINO_RESET = -1;   // -1 = nao ligado (reset na mao)

// Taxas testadas, na ordem. 115200 primeiro porque e o que a BIOS espera;
// 230400 em segundo porque e a falha mais provavel (clock dobrado).
static const uint32_t BAUDS[] = {115200, 230400, 57600, 38400, 19200, 9600};
static const int N_BAUDS = sizeof(BAUDS) / sizeof(BAUDS[0]);

static const char BANNER[] = "\x10/boot.bin";
static const size_t BANNER_TAM = sizeof(BANNER) - 1;

HardwareSerial Z80(1);
static uint32_t baudBom = 0;

// -------------------------------------------------------------------------

static void resetaZ80() {
  if (PINO_RESET < 0) {
    Serial.println("[teste] aperte o RESET da placa agora (5 s)...");
    delay(5000);
    return;
  }
  // O RESET do Z80 e ativo em nivel baixo e tem pull-up para 5 V. Puxamos
  // para baixo e depois voltamos o pino a ALTA IMPEDANCIA (INPUT) em vez de
  // mandar 3,3 V, que brigaria com o pull-up de 5 V.
  pinMode(PINO_RESET, OUTPUT);
  digitalWrite(PINO_RESET, LOW);
  delay(50);
  pinMode(PINO_RESET, INPUT);
  delay(50);
}

// Escuta por `ms`. Devolve true se achou o banner. Mostra tudo que chegou.
static bool escuta(uint32_t ms, bool mostrar) {
  size_t casados = 0;
  uint8_t brutos[64];
  size_t n = 0;
  bool achou = false;
  uint32_t t0 = millis();

  while (millis() - t0 < ms) {
    if (!Z80.available()) { delay(1); continue; }
    uint8_t b = (uint8_t)Z80.read();
    if (n < sizeof(brutos)) brutos[n++] = b;

    casados = (b == (uint8_t)BANNER[casados]) ? casados + 1
            : (b == (uint8_t)BANNER[0] ? 1 : 0);
    if (casados == BANNER_TAM) { achou = true; break; }
  }

  if (mostrar && n) {
    Serial.print("        recebi: ");
    for (size_t i = 0; i < n; i++) Serial.printf("%02X ", brutos[i]);
    Serial.print("  |");
    for (size_t i = 0; i < n; i++)
      Serial.write((brutos[i] >= 0x20 && brutos[i] < 0x7F) ? brutos[i] : '.');
    Serial.println("|");
  } else if (mostrar) {
    Serial.println("        silencio total");
  }
  return achou;
}

static void diagnostico(bool houveBytes) {
  Serial.println();
  if (houveBytes) {
    Serial.println("[teste] CHEGARAM BYTES, mas nenhum baud deu o banner.");
    Serial.println("        A placa esta viva e transmitindo - e so sincronismo.");
    Serial.println("        - o clock do SIO e mesmo 3,6864 MHz?");
    Serial.println("        - o WR4 do bios.asm esta em x32 (84h)?");
    Serial.println("        - o cristal e o esperado?");
  } else {
    Serial.println("[teste] NENHUM BYTE, em nenhuma taxa.");
    Serial.println("        - a placa esta energizada? 5 V em todos os CIs?");
    Serial.println("        - a EEPROM tem a bios.bin gravada?");
    Serial.println("        - o cristal esta oscilando?");
    Serial.println("        - RX e TX estao trocados?");
    Serial.println("        - o Level Converter tem HV=5V, LV=3,3V e GND comum?");
    Serial.println("          (o erro mais comum e o LV sem os 3,3 V: o modulo");
    Serial.println("           nao conduz e parece defeito de software)");
    Serial.println("        - WAIT, BUSRQ, NMI e INT do Z80 tem pull-up?");
    Serial.println("          (entrada solta oscila e trava o processador)");
  }
}

void setup() {
  Serial.begin(115200);
  delay(500);
  Serial.println();
  Serial.println("=== teste de sinal de vida do Z80 ===");
  Serial.println("procurando o banner 10h + \"/boot.bin\"");
  Serial.println();

  bool houveBytes = false;

  for (int i = 0; i < N_BAUDS && !baudBom; i++) {
    Serial.printf("[teste] tentando %u baud\n", (unsigned)BAUDS[i]);
    Z80.begin(BAUDS[i], SERIAL_8N1, PINO_RX, PINO_TX);
    delay(50);
    while (Z80.available()) Z80.read();        // limpa o que sobrou

    resetaZ80();
    if (escuta(3000, true)) {
      baudBom = BAUDS[i];
      break;
    }
    if (Z80.available()) houveBytes = true;
  }

  Serial.println();
  if (!baudBom) {
    diagnostico(houveBytes);
    Serial.println();
    Serial.println("[teste] ficando em 115200 e repassando tudo que chegar.");
    Z80.begin(115200, SERIAL_8N1, PINO_RX, PINO_TX);
    return;
  }

  Serial.printf("[teste] BANNER RECEBIDO em %u baud.\n", (unsigned)baudBom);
  Serial.println("        A placa esta boa: alimentacao, clock, EEPROM,");
  Serial.println("        decodificador, SIO, conversor de nivel e fiacao.");
  if (baudBom != 115200) {
    Serial.println();
    Serial.printf("        ATENCAO: %u, nao 115200. O firmware e o emulador\n",
                  (unsigned)baudBom);
    Serial.println("        esperam 115200. Ajuste o divisor do WR4 no");
    Serial.println("        bios.asm (84h = x32, 0C4h = x64) ou o BAUD do");
    Serial.println("        firmware.");
  }
  Serial.println();
  Serial.println("[teste] agora e passagem direta: o que o Z80 mandar aparece");
  Serial.println("        aqui, e o que voce digitar vai para o Z80.");
  Serial.println();
}

void loop() {
  while (Z80.available()) Serial.write((uint8_t)Z80.read());
  while (Serial.available()) Z80.write((uint8_t)Serial.read());
}
