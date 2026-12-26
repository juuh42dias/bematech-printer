# frozen_string_literal: true

RSpec.describe Bematech::Printer::Protocol::EscPos do
  subject(:builder) { described_class.new(code_page: :cp850) }

  describe "#reset" do
    it "troca temporariamente para ESC/POS, inicializa e seleciona a página de código" do
      expect(hex(builder.reset.bytes)).to eq("1DF92031 1B40 1B7402")
    end

    it "não envia troca de modo quando switch_mode é falso" do
      b = described_class.new(switch_mode: false, code_page: :cp860)
      expect(hex(b.reset.bytes)).to eq("1B40 1B7403")
    end
  end

  describe "#text / #line" do
    it "codifica o texto na página atual e adiciona LF em #line" do
      builder.text("Ação").line
      expect(hex(builder.bytes)).to eq("41 87 C6 6F 0A")
    end

    it "permite linha vazia" do
      builder.line
      expect(hex(builder.bytes)).to eq("0A")
    end
  end

  describe "estilos" do
    it "alinha à esquerda, centro e direita" do
      builder.align(:left).align(:center).align(:right)
      expect(hex(builder.bytes)).to eq("1B6100 1B6101 1B6102")
    end

    it "levanta erro para alinhamento inválido" do
      expect { builder.align(:justify) }.to raise_error(Bematech::Printer::ValidationError, /Alinhamento inválido/)
    end

    it "liga/desliga negrito, sublinhado, itálico, reverso e invertido" do
      builder.bold(true).bold(false)
      builder.underline(true).underline(false)
      builder.italic(true).italic(false)
      builder.reverse(true).reverse(false)
      builder.upside_down(true).upside_down(false)
      expect(hex(builder.bytes)).to eq(
        "1B4501 1B4500 1B2D01 1B2D00 1B34 1B35 1D4201 1D4200 1B7B01 1B7B00"
      )
    end

    it "seleciona tamanho de 1 a 8" do
      builder.text_size(1, 1).text_size(2, 3).text_size(8, 8)
      expect(hex(builder.bytes)).to eq("1D2100 1D2112 1D2177")
    end

    it "valida o tamanho" do
      expect { builder.text_size(0, 1) }.to raise_error(Bematech::Printer::ValidationError, /entre 1 e 8/)
      expect { builder.text_size(9, 1) }.to raise_error(Bematech::Printer::ValidationError, /entre 1 e 8/)
      expect { builder.text_size(1, 0) }.to raise_error(Bematech::Printer::ValidationError, /entre 1 e 8/)
    end

    it "seleciona fonte A/B e condensado" do
      builder.font(:a).font(:b).condensed(true).condensed(false)
      expect(hex(builder.bytes)).to eq("1B4D00 1B4D01 0F 12")
      expect { builder.font(:c) }.to raise_error(Bematech::Printer::ValidationError, /Fonte inválida/)
    end

    it "altera espaçamento entre linhas" do
      builder.line_spacing(40).line_spacing(nil)
      expect(hex(builder.bytes)).to eq("1B3328 1B32")
    end
  end

  describe "página de código" do
    it "emite ESC t e passa a codificar o texto na nova página" do
      builder.code_page = :cp860
      builder.text("ç")
      expect(hex(builder.bytes)).to eq("1B7403 87")
      expect(builder.code_page).to eq(:cp860)
    end

    it "rejeita UTF-8 no ESC/POS" do
      expect { builder.code_page = :utf8 }.to raise_error(Bematech::Printer::UnsupportedError)
    end
  end

  describe "papel, gaveta e bipe" do
    it "avança linhas" do
      builder.feed(3)
      expect(hex(builder.bytes)).to eq("0A0A0A")
    end

    it "corta papel (total/parcial) com avanço opcional" do
      expect(hex(described_class.new.cut.bytes)).to eq("1D5600")
      expect(hex(described_class.new.cut(partial: true, feed: 2).bytes)).to eq("0A0A 1D5601")
    end

    it "aciona a gaveta nos pinos 1 e 2" do
      expect(hex(described_class.new.drawer_kick(pin: 1, on_time: 100, off_time: 100).bytes)).to eq("1B70003232")
      expect(hex(described_class.new.drawer_kick(pin: 2, on_time: 200, off_time: 400).bytes)).to eq("1B700164C8")
      expect { builder.drawer_kick(pin: 3) }.to raise_error(Bematech::Printer::ValidationError, /pin/)
    end

    it "emite bipe" do
      expect(hex(builder.beep(count: 2, duration: 150, interval: 100).bytes)).to eq("1B284105006164020201")
    end
  end

  describe "#barcode" do
    it "imprime CODE128 com altura, largura, HRI e dados" do
      builder.barcode("ABC123")
      expect(hex(builder.bytes)).to eq("1D6850 1D7703 1D4802 1D6B49 06 414243313233")
    end

    it "imprime EAN-13 com 13 dígitos" do
      builder.barcode("1234567890128", symbology: :ean13, height: 70, width: 2, hri: :none)
      expect(hex(builder.bytes)).to eq("1D6846 1D7702 1D4800 1D6B43 0D 31323334353637383930313238")
    end

    it "aceita aliases de simbologia" do
      builder.barcode("1234567890128", symbology: "EAN-13")
      expect(hex(builder.bytes)).to include("1D6B430D")
    end

    it "valida dados e opções" do
      expect { builder.barcode("123", symbology: :ean13) }.to raise_error(Bematech::Printer::ValidationError, /EAN-13/)
      expect { builder.barcode("12345678", symbology: :ean13) }.to raise_error(Bematech::Printer::ValidationError, /EAN-13/)
      expect { builder.barcode("12345", symbology: :itf) }.to raise_error(Bematech::Printer::ValidationError, /par/)
      expect { builder.barcode("abc", symbology: :code39) }.to raise_error(Bematech::Printer::ValidationError, /CODE 39/)
      expect { builder.barcode("", symbology: :code128) }.to raise_error(Bematech::Printer::ValidationError, /vazios/)
      expect { builder.barcode("123", symbology: :pdf417) }.to raise_error(Bematech::Printer::ValidationError, /desconhecida/)
      expect { builder.barcode("123", hri: :top) }.to raise_error(Bematech::Printer::ValidationError, /HRI/)
      expect { builder.barcode("123", width: 7) }.to raise_error(Bematech::Printer::ValidationError, /Largura/)
      expect { builder.barcode("123", height: 0) }.to raise_error(Bematech::Printer::ValidationError, /Altura/)
    end

    it "garante limite de 255 bytes" do
      expect { builder.barcode("A" * 256, symbology: :code128) }.to raise_error(Bematech::Printer::ValidationError, /255 bytes/)
    end
  end

  describe "#qr_code" do
    it "gera a sequência GS ( k para QR Code Model 2, módulo 4, correção M" do
      builder.qr_code("https://x")
      expect(hex(builder.bytes)).to eq(
        "1D286B040031413200 " \
        "1D286B0300314304 " \
        "1D286B0300314531 " \
        "1D286B0C00315030 68747470733A2F2F78 " \
        "1D286B0300315130"
      )
    end

    it "aceita modelo, tamanho e correção diferentes" do
      builder.qr_code("ABC", model: :micro, module_size: 6, error_correction: :h)
      expect(hex(builder.bytes)).to start_with("1D286B0400314133001D286B03003143061D286B03003145331D286B0600315030414243")
    end

    it "valida parâmetros" do
      expect { builder.qr_code("x", module_size: 17) }.to raise_error(Bematech::Printer::ValidationError, /module_size/)
      expect { builder.qr_code("x", error_correction: :z) }.to raise_error(Bematech::Printer::ValidationError, /correção/)
      expect { builder.qr_code("x", model: :foo) }.to raise_error(Bematech::Printer::ValidationError, /Modelo/)
    end

    it "levanta UnsupportedError quando o perfil não suporta QR" do
      b = described_class.new(capabilities: { qr: false })
      expect { b.qr_code("x") }.to raise_error(Bematech::Printer::UnsupportedError, /QR Code/)
    end
  end

  describe "#image" do
    it "imprime raster 8x2 (GS v 0) e avança linha" do
      pbm = "P4\n8 2\n".b + "\xFF\x00".b
      builder.image(pbm)
      expect(hex(builder.bytes)).to eq("1D763000 0100 0200 FF00 0A")
    end

    it "levanta UnsupportedError quando raster não é suportado" do
      b = described_class.new(capabilities: { raster_image: false })
      expect { b.image("P4\n8 1\n\xFF".b) }.to raise_error(Bematech::Printer::UnsupportedError)
    end
  end

  describe "#supports?" do
    it "reflete o protocolo e as capacidades do modelo" do
      expect(builder.supports?(:reverse)).to be(true)
      expect(builder.supports?(:qr)).to be(true)
      expect(described_class.new(capabilities: { qr: false }).supports?(:qr)).to be(false)
    end
  end
end
