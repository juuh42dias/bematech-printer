# frozen_string_literal: true

RSpec.describe Bematech::Printer::Protocol::EscBema do
  subject(:builder) { described_class.new(code_page: :cp850) }

  describe "#reset" do
    it "troca temporariamente para ESC/Bema, inicializa e seleciona a página de código" do
      expect(hex(builder.reset.bytes)).to eq("1DF92030 1B40 1B7402")
    end

    it "não envia troca de modo quando switch_mode é falso" do
      b = described_class.new(switch_mode: false, code_page: :utf8)
      expect(hex(b.reset.bytes)).to eq("1B40 1B7408")
    end
  end

  describe "#text / #line" do
    it "codifica em CP850 por padrão" do
      builder.line("Ação")
      expect(hex(builder.bytes)).to eq("41 87 C6 6F 0A")
    end

    it "emite UTF-8 literal quando a página é utf8" do
      builder.code_page = :utf8
      builder.text("Ação")
      expect(builder.bytes).to eq("\x1B\x74\x08".b + "Ação".b)
    end
  end

  describe "estilos" do
    it "alinha, destaca, sublinha e usa itálico" do
      builder.align(:left).align(:center).align(:right)
      builder.bold(true).bold(false)
      builder.underline(true).underline(false)
      builder.italic(true).italic(false)
      expect(hex(builder.bytes)).to eq("1B6100 1B6101 1B6102 1B45 1B46 1B2D01 1B2D00 1B34 1B35")
    end

    it "não suporta modo reverso nem invertido" do
      expect { builder.reverse(true) }.to raise_error(Bematech::Printer::UnsupportedError, /reverso/)
      expect { builder.upside_down(true) }.to raise_error(Bematech::Printer::UnsupportedError, /invertido/)
    end

    it "suporta tamanho 1x ou 2x via ESC ! n" do
      builder.text_size(1, 1).text_size(2, 2).text_size(2, 1).text_size(1, 2)
      expect(hex(builder.bytes)).to eq("1B2100 1B2130 1B2120 1B2110")
    end

    it "rejeita tamanho maior que 2x" do
      expect { builder.text_size(3, 1) }.to raise_error(Bematech::Printer::UnsupportedError, /2x/)
    end

    it "seleciona fonte A/B e condensado" do
      builder.font(:a).font(:b).condensed(true).condensed(false)
      expect(hex(builder.bytes)).to eq("1B48 0F 0F 1B48")
    end

    it "altera espaçamento entre linhas" do
      builder.line_spacing(36).line_spacing(nil)
      expect(hex(builder.bytes)).to eq("1B3324 1B32")
    end
  end

  describe "página de código" do
    it "emite ESC t com o código ESC/Bema" do
      builder.code_page = :cp860
      expect(hex(builder.bytes)).to eq("1B7404")
      builder.code_page = :cp437
      expect(hex(builder.bytes)).to eq("1B7404 1B7403")
    end
  end

  describe "papel, gaveta e bipe" do
    it "corta papel com ESC w (total) e ESC m (parcial)" do
      expect(hex(described_class.new.cut.bytes)).to eq("1B77")
      expect(hex(described_class.new.cut(partial: true, feed: 2).bytes)).to eq("0A0A 1B6D")
    end

    it "aciona a gaveta 1 (ESC v n) e a gaveta 2 (ESC 80h n)" do
      expect(hex(described_class.new.drawer_kick(pin: 1, on_time: 100).bytes)).to eq("1B7664")
      expect(hex(described_class.new.drawer_kick(pin: 2, on_time: 200).bytes)).to eq("1B80C8")
    end

    it "valida o tempo de acionamento da gaveta" do
      expect { builder.drawer_kick(pin: 1, on_time: 20) }.to raise_error(Bematech::Printer::ValidationError, /50 e 250/)
      expect { builder.drawer_kick(pin: 3, on_time: 100) }.to raise_error(Bematech::Printer::ValidationError, /pin/)
    end

    it "emite bipe com duração em milissegundos (little endian)" do
      builder.beep(count: 2, duration: 300)
      expect(hex(builder.bytes)).to eq("1B28410400012C0101 " * 2)
    end
  end

  describe "#barcode" do
    it "usa a mesma codificação GS k do ESC/POS, com largura 2..4" do
      builder.barcode("ABC123")
      expect(hex(builder.bytes)).to eq("1D6850 1D7703 1D4802 1D6B49 06 414243313233")
    end

    it "rejeita largura fora de 2..4" do
      expect { builder.barcode("123", width: 5) }.to raise_error(Bematech::Printer::ValidationError, /Largura/)
    end
  end

  describe "#qr_code" do
    it "emite GS k Q com nível, módulo, versão, encoding e tamanho little endian" do
      builder.qr_code("ABC")
      expect(hex(builder.bytes)).to eq("1D6B51 01 08 00 02 03 00 414243")
    end

    it "suporta micro QR e diferentes níveis de correção" do
      builder.qr_code("A" * 300, model: :micro, module_size: 5, error_correction: :h, encoding: 1)
      expect(hex(builder.bytes)).to eq("1D6B51 03 0B 00 01 2C 01 " + ("41" * 300))
    end

    it "valida parâmetros" do
      expect { builder.qr_code("x", module_size: 128) }.to raise_error(Bematech::Printer::ValidationError, /module_size/)
      expect { builder.qr_code("x", model: :model1) }.to raise_error(Bematech::Printer::ValidationError, /model2/)
      expect { builder.qr_code("x", encoding: 5) }.to raise_error(Bematech::Printer::ValidationError, /encoding/)
      expect { builder.qr_code("x", error_correction: :x) }.to raise_error(Bematech::Printer::ValidationError, /correção/)
    end

    it "levanta UnsupportedError quando o modelo não suporta QR" do
      b = described_class.new(capabilities: { qr: false })
      expect { b.qr_code("x") }.to raise_error(Bematech::Printer::UnsupportedError, /QR Code/)
    end
  end

  describe "#image" do
    it "não é suportada no modo ESC/Bema" do
      expect { builder.image("P4\n8 1\n\xFF".b) }.to raise_error(Bematech::Printer::UnsupportedError)
    end
  end
end
