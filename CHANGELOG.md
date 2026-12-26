# Changelog

Todas as mudanças relevantes desta gem são documentadas neste arquivo.
O formato segue [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/)
e o versionamento segue [Semantic Versioning](https://semver.org/lang/pt-BR/).

## [0.1.0] - 2026-12-26

### Adicionado

- Cliente de impressão `Bematech::Printer` com perfis para MP-4200 TH/HS/ADV,
  MP-4000 TH, linha Elgin/Bematech ESC/POS (i7 Plus, i8, i9, ix, Fitpos,
  BK-T681, MP-2800, MP-5100 TH, MP-100S), impressoras 58 mm e ESC/Bema genérico.
- Protocolo ESC/POS: reset, troca temporária de modo, texto com página de
  código (CP437, CP850, CP860, CP858, CP866, CP864), alinhamento, negrito,
  sublinhado, itálico, reverso, invertido, tamanhos de 1x a 8x, fontes A/B,
  condensado, espaçamento entre linhas, avanço, corte total/parcial, gaveta,
  bipe, códigos de barras 1D (UPC-A/E, EAN-13/8, CODE39, ITF, CODABAR, CODE93,
  CODE128), QR Code (GS ( k) e imagens raster (GS v 0).
- Protocolo ESC/Bema: reset, alinhamento, negrito, sublinhado, itálico,
  tamanhos 1x/2x (ESC !), fontes A/B, condensado, páginas de código (incluindo
  UTF-8), espaçamento, corte (ESC w/ESC m), gaveta (ESC v/ESC 80h), bipe,
  códigos de barras 1D e QR Code nativo (GS k Q).
- `Bematech::Printer::Image`: decodificador PNG (1 a 16 bits, cinza, RGB,
  paleta, cinza+alfa, RGBA, filtros 0–4, sem entrelaçamento) e PBM (P1/P4)
  em Ruby puro, com redimensionamento proporcional, limiar e dithering de
  Floyd–Steinberg.
- `Bematech::Printer::Status`: interpretação do status estendido GS F8h 31.
- `Bematech::Printer::Receipt`: DSL de recibos de PDV com quebra de linha,
  colunas, itens, totais/pagamentos, códigos de barras, QR Code, imagens,
  gaveta, corte e recibo de demonstração (`Bematech::Printer::Demo`).
- `Bematech::Printer::Fiscal`: cliente do protocolo fiscal ESC-ECF (Ato
  Cotepe/ICMS, MP-4200 TH FI / FI II) com enquadramento SOH/SEQ/CMD/EXT/TBC/
  BCD/CHK, polling ENQ, tratamento de ACK/WAK/NAK, categorias de erro e
  comandos de cupom fiscal, comprovantes não fiscais, relatórios, leitura X,
  redução Z, captura eletrônica de dados, sincronismo e comandos de fabricante.
- Transportes: TCP (porta 9100), serial/RS-232 com configuração via `stty`,
  spool/arquivo, HTTP (cliente do agente) e memória.
- `Bematech::Printer::Agent` (app Rack) e `Agent::Server` (servidor HTTP mínimo
  sem dependências) com CORS, token opcional, múltiplas impressoras e límite
  de corpo.
- Executáveis `bematech-printer` (models, demo, text, status, raw,
  fiscal-capture) e `bematech-print-agent`.
- Suíte RSpec com 231 exemplos e workflow de CI no GitHub Actions.
- Caminho de publicação no RubyGems preparado (ainda não publicado):
  `rake build`, `rake verify`, `rake release:check`, `rake release:tag_check`,
  `rake release:rubygems` (com `CONFIRM_PUBLISH=yes`), job `package` na CI,
  workflow **Release** manual (`publish=false` por padrão com validação por
  tag/versão/secret) e guia [RELEASING.md](RELEASING.md).
- Metadados RubyGems no gemspec: `allowed_push_host` fixado em
  `https://rubygems.org`, `documentation_uri`, `rubygems_mfa_required` e
  arquivos do pacote ordenados.
