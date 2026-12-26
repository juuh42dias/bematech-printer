# frozen_string_literal: true

RSpec.describe Bematech::Printer::CodePage do
  describe ".normalize" do
    it "aceita símbolos, strings e números" do
      expect(described_class.normalize(:cp850)).to eq(:cp850)
      expect(described_class.normalize("CP850")).to eq(:cp850)
      expect(described_class.normalize("850")).to eq(:cp850)
      expect(described_class.normalize("utf-8")).to eq(:utf8)
      expect(described_class.normalize("pc860")).to eq(:cp860)
    end

    it "levanta ValidationError para página desconhecida" do
      expect { described_class.normalize(:latin9) }.to raise_error(Bematech::Printer::ValidationError, /desconhecida/)
    end
  end

  describe ".code_for" do
    it "devolve os códigos ESC t de cada protocolo" do
      expect(described_class.code_for(:cp850, :esc_pos)).to eq(2)
      expect(described_class.code_for(:cp860, :esc_pos)).to eq(3)
      expect(described_class.code_for(:cp437, :esc_pos)).to eq(0)
      expect(described_class.code_for(:cp858, :esc_pos)).to eq(19)
      expect(described_class.code_for(:cp866, :esc_pos)).to eq(17)
      expect(described_class.code_for(:cp864, :esc_pos)).to eq(22)

      expect(described_class.code_for(:cp850, :esc_bema)).to eq(2)
      expect(described_class.code_for(:cp437, :esc_bema)).to eq(3)
      expect(described_class.code_for(:cp860, :esc_bema)).to eq(4)
      expect(described_class.code_for(:cp858, :esc_bema)).to eq(5)
      expect(described_class.code_for(:cp866, :esc_bema)).to eq(6)
      expect(described_class.code_for(:utf8, :esc_bema)).to eq(8)
    end

    it "levanta UnsupportedError para UTF-8 no ESC/POS" do
      expect { described_class.code_for(:utf8, :esc_pos) }.to raise_error(Bematech::Printer::UnsupportedError, /UTF-8|utf8/i)
    end
  end

  describe ".encode" do
    it "codifica acentos em CP850" do
      encoded = described_class.encode("Ação", :cp850)
      expect(encoded.encoding).to eq(Encoding::ASCII_8BIT)
      expect(hex(encoded)).to eq("41 87 C6 6F")
    end

    it "codifica corretamente em CP860 e CP437" do
      expect(described_class.encode("çãé", :cp860)).to eq("çãé".encode("IBM860").b)
      expect(described_class.encode("çé", :cp437)).to eq("çé".encode("IBM437").b)
      expect(described_class.encode("ã", :cp437)).to eq("?".b)
    end

    it "substitui o Euro por 0xD5 na CP858 sem afetar õ (0xE4)" do
      encoded = described_class.encode("€5,00 õ", :cp858)
      expect(hex(encoded)).to eq("D5 35 2C 30 30 20 E4")
    end

    it "mantém UTF-8 quando a página é utf8" do
      encoded = described_class.encode("Ação €", :utf8)
      expect(encoded.encoding).to eq(Encoding::ASCII_8BIT)
      expect(encoded.dup.force_encoding("UTF-8")).to eq("Ação €")
    end

    it "troca caracteres não representáveis por ?" do
      expect(described_class.encode("Pão 🍞", :cp850)).to eq("Pão ?".encode("IBM850").b)
    end
  end
end
