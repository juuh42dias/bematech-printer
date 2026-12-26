# frozen_string_literal: true

RSpec.describe Bematech::Printer::Receipt do
  def text_ops(receipt)
    receipt.ops.select { |op| op[:type] == :text }
  end

  def text_lines(receipt)
    text_ops(receipt).map { |op| op[:content] }
  end

  describe "formatação de valores" do
    it "formata dinheiro no padrão brasileiro" do
      expect(described_class.money(0)).to eq("R$ 0,00")
      expect(described_class.money(42.85)).to eq("R$ 42,85")
      expect(described_class.money(1234.5)).to eq("R$ 1.234,50")
      expect(described_class.money(1_234_567.89)).to eq("R$ 1.234.567,89")
      expect(described_class.money(-4)).to eq("-R$ 4,00")
      expect(described_class.money(12.9, symbol: false)).to eq("12,90")
      expect(described_class.money("já formatado")).to eq("já formatado")
    end

    it "formata quantidades com até 3 casas, sem zeros à direita" do
      expect(described_class.quantity(2)).to eq("2")
      expect(described_class.quantity(2.0)).to eq("2")
      expect(described_class.quantity(0.5)).to eq("0,5")
      expect(described_class.quantity(1.234)).to eq("1,234")
      expect(described_class.quantity(0.125)).to eq("0,125")
    end
  end

  describe "#text" do
    it "quebra texto por palavras respeitando a largura" do
      receipt = described_class.new(columns: 20) do |r|
        r.text("um dois tres quatro cinco seis")
      end
      expect(text_lines(receipt)).to eq(["um dois tres quatro", "cinco seis"])
    end

    it "quebra palavras maiores que a largura" do
      receipt = described_class.new(columns: 5) { |r| r.text("abcdefghij xy") }
      expect(text_lines(receipt)).to eq(["abcde", "fghij", "xy"])
    end

    it "respeita quebras de linha explícitas e linhas vazias" do
      receipt = described_class.new(columns: 20) { |r| r.text("linha 1\n\nlinha 2") }
      expect(text_lines(receipt)).to eq(["linha 1", "", "linha 2"])
    end

    it "não quebra quando wrap: false" do
      receipt = described_class.new(columns: 10) { |r| r.text("texto bem maior que dez", wrap: false) }
      expect(text_lines(receipt)).to eq(["texto bem maior que dez"])
    end

    it "registra alinhamento e estilo" do
      receipt = described_class.new do |r|
        r.center("Oi", bold: true)
        r.right("Tchau", underline: true)
        r.left("Esquerda", italic: true)
      end
      ops = text_ops(receipt)
      expect(ops.map { |op| op[:align] }).to eq(%i[center right left])
      expect(ops[0][:bold]).to be(true)
      expect(ops[1][:underline]).to be(true)
      expect(ops[2][:italic]).to be(true)
    end

    it "redimensiona a largura efetiva conforme o tamanho do texto" do
      receipt = described_class.new(columns: 20) do |r|
        r.text("123456789012345678901", size: :double)
      end
      expect(text_lines(receipt)).to eq(["1234567890", "1234567890", "1"])
      expect(text_ops(receipt).map { |op| [op[:width], op[:height]] }).to eq([[2, 2], [2, 2], [2, 2]])
    end

    it "aceita width/height independentes e tamanhos numéricos" do
      receipt = described_class.new(columns: 24) do |r|
        r.text("abc", width: 2, height: 3)
        r.text("abc", size: 3)
      end
      expect(text_ops(receipt).map { |op| [op[:width], op[:height]] }).to eq([[2, 3], [3, 3]])
    end

    it "valida alinhamento e tamanho" do
      expect { described_class.new.text("x", align: :middle) }
        .to raise_error(Bematech::Printer::ValidationError, /Alinhamento/)
      expect { described_class.new.text("x", size: :gigante) }
        .to raise_error(Bematech::Printer::ValidationError, /Tamanho/)
      expect { described_class.new(columns: 10).text("x", width: 20) }
        .to raise_error(Bematech::Printer::ValidationError, /entre 1 e 8/)
      expect { described_class.new(columns: 10).text("x", size: 9) }
        .to raise_error(Bematech::Printer::ValidationError, /entre 1 e 8/)
    end

    it "center/right/left e title" do
      receipt = described_class.new(columns: 48) do |r|
        r.center("A")
        r.right("B")
        r.left("C")
        r.title("PADARIA")
      end
      ops = text_ops(receipt)
      expect(ops.map { |op| op[:align] }).to eq(%i[center right left center])
      expect(ops.last).to include(bold: true, width: 2, height: 2)
    end
  end

  describe "#separator, #blank e #feed" do
    it "gera separador com a largura total" do
      receipt = described_class.new(columns: 32) { |r| r.separator("=") }
      expect(text_lines(receipt)).to eq(["=" * 32])
    end

    it "considera o tamanho do texto no separador" do
      receipt = described_class.new(columns: 48) { |r| r.separator("-", size: :double) }
      expect(text_lines(receipt)).to eq(["-" * 24])
    end

    it "adiciona avanços de papel" do
      receipt = described_class.new { |r| r.blank(2).feed(3) }
      expect(receipt.ops).to eq([{ type: :feed, lines: 2 }, { type: :feed, lines: 3 }])
    end
  end

  describe "#columns_row" do
    it "monta colunas com alinhamento e espaçamento" do
      receipt = described_class.new(columns: 12) do |r|
        r.columns_row("PIX", "42,85", widths: [5, 5], align: %i[left right])
      end
      expect(text_lines(receipt)).to eq(["PIX   42,85"])
      expect(text_ops(receipt).first[:align]).to eq(:left)
    end

    it "alinha ao centro e à direita" do
      receipt = described_class.new(columns: 20) do |r|
        r.columns_row("A", "B", widths: [5, 6], align: %i[center right])
      end
      expect(text_lines(receipt)).to eq(["  A        B"])
    end

    it "quebra células longas em várias linhas" do
      receipt = described_class.new(columns: 10) do |r|
        r.columns_row("descrição longa", "1", widths: [7, 2], align: %i[left right])
      end
      expect(text_lines(receipt)).to eq(["descriç  1", "ão", "longa"])
    end

    it "valida larguras" do
      receipt = described_class.new(columns: 10)
      expect { receipt.columns_row("a", "b", widths: [5, 5]) }
        .to raise_error(Bematech::Printer::ValidationError, /ocupam 11/)
      expect { receipt.columns_row("a", "b", widths: [5]) }
        .to raise_error(Bematech::Printer::ValidationError, /mesmo tamanho/)
      expect { described_class.new(columns: 12).columns_row("a", "b", widths: [5, 5], align: [:left]) }
        .to raise_error(Bematech::Printer::ValidationError, /align/)
      expect { receipt.columns_row("a", "b", widths: [0, 5]) }
        .to raise_error(Bematech::Printer::ValidationError, /positivos/)
      expect { receipt.columns_row("a", "b", widths: [3, 3], gap: -1) }
        .to raise_error(Bematech::Printer::ValidationError, /gap/)
      expect { described_class.new(columns: 10).text("x", width: 0) }
        .to raise_error(Bematech::Printer::ValidationError, /zero ou negativa|entre 1 e 8/)
    end
  end

  describe "#item" do
    it "imprime código/descrição e a linha de quantidade, preço e total alinhados" do
      receipt = described_class.new(columns: 48) do |r|
        r.item("001", "Pão francês", qty: 0.5, unit: "KG", unit_price: 12.9, total: 6.45)
      end
      expect(text_lines(receipt)).to eq([
                                          "001 Pão francês",
                                          "  0,5 KG x 12,90".ljust(43) + " 6,45"
                                        ])
      expect(text_lines(receipt)[1].length).to eq(48)
    end

    it "quebra descrições longas em várias linhas" do
      receipt = described_class.new(columns: 32) do |r|
        r.item("002", "Bolo de cenoura com cobertura de chocolate e granulado", qty: 1, unit: "UN",
              unit_price: 9.9, total: 9.9)
      end
      lines = text_lines(receipt)
      expect(lines[0]).to eq("002 Bolo de cenoura com")
      expect(lines[1]).to eq("    cobertura de chocolate e")
      expect(lines[2]).to eq("    granulado")
      expect(lines.last).to eq("  1 UN x 9,90".ljust(27) + " 9,90")
    end

    it "imprime só código e descrição quando não há valores" do
      receipt = described_class.new { |r| r.item("001", "Item simples") }
      expect(text_lines(receipt)).to eq(["001 Item simples"])
    end

    it "quebra a linha quando o valor total não cabe" do
      receipt = described_class.new(columns: 20) do |r|
        r.item("001", "Item", qty: 1, unit: "UN", unit_price: 1234.56, total: 1234.56)
      end
      lines = text_lines(receipt)
      expect(lines[0]).to eq("001 Item")
      expect(lines[1]).to eq("  1 UN x 1.234,56")
      expect(lines[2]).to eq("1.234,56")
      expect(text_ops(receipt).last[:align]).to eq(:right)
    end

    it "aceita total em string e não usa símbolo de moeda" do
      receipt = described_class.new(columns: 30) do |r|
        r.item("001", "Serviço", qty: "2", unit: "UN", unit_price: "10,00", total: "20,00")
      end
      expect(text_lines(receipt).last).to eq("  2 UN x 10,00".ljust(24) + " 20,00")
    end

    it "rejeita código maior que a largura" do
      receipt = described_class.new(columns: 5)
      expect { receipt.item("12345", "x") }.to raise_error(Bematech::Printer::ValidationError, /muito longo/)
    end
  end

  describe "#total / #payment" do
    it "alinha o valor à direita" do
      receipt = described_class.new(columns: 48) { |r| r.total("Subtotal", 1234.5) }
      expect(text_lines(receipt)).to eq(["Subtotal".ljust(48 - 11) + "R$ 1.234,50"])
    end

    it "usa a largura efetiva com tamanho ampliado" do
      receipt = described_class.new(columns: 48) { |r| r.total("TOTAL", 42.85, bold: true, size: :double) }
      op = text_ops(receipt).first
      expect(op[:content]).to eq("TOTAL".ljust(24 - 8) + "R$ 42,85")
      expect(op).to include(bold: true, width: 2, height: 2)
    end

    it "quebra em duas linhas quando não cabe" do
      receipt = described_class.new(columns: 20) do |r|
        r.payment("Cartão de crédito", 1234.5)
      end
      expect(text_lines(receipt)).to eq(["Cartão de crédito", "R$ 1.234,50"])
      expect(text_ops(receipt).last[:align]).to eq(:right)
    end

    it "permite string pronta e remover símbolo" do
      receipt = described_class.new(columns: 30) { |r| r.total("Taxa", "2,00", symbol: false) }
      expect(text_lines(receipt)).to eq(["Taxa".ljust(26) + "2,00"])
    end
  end

  describe "códigos, imagens e comandos" do
    it "registra barcode, qr_code com rótulo, image, cut, drawer, beep e raw" do
      receipt = described_class.new(columns: 48) do |r|
        r.barcode("1234567890128", symbology: :ean13, height: 70)
        r.qr_code("https://exemplo.com", module_size: 5, label: "PIX")
        r.image("logo.png", width: 200)
        r.cut(feed: 2)
        r.drawer(pin: 2, on_time: 150)
        r.beep(count: 2)
        r.raw("\x1B\x40")
        r.reset
      end
      types = receipt.ops.map { |op| op[:type] }
      expect(types).to eq(%i[barcode text qr_code image cut drawer beep raw reset])
      expect(receipt.ops[1]).to include(content: "PIX", align: :center)
      expect(receipt.ops[2][:options]).to eq(module_size: 5, error_correction: :m)
      expect(receipt.ops[0][:align]).to eq(:center)
    end
  end

  describe "#apply" do
    let(:esc_pos) { Bematech::Printer::Protocol::EscPos.new(columns: 48) }
    let(:esc_bema) { Bematech::Printer::Protocol::EscBema.new(columns: 48) }

    it "inicia com reset e aplica estilos e comandos no protocolo" do
      receipt = described_class.new(columns: 24) do |r|
        r.center("Oi", bold: true)
        r.barcode("123")
        r.qr_code("x")
      end
      receipt.apply(esc_pos)
      output = esc_pos.bytes
      expect(hex(output)).to start_with("1DF920311B401B7402")
      expect(hex(output)).to include("1B61011B45011B2D001B351D21004F690A")
      expect(output).to include(bytes("1D6B49 03 313233"))
      expect(output).to include(bytes("1D286B040031413200"))
    end

    it "não emite reset quando init: false" do
      receipt = described_class.new(columns: 24, init: false) { |r| r.line("Oi") }
      receipt.apply(esc_pos)
      expect(hex(esc_pos.bytes)).to start_with("1B61001B45001B2D001B351D21004F690A")
    end

    it "aplica recibo no ESC/Bema (tamanho 2x, sem reverso)" do
      receipt = described_class.new(columns: 48) do |r|
        r.title("PADARIA DA JU", size: :double)
        r.cut(feed: 2)
      end
      receipt.apply(esc_bema)
      output = esc_bema.bytes
      expect(hex(output)).to start_with("1DF920301B401B7402")
      expect(hex(output)).to include("1B61011B451B2D001B351B2130")
      expect(output).to include("PADARIA DA JU\n".b)
      expect(hex(output)).to end_with("0A0A1B77")
    end

    it "levanta UnsupportedError para modo reverso no ESC/Bema" do
      receipt = described_class.new(columns: 24) { |r| r.text("x", reverse: true) }
      expect { receipt.apply(esc_bema) }.to raise_error(Bematech::Printer::UnsupportedError, /reverso/)
    end

    it "desliga o modo reverso antes da linha seguinte no ESC/POS" do
      receipt = described_class.new(columns: 24, init: false) do |r|
        r.text("A", reverse: true)
        r.text("B")
      end
      receipt.apply(esc_pos)
      expect(hex(esc_pos.bytes)).to include("1D4201")
      expect(hex(esc_pos.bytes)).to include("1D4200")
      expect(hex(esc_pos.bytes).index("1D4200")).to be > hex(esc_pos.bytes).index("1D4201")
    end

    it "levanta erro para operação desconhecida" do
      receipt = described_class.new
      receipt.ops << { type: :voar }
      expect { receipt.apply(esc_pos) }.to raise_error(Bematech::Printer::Error, /desconhecida/)
    end
  end

  describe "recibo de demonstração" do
    it "renderiza em 48 e 32 colunas, ESC/POS e ESC/Bema" do
      demo48 = Bematech::Printer::Demo.receipt(columns: 48)
      expect(text_lines(demo48)).to include("PADARIA DA JU", "PEDIDO Nº 1042")
      expect(text_lines(demo48).find { |line| line.start_with?("TOTAL") }).to eq("TOTAL".ljust(24 - 8) + "R$ 42,85")

      esc_pos = Bematech::Printer::Protocol::EscPos.new(columns: 48)
      demo48.apply(esc_pos)
      expect(esc_pos.bytesize).to be > 1000

      demo32 = Bematech::Printer::Demo.receipt(columns: 32)
      expect(demo32.ops.select { |op| op[:type] == :text }.map { |op| op[:content].length }.max).to be <= 32
      b = Bematech::Printer::Protocol::EscPos.new(columns: 32, max_dots: 384, capabilities: { qr: true, raster_image: true })
      demo32.apply(b)
      expect(b.bytesize).to be > 800

      esc_bema = Bematech::Printer::Protocol::EscBema.new(columns: 48, capabilities: { qr: true })
      demo48.apply(esc_bema)
      expect(esc_bema.bytesize).to be > 800
    end
  end
end
