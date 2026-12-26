# bematech-printer

[![CI](https://github.com/juuh42dias/bematech-printer/actions/workflows/ci.yml/badge.svg)](https://github.com/juuh42dias/bematech-printer/actions/workflows/ci.yml)
[![Ruby](https://img.shields.io/badge/ruby-%3E%3D%203.1-CC342D)](https://www.ruby-lang.org)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE.txt)

Gem Ruby **sem dependências externas de runtime** para integrar sistemas web de PDV/ERP às impressoras térmicas e fiscais **Bematech** (e à linha **Elgin** compatível).

- **Impressão não fiscal**: comandos **ESC/POS** e **ESC/Bema** (texto, estilos, códigos de barras, QR Code, imagens PNG/PBM, gaveta, guilhotina, bipe e status).
- **Recibos de PDV**: DSL de recibo com colunas, itens, totais, pagamentos e QR Code, independente do protocolo.
- **Impressoras fiscais**: cliente nativo do protocolo **ESC-ECF** (Ato Cotepe/ICMS — MP-4200 TH FI / FI II), sem DLL do fabricante.
- **Integração web**: transportes TCP (porta 9100), serial/USB, spool, HTTP e um **agente local de impressão** (`bematech-print-agent`) para o navegador alcançar impressoras USB/seriais do caixa.
- **CLI** (`bematech-printer`) para testes, geração de recibos e diagnóstico.

> **Aviso importante sobre impressão fiscal**
>
> A emissão de documentos fiscais válidos (Cupom Fiscal, NFC-e, SAT etc.) depende de equipamento regularizado perante o Fisco, do software básico do fabricante e, quando aplicável, de PAF-ECF homologado. Esta gem implementa o **protocolo de comunicação** (ESC-ECF) a partir dos manuais públicos da Bematech e do Ato Cotepe/ICMS, mas **não substitui** as obrigações legais do seu sistema nem os utilitários oficiais de homologação. Valide sempre em ambiente de homologação e em impressora real antes de usar em produção. Para o caminho oficial com as bibliotecas do fabricante (Windows/Linux), veja [ElginDeveloperCommunity/Impressoras](https://github.com/ElginDeveloperCommunity/Impressoras).

---

## Sumário

- [Instalação](#instalação)
- [Modelos e compatibilidade](#modelos-e-compatibilidade)
- [Primeiros passos](#primeiros-passos)
- [Comandos de impressão (API de baixo nível)](#comandos-de-impressão-api-de-baixo-nível)
- [Recibos de PDV](#recibos-de-pdv)
- [Impressoras fiscais (ESC-ECF)](#impressoras-fiscais-esc-ecf)
- [Integração web (Rails, PDV e ERP)](#integração-web-rails-pdv-e-erp)
- [Agente local de impressão](#agente-local-de-impressão)
- [CLI](#cli)
- [Validação e publicação no RubyGems](#validação-e-publicação-no-rubygems)
- [Referências](#referências)
- [Desenvolvimento](#desenvolvimento)
- [Licença](#licença)

---

## Instalação

Requisitos: **Ruby >= 3.1**. Nenhuma gem de runtime é necessária (apenas a biblioteca padrão).

> **Status:** a gem **ainda não foi publicada no RubyGems** — por enquanto está disponível apenas pelo GitHub. O caminho para publicação já está preparado e é manual por design; veja [Validação e publicação no RubyGems](#validação-e-publicação-no-rubygems) e [RELEASING.md](RELEASING.md).

Baixe o `.gem` na página de [Releases](https://github.com/juuh42dias/bematech-printer/releases) e instale localmente:

```bash
gem install bematech-printer-0.1.0.gem
```

Ou use direto do GitHub no `Gemfile`:

```ruby
# Gemfile
gem "bematech-printer", github: "juuh42dias/bematech-printer"
```

Ou, para desenvolvimento local:

```ruby
gem "bematech-printer", path: "../bematech-printer"
```

```ruby
require "bematech-printer"
```

---

## Modelos e compatibilidade

A gem trabalha com **perfis** de modelo (colunas, pontos por linha, modos de comando e recursos). Você pode sobrescrever colunas e recursos pontuais conforme o firmware da sua impressora.

| Perfil (`model:`) | Modelos | Colunas | Modos | QR | Imagem raster |
|---|---|---|---|---|---|
| `:mp_4200_th` (padrão) | Bematech MP-4200 TH / HS / ADV | 48 | `esc_pos`, `esc_bema` | sim¹ | sim (ESC/POS) |
| `:mp_4000_th` | Bematech MP-4000 TH | 48 | `esc_pos`, `esc_bema` | não² | sim (ESC/POS) |
| `:elgin_esc_pos` | Elgin/Bematech 80 mm: i7 Plus, i8, i9, ix, Fitpos, BK-T681, MP-2800, MP-5100 TH, MP-100S... | 48 | `esc_pos` | sim¹ | sim |
| `:esc_pos_58mm` | impressoras 58 mm compatíveis com ESC/POS | 32 | `esc_pos` | sim¹ | sim |
| `:esc_bema_generic` | MP-2000, MP-3000, MP-4000, MP-5100 TH, MP-100S etc. (somente ESC/Bema) | 48 | `esc_bema` | não | não |

1. O QR Code depende de firmware compatível. Teste na impressora antes de usar em produção; é possível forçar com `features: { qr: true }`.
2. O manual da MP-4000 TH não documenta QR Code; para habilitar em firmwares compatíveis use `features: { qr: true }`.

Também é possível usar aliases como `model: "MP-4200 HS"`, `:mp4200th`, `:i9`, `:mp_5100_th`, `:mp_100s`, `:mp_2800`, etc., e personalizar:

```ruby
printer = Bematech::Printer.new(model: :elgin_esc_pos, columns: 42, transport: :memory)
```

Segundo a wiki da Elgin, **as impressoras Elgin/Bematech são compatíveis entre si** em comunicação direta ESC/POS (mantendo o firmware atualizado) — por isso o perfil `:elgin_esc_pos` cobre a linha Elgin e modelos Bematech equivalentes. Os manuais de referência estão em [Referências](#referências).

---

## Primeiros passos

### Rede / Ethernet / Wi-Fi (TCP)

Impressoras com interface de rede (ou servidor de impressão) escutam a porta **9100** em modo raw:

```ruby
printer = Bematech::Printer.new(model: :mp_4200_th, host: "192.168.0.50", port: 9100)

printer.print do |b|
  b.reset                             # troca para ESC/POS (se preciso), ESC @ e página de código
  b.align(:center)
  b.bold(true).text_size(2, 2).line("PADARIA DA JU")
  b.bold(false).text_size(1, 1).line("CNPJ: 12.345.678/0001-90")
  b.align(:left).separator
  b.line("Pão francês  0,5 KG x 12,90      R$ 6,45")
  b.feed(2)
  b.cut(feed: 2)
end
```

### USB/serial (porta virtual COM ou `/dev/ttyUSB0`)

No Linux/macOS a porta é configurada automaticamente via `stty` (baudrate, bits, paridade, fluxo):

```ruby
printer = Bematech::Printer.new(
  model: :mp_4200_th,
  transport: { type: :serial, path: "/dev/ttyUSB0", baud: 115_200 }
)
```

No Windows, use a porta COM virtual criada pelo driver USB da Bematech/Elgin (ex.: `path: "COM3"`). A configuração da porta não é feita via `stty`; ajuste-a previamente nas propriedades da porta ou prefira o [agente local](#agente-local-de-impressão).

### Spool / arquivo

Gera os bytes em um arquivo (útil para conferência, envio via CUPS `lp -o raw` ou integração com spoolers):

```ruby
printer = Bematech::Printer.new(model: :mp_4200_th, path: "cupom.bin")
# ou: transport: { type: :spool, path: "cupom.bin", append: false }
# também funciona apontando para dispositivo: path: "/dev/usb/lp0"
```

### Memória (preview/testes)

```ruby
printer = Bematech::Printer.new(model: :mp_4200_th, transport: :memory)
bytes = printer.render { |b| b.reset.line("Olá") }  # String binária (ASCII-8BIT), sem enviar
printer.print { |b| b.reset.line("Olá") }            # envia para o transporte em memória
printer.transport.output                             # bytes acumulados
```

### Formas de transporte

| Configuração | Classe | Observações |
|---|---|---|
| `host: "192.168.0.50", port: 9100` | `Transport::Tcp` | Conexão sob demanda, timeouts configuráveis, escrita/leitura binária |
| `transport: { type: :serial, path: "...", baud: 9600 }` | `Transport::Serial` | `data_bits`, `stop_bits`, `parity` (`:none/:even/:odd`), `flow_control` (`:none/:rts_cts/:xon_xoff`) |
| `path: "cupom.bin"` / `transport: { type: :spool, path: "..." }` | `Transport::Spool` | Sobrescreve por padrão; `append: true` concatena |
| `transport: { type: :http, url: "http://127.0.0.1:9101/print", printer: "caixa1", token: "..." }` | `Transport::Http` | Envia bytes a um agente local/remoto |
| `transport: :memory` | `Transport::Memory` | Acumula saída e simula respostas (`stub_read`) |

Todos os erros herdam de `Bematech::Printer::Error`: `ConnectionError`, `TimeoutError`, `ProtocolError`, `UnsupportedError`, `ValidationError`, `FiscalError`.

### Páginas de código e acentos

O texto Ruby (UTF-8) é convertido para a página de código da impressora. O padrão é **CP850** (suporta português: `ç`, `ã`, `é`, `õ`...). Caracteres não representáveis viram `?`.

```ruby
printer = Bematech::Printer.new(transport: :memory, code_page: :cp860) # ou cp437, cp858, cp866, cp864
```

- No **ESC/POS** (`ESC t n`): CP437, CP850, CP860, CP858, CP866, CP864. **UTF-8 não é suportado** nesse modo.
- No **ESC/Bema** (`ESC t n`): as mesmas páginas (`cp858` e `cp864` são extensões documentadas em modelos compatíveis) e **UTF-8** (`code_page: :utf8`, `ESC t 8`).
- A cada `reset` a página configurada é reenviada à impressora.

### Troca de modo (ESC/POS ↔ ESC/Bema)

A MP-4200 TH e a MP-4000 TH aceitam os dois conjuntos de comandos, selecionados por `GS F9h`:

- `GS F9h 20h 31h` → usa ESC/POS temporariamente (sem gravar na memória);
- `GS F9h 20h 30h` → usa ESC/Bema temporariamente;
- `GS F9h 35h 00h/01h` → grava ESC/Bema/ESC/POS como padrão (não usado pela gem);
- `GS F9h 1Fh 31h` → retorna ao modo anterior.

Por padrão (`switch_mode: true`) o `reset` envia a troca temporária antes do `ESC @`, então você não precisa reconfigurar a impressora. Use `mode: :esc_bema` ou `mode: :esc_pos` para escolher o conjunto e `switch_mode: false` para não enviar a troca.

---

## Comandos de impressão (API de baixo nível)

```ruby
printer.print do |b|
  b.reset
  b.text("sem quebra").line(", agora com quebra")
  b.feed(2)                        # avança linhas
  b.align(:center)                 # :left, :center, :right
  b.bold(true).underline(true).italic(true)
  b.text_size(2, 2)                # largura e altura (ESC/POS: 1..8; ESC/Bema: 1..2)
  b.line("TÍTULO")
  b.text_size(1, 1).bold(false)
  b.raw("\x1B\x40")                # bytes crus
end
```

| Método | ESC/POS | ESC/Bema | Observações |
|---|---|---|---|
| `reset` | `GS F9 20 31` + `ESC @` + `ESC t` | `GS F9 20 30` + `ESC @` + `ESC t` | Código page configurado é reenviado |
| `text(str)` / `line(str)` | texto + `LF` | texto + `LF` | `str` é opcional em `line` |
| `feed(n)` | `LF * n` | `LF * n` | `n >= 0` |
| `align(:left/:center/:right)` | `ESC a n` | `ESC a n` | |
| `bold(on)` | `ESC E n` | `ESC E` / `ESC F` | |
| `underline(on)` | `ESC - n` | `ESC - n` | |
| `italic(on)` | `ESC 4` / `ESC 5` | `ESC 4` / `ESC 5` | |
| `reverse(on)` | `GS B n` | — | `UnsupportedError` no ESC/Bema |
| `upside_down(on)` | `ESC { n` | — | `UnsupportedError` no ESC/Bema |
| `text_size(w, h = w)` | `GS ! n` (1..8) | `ESC ! n` (1..2) | No ESC/Bema usa bits 4 (altura) e 5 (largura) |
| `font(:a/:b)` | `ESC M n` | `ESC H` / `SI` | |
| `condensed(on)` | `SI` / `DC2` | `SI` / `ESC H` | |
| `code_page = :cp850` | `ESC t n` | `ESC t n` | Ver páginas suportadas |
| `line_spacing(n = nil)` | `ESC 3 n` / `ESC 2` | `ESC 3 n` / `ESC 2` | ESC/Bema: n/144"; ESC/POS: n pontos |
| `cut(partial: false, feed: nil)` | `GS V 0/1` | `ESC w` / `ESC m` | `feed` = linhas antes do corte |
| `drawer_kick(pin: 1, on_time: 100, off_time: 100)` | `ESC p m t1 t2` | `ESC v n` / `ESC 80h n` | ESC/Bema: 50..250 ms, `off_time` ignorado |
| `beep(count: 1, duration: 100, interval: 100)` | `ESC ( A ...` | `ESC ( A 04 00 01 nL nH 01` | |
| `barcode(data, ...)` | `GS k` | `GS k` | Ver abaixo |
| `qr_code(data, ...)` | `GS ( k` (cn=49) | `GS k Q` | Depende de firmware |
| `image(source, ...)` | `GS v 0` | — | `UnsupportedError` no ESC/Bema |
| `raw(bytes)` | bytes crus | bytes crus | |

### Códigos de barras 1D

```ruby
b.barcode("7891234567895", symbology: :ean13, height: 70, width: 2, hri: :below)
b.barcode("PEDIDO-1042", symbology: :code128, height: 80, width: 3, hri: :both)
```

- Simbologias: `:upc_a`, `:upc_e`, `:ean13`, `:ean8`, `:code39`, `:itf`, `:codabar`, `:code93`, `:code128` (aliases como `"EAN-13"`, `"code-128"` são aceitos).
- `hri`: `:none`, `:above`, `:below` (padrão), `:both`.
- `width`: 2..6 no ESC/POS; 2..4 no ESC/Bema. `height`: 1..255.
- Validações: EAN-13 (12/13 dígitos), EAN-8 (7/8), UPC-A (11/12), UPC-E (6..12), ITF (par), CODE39 (maiúsculas, dígitos e `$ % + - . /`), CODE93/128 (ASCII), até 255 bytes.
- O código de barras encerra a linha: chame `barcode` com o buffer de texto vazio (o `Receipt` já cuida disso).

### QR Code

```ruby
# ESC/POS (GS ( k): model1/model2/micro, module_size 1..16, correção :l/:m/:q/:h
b.align(:center).qr_code("https://www.fazenda.pr.gov.br/nfce/qrcode?p=...", module_size: 4, error_correction: :m)

# ESC/Bema (GS k Q): module_size 1..127, model2/micro, encoding 0..3 (padrão 2 = binário)
b.qr_code("https://...", module_size: 4, error_correction: :m, encoding: 2)
```

### Imagens (ESC/POS)

```ruby
b.align(:center).image("logo.png", dither: true)   # ou um objeto Bematech::Printer::Image
```

- Aceita **PNG** (sem entrelaçamento; 1 a 16 bits; cinza, RGB, paleta, cinza+alfa, RGBA; filtros 0–4) e **PBM** (P1/P4), além de caminho, `IO` ou bytes.
- A imagem é convertida para 1 bit por ponto (limiar padrão 128), redimensionada proporcionalmente para caber na largura máxima (576 pontos em 80 mm, 384 em 58 mm) e pode usar **dithering de Floyd–Steinberg** (`dither: true`) para fotos/gradientes.
- `threshold:` ajusta o limiar (0..255) e `max_width:` limita a largura em pontos.

### Status da impressora

```ruby
status = printer.status(timeout: 2.0)   # envia GS F8h 31 (5 bytes)
status.online?          # => true
status.paper_out?       # sem papel
status.paper_low?       # pouco papel
status.cover_open?      # tampa aberta
status.drawer_open?     # gaveta aberta
status.busy?            # imprimindo (buffer não vazio)
status.error?           # erro genérico
status.cutter_error?    # erro de guilhotina
status.head_overheated?
status.command_set      # => :esc_pos ou :esc_bema (modo ativo na impressora)
status.firmware         # => "1.2"
status.ok?              # online, com papel, tampa fechada e sem erros
status.to_h             # todos os campos
```

Requer transporte com leitura (TCP ou serial). Em transporte sem leitura (spool) levanta `UnsupportedError`; se a impressora não responder, `TimeoutError`.

---

## Recibos de PDV

`Bematech::Printer::Receipt` monta o cupom de forma independente do protocolo e das colunas; ao imprimir, o recibo é convertido para ESC/POS ou ESC/Bema.

```ruby
printer = Bematech::Printer.new(model: :mp_4200_th, host: "192.168.0.50")

printer.print_receipt do |r|
  r.title "PADARIA DA JU"                         # centralizado, negrito, 2x
  r.center "CNPJ: 12.345.678/0001-90"
  r.center "Rua das Flores, 123 - Curitiba/PR"
  r.blank
  r.separator "="
  r.center "PEDIDO Nº 1042", bold: true
  r.line "Data: #{Time.now.strftime('%d/%m/%Y %H:%M')}"
  r.separator
  r.item "001", "Pão francês", qty: 0.5, unit: "KG", unit_price: 12.90, total: 6.45
  r.item "002", "Café especial coado 200ml", qty: 2, unit: "UN", unit_price: 8.50, total: 17.00
  r.separator "-"
  r.total "Subtotal", 23.45
  r.total "Desconto", -2.00
  r.total "TOTAL", 21.45, bold: true, size: :double
  r.payment "PIX", 21.45
  r.blank
  r.center "Obrigado pela preferência!"
  r.qr_code "https://exemplo.com/nfce/123", label: "Consulte sua NFC-e"
  r.barcode "1234567890128", symbology: :ean13
  r.cut(feed: 3)
end
```

Layout gerado (48 colunas):

```text
  PADARIA DA JU                       (centralizado, negrito, 2x)
            CNPJ: 12.345.678/0001-90
       Rua das Flores, 123 - Curitiba/PR

================================================
                 PEDIDO Nº 1042
Data: 26/12/2026 17:05
------------------------------------------------
001 Pão francês
  0,5 KG x 12,90                            6,45
002 Café especial coado 200ml
  2 UN x 8,50                              17,00
------------------------------------------------
Subtotal                                R$ 23,45
Desconto                                -R$ 2,00
TOTAL           R$ 21,45                (negrito, 2x)
PIX                                     R$ 21,45

           Obrigado pela preferência!
               Consulte sua NFC-e
                [QR CODE]
              [código de barras]
                  [corte]
```

### Métodos do `Receipt`

| Método | Descrição |
|---|---|
| `text(str, align:, bold:, underline:, italic:, reverse:, size:, width:, height:, wrap:)` | Texto com quebra automática; `size: :double`/`:triple`/1..8; `wrap: false` preserva espaços |
| `center`, `right`, `left`, `title` | Atalhos de alinhamento; `title` = centralizado + negrito + `size: :double` |
| `blank(n = 1)` / `feed(n = 1)` | Avança `n` linhas |
| `separator(char = "-", size: nil, bold: false)` | Linha preenchida até a largura disponível |
| `columns_row(*cells, widths:, align:, bold:, underline:, size:, gap: 1)` | Colunas com quebra de células longas |
| `item(code, description, qty:, unit:, unit_price:, total:, bold:)` | Item no padrão de cupom (código/descrição + qtd x unitário + total à direita) |
| `total(label, amount, bold:, size:, symbol: true, underline:)` / `payment` | Rótulo à esquerda, valor à direita; `Numeric` vira `R$ 1.234,56`; `symbol: false` remove `R$` |
| `barcode(data, symbology:, height:, width:, hri:, align:)` | Código de barras 1D |
| `qr_code(data, module_size:, error_correction:, align:, label:, **opções)` | QR Code (`model:`, `encoding:` etc. conforme protocolo) |
| `image(source, align:, **opções)` | Imagem raster (ESC/POS) |
| `cut(partial: false, feed: 3)` | Avança linhas e corta |
| `drawer(pin: 1, on_time: 100, off_time: 100)` | Aciona gaveta |
| `beep(count: 1, duration: 100, interval: 100)` | Bipe |
| `raw(bytes)` / `reset` | Bytes crus / reset no ponto atual |
| `money(valor, symbol: true)`, `quantity(valor)` | Formatação brasileira (`R$ 1.234,56`, `0,5`) |

Observações:

- O recibo é uma lista de operações (`receipt.ops`) e pode ser montado uma vez e aplicado em impressoras diferentes: `printer.receipt { ... }` usa as colunas da impressora; `printer.print(receipt)` envia.
- Por padrão o recibo começa com `reset` (`init: true`). Use `Receipt.new(init: false)` para inserir no meio de outro job.
- No ESC/Bema, `size:` aceita no máximo 2x e `reverse: true` levanta `UnsupportedError` (use o modo ESC/POS se precisar).
- `total` com `Numeric` usa ponto como separador decimal no Ruby (ex.: `12.90`); strings como `"12,90"` são impressas como estão.

---

## Impressoras fiscais (ESC-ECF)

`Bematech::Printer::Fiscal` fala o protocolo **ESC-ECF** (Ato Cotepe/ICMS, Apêndice III do manual da MP-4200 TH FI II) diretamente pela serial/USB virtual ou rede, sem `BemaFI32.dll`.

### Como funciona

```text
Envio:     SOH  SEQ  CMD  EXT  TBC_L TBC_H  BCD...  CHK
Aceite:    ACK (0x06) | NAK + CAT + RET(4) | WAK + CAT + RET(4)
Status:    ENQ SPR  ->  WAK... ou Resultado:
Resultado: SOH  SEQ  CMD  EXT  CAT  RET(4)  TBR_L TBR_H  BRS...  CHK
```

- `SEQ` incrementa a cada comando (0..255); `CHK` é a soma módulo 256 dos bytes após o `SOH`; `CAT = 0` indica sucesso.
- `WAK` antes do `ACK` faz a gem aguardar e reenviar o pacote; `WAK` durante o processamento repete o `ENQ` até o resultado.
- Parâmetros alfanuméricos são codificados em **Windows-1252** (Latin I), com `|` removido de textos livres.
- `timeout:` (padrão 15 s) limita a espera por respostas/impressões; use algo como 30–60 s para Leitura X e Redução Z.

### Exemplo de venda

```ruby
fiscal = Bematech::Printer::Fiscal.new(
  transport: { type: :serial, path: "/dev/ttyUSB0", baud: 115_200 },
  timeout: 30
)

fiscal.open_receipt                                   # sem consumidor
# fiscal.open_receipt(cpf_cnpj: "12345678909", name: "MARIA DA SILVA", address: "Rua A, 123")

fiscal.sell_item(
  code: "001", description: "Pão francês", tax_situation: "T1",
  unit: "KG", quantity: 0.5, unit_price: 12.90
)
fiscal.sell_item(
  code: "002", description: "Café coado 200ml", tax_situation: "T1",
  unit: "UN", quantity: 2, unit_price: 8.50
)

# Desconto de R$ 2,00 no subtotal (type: :value, operation: :discount)
fiscal.discount_subtotal(value: 2.00)

fiscal.payment(index: "01", value: 21.45)             # PIX
fiscal.close_receipt(message: "Obrigado pela preferência!")
```

### Comandos disponíveis

| Método | Comando ESC-ECF | Descrição |
|---|---|---|
| `open_receipt(cpf_cnpj:, name:, address:)` | `0x01` | Abertura de Cupom Fiscal (consumidor opcional) |
| `sell_item(code:, description:, tax_situation:, unit:, quantity:, unit_price:, quantity_decimals:, price_decimals:, calculation:)` | `0x02` | Registro de item (`calculation`: `"A"` arredonda, `"T"` trunca) |
| `cancel_item(n)` | `0x03` | Cancela item em emissão |
| `payment(index:, value:, installments: 1, info:, method_code:)` | `0x04` | Pagamento (valor em reais; `index` é o índice do meio de pagamento) |
| `close_receipt(message:, additional_copy: false, cut: true)` | `0x05` | Encerramento do cupom |
| `cancel_issued_receipt(coo:, cnpj:)` | `0x07` | Cancela cupom já emitido |
| `discount_item(value:, item: nil, operation: :discount, type: :value)` | `0x1B` | Desconto/acréscimo em item (`operation: :increase`, `type: :percentage`) |
| `cancel_discount_item(item:, operation: :discount)` | `0x1C` | Cancela desconto/acréscimo em item |
| `discount_subtotal(value:, operation: :discount, type: :value)` | `0x1D` | Desconto/acréscimo em subtotal |
| `cancel_discount_subtotal(value:, operation: :discount)` | `0x1E` | Cancela desconto/acréscimo em subtotal |
| `cancel_current_receipt` | `0x1F` | Cancela cupom/comprovante em emissão |
| `consumer_footer(cpf_cnpj:, name:, address:)` | `0x95` | Identificação do consumidor no rodapé |
| `open_non_fiscal(cpf_cnpj:, name:, address:)` | `0x10` | Abertura de Comprovante Não Fiscal |
| `non_fiscal_item(index:, value:)` | `0x11` | Item em CNF (índice do totalizador não fiscal) |
| `close_non_fiscal(cut: true, message:)` | `0x12` | Encerramento de CNF |
| `reverse_payment(from_index:, to_index:, value:, installments: 1, message:)` | `0x13` | Estorno de meio de pagamento |
| `sangria(value:, type: 0, message:)` | `0x17` | Sangria (`type: 0`) / fundo de troco (`type: 1`) |
| `read_x(media: 0)` | `0x14` | Leitura X |
| `reduce_z(date: Time.now, transmit: true)` | `0x15` | Redução Z (data/hora; `transmit` envia os dados da RZ no BRS) |
| `read_memory_fiscal(media:, type:, mode:, initial:, final:)` | `0x16` | Leitura da Memória Fiscal |
| `read_rtpa(media: 0)` | `0x20` | Leitura RTPA |
| `reprint_mfd(type:, initial:, final:)` | `0x64` | Reimpressão de MFD |
| `open_report(index: 1)` / `report_text(text)` / `close_report(cut: true)` | `0x0C` / `0x09` / `0x0A` | Relatório gerencial / CCD |
| `rtd(text)` | `0x23` | RTD na Redução Z |
| `complement_message(text)` | `0x18` | Mensagem complementar do aplicativo (até 84 chars) |
| `open_drawer` / `cut_paper` / `abort_readings` | `0x06` / `0x0B` / `0x19` | Gaveta, guilhotina, interrompe leituras |
| `capture(group:, index: 0)` | `0x1A` | Captura Eletrônica de Dados (retorna o BRS) |
| `fixed_counters(index: 0)` | `0x1A` grupo 1 | Hash dos contadores fixos (COO, GNF, CRZ...) |
| `general_totals(index: 0)` | `0x1A` grupo 4 | Hash dos totalizadores gerais (GT, VB, venda líquida...) |
| `payment_totals(index: 0)` | `0x1A` grupo 7 | Hash dos totalizadores por meio de pagamento |
| `movement_status` | `0x1A` grupo 8 | `{ date:, status: :no_movement/:open/:z_pending, status_code:, coo_initial:, gt_initial: }` |
| `clock` / `operating_times` | `0x1A` grupos 9/10 | Relógio (`ddmmaaaahhmmss`) e tempos operacionais |
| `execute(cmd, params = "", ext: 0, timeout:)` / `raw_command` | qualquer | Executa comando bruto e devolve `Response` (`#data`, `#category`, `#ret`, `#raw`) |
| `execute_manufacturer(ext, params)` | `0xFF` + `EXT` | Comandos específicos de fabricante |
| `sync` | `SYN` | Sincroniza a sequência com o ECF |
| `build_packet(cmd, params, ext:, sequence:)` | — | Monta o pacote (útil para inspeção/testes) |

Os métodos devolvem `Bematech::Printer::Fiscal::Response` (`seq`, `command`, `extension`, `category`, `ret`, `data`, `raw_data`, `raw`, `success?`, `reason`). Em `CAT != 0`, `NAK` ou rejeição, é levantado `FiscalError` com `category`, `reason`, `command`, `ret` e mensagem em português (ex.: *"Erro fiscal: categoria 5 (Erro em Cupom Fiscal), motivo 1 - existe um Cupom Fiscal aberto [comando open_receipt, seq 0]"*).

### Decisões e boas práticas

- **Formatação de parâmetros**: a gem espera valores decimais (`quantity: 0.5`, `unit_price: 12.90`) e converte para os dígitos escalados do protocolo (`0.5` com 3 casas → `"500"`, `12.90` com 2 casas → `"1290"`). Para `quantity_decimals`, o padrão é `0` para quantidades inteiras e `3` para fracionárias. Percentuais de desconto são inteiros (ex.: `10` → 10%); se precisar de fração, use `type: :value`.
- **Situação tributária**: `T1`..`T30` (ICMS), `S1`..`S30` (ISS), `I`, `F`, `N`, `IS`, `FS`, `NS` (conforme cadastro de alíquotas na impressora).
- **CNPJ/CPF**: aceita até 20 caracteres (com ou sem máscara), seguindo os exemplos do manual.
- **Métodos equivalentes à BemaFI32**: `AbreCupom` → `open_receipt`, `VendeItem` → `sell_item`, `EfetuaFormaPagamento` → `payment`, `FechaCupom` → `close_receipt`, `LeituraX` → `read_x`, `ReducaoZ` → `reduce_z`, `Sangria` → `sangria`, `Suprimento`/`RecebimentoNaoFiscal` → `open_non_fiscal` + `non_fiscal_item` + `close_non_fiscal`.
- **Caminho oficial do fabricante**: se você já usa ou precisa das DLLs `BemaFI32.dll`/`BemaMFD*.dll` (Windows) ou `libbemafiscal` (Linux), elas e os exemplos (Pascal, Java, Python, Node) estão em [ElginDeveloperCommunity/Impressoras](https://github.com/ElginDeveloperCommunity/Impressoras) → `Impressoras Fiscais/Bematech/MP-4200 TH FI II`. O `BemaFI32.ini` de exemplo usa `ProtocoloUnico=1` para o convênio 09/09 (e `0` para 85/01), `Porta=COM5`, `BaudRate=9600`, `ModeloImp=BEMATECH`.
- **Status/limitações**: esta implementação foi escrita a partir dos manuais e validada com testes unitários e transporte simulado; **ainda não foi executada em impressora física** neste repositório. Recursos como `capture` dependem do firmware/modelo — teste cada comando no equipamento antes de produção. Para PAF-ECF, MFD, CF-e-ECF e NFC-e, consulte também os utilitários oficiais (WinITFI2, WinMFD2/3) e as exigências do seu estado.

---

## Integração web (Rails, PDV e ERP)

Existem dois desenhos comuns:

### 1. Servidor → impressora de rede (mais simples)

A impressora está na mesma rede do servidor de aplicação (ou acessível via VPN): use o transporte TCP direto no service object.

```ruby
# app/services/receipt_printer.rb
class ReceiptPrinter
  def initialize(host: ENV.fetch("PRINTER_HOST"))
    @printer = Bematech::Printer.new(model: :mp_4200_th, host: host, port: 9100)
  end

  def print_order(order)
    @printer.print_receipt do |r|
      r.title order.store.name
      r.center "Pedido #{order.number}"
      r.separator
      order.items.each do |item|
        r.item item.code, item.description, qty: item.quantity, unit: item.unit,
               unit_price: item.unit_price, total: item.total
      end
      r.separator
      r.total "TOTAL", order.total, bold: true, size: :double
      r.cut
    end
  end
end
```

### 2. Navegador → agente local → impressora USB/serial/rede

O navegador não abre sockets TCP crus; a arquitetura usual é um pequeno agente rodando na máquina do caixa:

```text
┌──────────────┐  1. GET /receipts/1042.json (bytes em base64)   ┌─────────────────────┐
│  Rails / PDV │ ───────────────────────────────────────────────▶ │  Navegador (caixa)  │
└──────────────┘                                                  └──────────┬──────────┘
                                                                             │ 2. POST http://127.0.0.1:9101/print
                                                                             │    corpo = bytes ESC/POS
                                                                             ▼
                                                                  ┌─────────────────────┐   3. TCP 9100 / serial / spool
                                                                  │ bematech-print-agent│ ─────────────────────────▶ Impressora
                                                                  └─────────────────────┘
```

No Rails, renderize os bytes no servidor e devolva em base64:

```ruby
# app/controllers/receipts_controller.rb
class ReceiptsController < ApplicationController
  def show
    order = Order.find(params[:id])
    renderer = Bematech::Printer.new(model: :mp_4200_th, columns: 48, transport: :memory)
    bytes = renderer.render do |builder|
      renderer.receipt do |r|
        r.title order.store.name
        r.center "Pedido #{order.number}"
        order.items.each do |item|
          r.item item.code, item.description, qty: item.quantity, unit: item.unit,
                 unit_price: item.unit_price, total: item.total
        end
        r.total "TOTAL", order.total, bold: true
        r.cut
      end.apply(builder)
    end

    render json: { printer: "caixa1", payload: [bytes].pack("m0") }
  end
end
```

No navegador do caixa:

```js
async function printReceipt(orderId) {
  const response = await fetch(`/receipts/${orderId}.json`);
  const { printer, payload } = await response.json();
  const bytes = Uint8Array.from(atob(payload), (char) => char.charCodeAt(0));

  const result = await fetch(`http://127.0.0.1:9101/print?printer=${encodeURIComponent(printer)}`, {
    method: "POST",
    headers: {
      "Content-Type": "application/octet-stream",
      "X-Bematech-Token": "SEGREDO_DO_AGENTE", // opcional, se --token for usado
    },
    body: bytes,
  });
  if (!result.ok) console.error("Falha ao imprimir", await result.json());
}
```

Se o servidor Rails conseguir alcançar o agente (ex.: agente em outra máquina da mesma rede), use `Transport::Http` direto no Ruby — o token fica somente no servidor:

```ruby
printer = Bematech::Printer.new(
  model: :mp_4200_th,
  transport: {
    type: :http,
    url: "http://192.168.0.20:9101/print",
    printer: "caixa1",
    token: ENV.fetch("PRINT_AGENT_TOKEN")
  }
)
printer.print_receipt { |r| r.center("Olá do Rails!"); r.cut }
```

---

## Agente local de impressão

O executável `bematech-print-agent` sobe um servidor HTTP mínimo (sem dependências externas) na máquina do caixa. Cada impressora é configurada com `--printer NOME=ALVO`:

```bash
bematech-print-agent \
  --bind 127.0.0.1 --port 9101 \
  --printer caixa1=tcp://192.168.0.50:9100 \
  --printer caixa2=/dev/ttyUSB0 \
  --printer caixa3=serial:///dev/ttyUSB1?baud=115200\&parity=even \
  --printer backup=spool:///tmp/cupom.bin \
  --default caixa1 \
  --token SEGREDO \
  --allow-origin https://pdv.suaempresa.com.br
```

Formatos de alvo aceitos:

| Alvo | Transporte |
|---|---|
| `tcp://host:porta`, `host:porta`, `host` | TCP (porta padrão 9100) |
| `/dev/ttyUSB0`, `COM3` | Serial (9600 baud) |
| `serial:///dev/ttyUSB0?baud=115200&data_bits=8&stop_bits=1&parity=none&flow_control=none` | Serial com parâmetros |
| `spool:///caminho/arquivo.bin`, `file:///caminho/arquivo.bin` | Spool/arquivo |

### API HTTP

| Método e rota | Descrição |
|---|---|
| `GET /health` (ou `GET /`) | `{ "ok": true, "service": "bematech-print-agent", "version": "...", "printers": ["caixa1"], "default_printer": "caixa1" }` |
| `POST /print` | Corpo binário = bytes de impressão. Impressora via `?printer=nome`, cabeçalho `X-Bematech-Printer` ou a padrão. Responde `{ "ok": true, "printer": "caixa1", "bytes": 1234 }` |
| `OPTIONS *` | Preflight CORS (`204`) |

Códigos de erro: `400` corpo vazio/impressora não informada, `401` token inválido, `403` origem não permitida, `404` impressora desconhecida, `413` corpo maior que `--max-body`, `502` falha ao enviar à impressora, `503` nenhuma impressora configurada.

### Segurança

- O padrão é escutar em **127.0.0.1** (apenas a máquina local). Evite `--bind 0.0.0.0` em redes não confiáveis; a porta 9100 raw não tem autenticação.
- `--token` exige `X-Bematech-Token` em `POST /print` (`/health` e `OPTIONS` continuam livres).
- `--allow-origin` restringe as origens CORS (o padrão `*` aceita qualquer site). Em produção, informe a origem exata do seu PDV web. Lembre-se de que, no navegador, o token fica visível no JavaScript; use-o como proteção adicional contra origens indevidas, não como segredo forte.
- O corpo padrão é limitado a 5 MB (`--max-body BYTES`).
- Para usar como app Rack programaticamente:

```ruby
agent = Bematech::Printer::Agent.new(
  printers: {
    "caixa1" => { type: :tcp, host: "192.168.0.50", port: 9100 },
    "caixa2" => printer_serial # instância de Bematech::Printer ou de Transport
  },
  default: "caixa1",
  token: "SEGREDO",
  allowed_origins: ["https://pdv.suaempresa.com.br"]
)
agent.call(rack_env) # => [status, headers, body]

# Servidor standalone:
server = Bematech::Printer::Agent::Server.new(app: agent, host: "127.0.0.1", port: 9101)
server.start
```

---

## CLI

### `bematech-printer`

```bash
bematech-printer models                  # lista perfis de modelo
bematech-printer --help
bematech-printer --version

# Recibo de demonstração (rede, serial, spool ou arquivo)
bematech-printer demo --host 192.168.0.50
bematech-printer demo --serial /dev/ttyUSB0 --baud 115200
bematech-printer demo --out recibo.bin --mode esc_bema
bematech-printer demo --model esc_pos_58mm --out recibo58.bin

# Texto simples
bematech-printer text "Olá, PDV!" "Segunda linha" --serial /dev/ttyUSB0 --cut

# Status estendido (GS F8h 31)
bematech-printer status --host 192.168.0.50

# Bytes crus em hexadecimal
bematech-printer raw "1B 40 41 0A" --spool /tmp/saida.bin

# Captura Eletrônica de Dados (ESC-ECF): grupo 4 (totalizadores gerais), índice 0
bematech-printer fiscal-capture 4 0 --serial /dev/ttyUSB0 --baud 115200
```

Opções de conexão comuns: `--host/--port`, `--serial/--baud`, `--spool`, `--agent/--token/--printer`, `--model`, `--mode`, `--code-page`, `--columns`, `--[no-]switch-mode`.

### `bematech-print-agent`

Veja [Agente local de impressão](#agente-local-de-impressão). `--help` mostra todas as opções.

---

## Validação e publicação no RubyGems

A gem **ainda não está publicada no RubyGems** — por enquanto é distribuída apenas pelo GitHub ([Releases](https://github.com/juuh42dias/bematech-printer/releases)). O caminho para publicação está pronto e é **manual por design**, para que você valide a gem antes de publicar:

- `bundle exec rake verify` — roda os specs, constrói `pkg/bematech-printer-<versão>.gem`, instala em um `GEM_HOME` isolado e executa smoke tests dos executáveis (`bematech-printer`, `bematech-print-agent`) e da API pública.
- `bundle exec rake release:check` — valida gemspec (metadados, `allowed_push_host`, `rubygems_mfa_required`), seção da versão no `CHANGELOG.md`, presença do `RELEASING.md` e árvore git limpa.
- **CI** (`.github/workflows/ci.yml`) — além dos testes em Ruby 3.1–4.0, o job `package` roda `release:check` + `verify` e publica o `.gem` como artefato.
- **Workflow Release** (`.github/workflows/release.yml`, execução manual) — com `publish=false` (padrão) apenas valida e empacota; com `publish=true`, `confirm_version` igual à versão, tag `vX.Y.Z` apontando para o commit e o secret `RUBYGEMS_API_KEY`, publica com `gem push`.
- `bundle exec rake release:rubygems` — mesma publicação localmente, exigindo `CONFIRM_PUBLISH=yes` e tag no `HEAD`.

O passo a passo completo (roteiro de validação em impressora real, preparação de versão/tag, configuração de API key/trusted publishing, pós-publicação e solução de problemas) está em **[RELEASING.md](RELEASING.md)**.

---

## Referências

- **ElginDeveloperCommunity** — organização oficial de desenvolvedores Elgin/Bematech: <https://github.com/ElginDeveloperCommunity>
  - [Impressoras](https://github.com/ElginDeveloperCommunity/Impressoras) — bibliotecas, exemplos (Pascal, Java, Python, Node, VB6), firmwares, drivers e manuais das impressoras não fiscais e fiscais (inclui `MP-4200 TH FI II` com `BemaFI32.dll`, `BemaMFD*.dll` e `libbemafiscal` para Linux).
  - [Wiki de Impressoras](https://github.com/ElginDeveloperCommunity/Impressoras/wiki) — instalação via CUPS, porta COM virtual, rede/Wi-Fi, dicas de compatibilidade entre modelos.
  - [SAT](https://github.com/ElginDeveloperCommunity/SAT), [MFe](https://github.com/ElginDeveloperCommunity/MFe), [Equipamentos](https://github.com/ElginDeveloperCommunity/Equipamentos), [ElginTEFHUB](https://github.com/ElginDeveloperCommunity/ElginTEFHUB) — SAT, Módulo Fiscal Eletrônico, balanças/leitores/gavetas e TEF.
- **Documentação Elgin** (plataforma de comunicação, funções da E1_Impressora, módulos Android): <https://elgindevelopercommunity.github.io/modules.html>
- **Manuais Bematech**:
  - MP-4200 TH Programmer's Manual (Rev. 1.0, 2010) — comandos ESC/Bema e ESC/POS.
  - MP-4000 TH Programmer's Manual (Rev. 1.4, 2007) — comandos ESC/Bema e ESC/POS.
  - MP-4200 TH FI II — Manual do Usuário (Rev. 1.1, 2018): comandos fiscais ESC-ECF e Apêndice III (comunicação direta).
  - MP-4200 TH FI — Manual do Usuário (modelo anterior, comandos ESC-ECF).
- **Legislação**: Ato Cotepe/ICMS 10/07 (protocolo EsC-ECF) e Ato Cotepe/ICMS 16/09 e alterações (ERT-ECF), disponíveis no site do CONFAZ: <https://www.confaz.fazenda.gov.br/legislacao/atos>.
- **Projeto ACBr** — componentes `ACBrPosPrinter`/`ACBrEscBematech` e `ACBrECFBematech`: referência histórica comunitária para validação do comportamento dos comandos (nenhum código foi copiado; a implementação desta gem foi escrita a partir dos manuais e do protocolo público).
- **Organização `bematech` no GitHub** (projetos históricos): <https://github.com/bematech>.

---

## Desenvolvimento

```bash
bundle install
bundle exec rspec                # suíte completa (231 exemplos)
bundle exec rake                 # tarefa padrão = spec
bundle exec rake verify          # specs + build em pkg/ + instalação isolada + smoke tests
bundle exec rake release:check   # verificações de prontidão para publicação (árvore limpa)
gem build bematech-printer.gemspec
```

Estrutura:

```text
lib/bematech/printer.rb              # classe principal (Bematech::Printer)
lib/bematech/printer/
  protocol/esc_pos.rb                # comandos ESC/POS
  protocol/esc_bema.rb               # comandos ESC/Bema
  receipt.rb                         # DSL de recibos
  fiscal.rb                          # cliente ESC-ECF
  image.rb                           # PNG/PBM -> raster 1 bit
  status.rb                          # status GS F8h 31
  transport/                         # tcp, serial, spool, http, memory
  agent.rb, agent/server.rb          # agente HTTP local (Rack + servidor)
  cli.rb                             # CLIs
  models.rb, code_page.rb, errors.rb, demo.rb
exe/bematech-printer                 # CLI
exe/bematech-print-agent             # agente local
spec/                                # RSpec (231 exemplos)
examples/                            # scripts de exemplo
Rakefile                             # build, verify, release:check, release:rubygems
RELEASING.md                         # checklist de validação e publicação no RubyGems
.github/workflows/                   # ci.yml (testes + pacote) e release.yml (manual)
```

Contribuições são bem-vindas: abra uma issue descrevendo modelo/firmware e comportamento observado (de preferência com o log hexadecimal enviado) ou envie um pull request com testes.

---

## Licença

Distribuído sob a licença [MIT](LICENSE.txt). © 2026 Juliana Dias.
