# frozen_string_literal: true

require "stringio"

RSpec.describe Bematech::Printer::CLI do
  def run_cli(*argv)
    out = StringIO.new
    err = StringIO.new
    status = described_class.run(argv, out: out, err: err)
    [status, out.string, err.string]
  end

  describe ".run" do
    it "mostra ajuda e versão" do
      status, out, = run_cli("--help")
      expect(status).to eq(0)
      expect(out).to include("bematech-printer", "demo", "fiscal-capture")

      status, out, = run_cli("--version")
      expect(status).to eq(0)
      expect(out).to eq("bematech-printer #{Bematech::Printer::VERSION}\n")
    end

    it "lista modelos" do
      status, out, = run_cli("models")
      expect(status).to eq(0)
      expect(out).to include("mp_4200_th", "elgin_esc_pos", "esc_pos_58mm", "esc_bema_generic")
    end

    it "gera recibo de demonstração em arquivo" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "demo.bin")
        status, out, err = run_cli("demo", "--out", path, "--mode", "esc_bema", "--model", "mp_4200_th")
        expect(status).to eq(0), err
        expect(out).to include("Recibo gravado em #{path}")

        bytes = File.binread(path)
        expect(bytes).to include("PADARIA DA JU".b)
        # Reset do ESC/Bema: troca de modo + ESC @ + ESC t 2
        expect(bytes).to start_with(bytes("1DF92030 1B40 1B7402"))

        printer = Bematech::Printer.new(model: :mp_4200_th, mode: :esc_bema, transport: :memory)
        expected = printer.render { |b| Bematech::Printer::Demo.receipt(columns: 48).apply(b) }
        expect(bytes).to eq(expected)
      end
    end

    it "gera recibo de demonstração em 32 colunas para impressora de 58 mm" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "demo58.bin")
        status, _out, err = run_cli("demo", "--out", path, "--model", "esc_pos_58mm")
        expect(status).to eq(0), err

        printer = Bematech::Printer.new(model: :esc_pos_58mm, transport: :memory)
        expected = printer.render { |b| Bematech::Printer::Demo.receipt(columns: 32).apply(b) }
        expect(File.binread(path)).to eq(expected)
      end
    end

    it "envia demo para spool" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "spool.bin")
        status, out, err = run_cli("demo", "--spool", path)
        expect(status).to eq(0), err
        expect(out).to include("Recibo de demonstração enviado")
        expect(File.binread(path)).to include("PADARIA DA JU".b)
      end
    end

    it "imprime texto com --spool e corte opcional" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "texto.bin")
        status, out, err = run_cli("text", "Olá", "Mundo", "--spool", path, "--cut", "--no-switch-mode")
        expect(status).to eq(0), err
        expect(out).to include("bytes enviados")

        data = File.binread(path)
        expect(hex(data)).to start_with("1B401B7402")
        expect(data).to include("Olá\nMundo\n".encode("IBM850").b)
        expect(hex(data)).to end_with("0A0A" + "1D5600")
      end
    end

    it "envia bytes crus em hexadecimal" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "raw.bin")
        status, _out, err = run_cli("raw", "0x1B, 0x40 41\t0A", "--spool", path)
        expect(status).to eq(0), err
        expect(hex(File.binread(path))).to eq("1B40410A")
      end
    end

    it "valida argumentos de raw e text" do
      status, _out, err = run_cli("raw", "1B4", "--spool", "/tmp/x")
      expect(status).to eq(1)
      expect(err).to include("quantidade ímpar")

      status, _out, err = run_cli("raw", "ZZ", "--spool", "/tmp/x")
      expect(status).to eq(1)
      expect(err).to include("Hex inválido")

      status, _out, err = run_cli("text")
      expect(status).to eq(1)
      expect(err).to eq("") # mostra o banner de uso na saída padrão
    end

    it "retorna erro para comando desconhecido" do
      status, _out, err = run_cli("voar")
      expect(status).to eq(1)
      expect(err).to include("Comando desconhecido: voar")
    end

    it "consulta status via spool (transporte sem leitura) retorna erro tratado" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "spool.bin")
        status, _out, err = run_cli("status", "--spool", path)
        expect(status).to eq(1)
        expect(err).to include("não suporta leitura")
      end
    end
  end

  describe ".parse_target" do
    it "interpreta alvos TCP" do
      expect(described_class.parse_target("192.168.0.50:9100")).to eq(type: :tcp, host: "192.168.0.50", port: 9100)
      expect(described_class.parse_target("192.168.0.50")).to eq(type: :tcp, host: "192.168.0.50", port: 9100)
      expect(described_class.parse_target("tcp://pdv.local:9200")).to eq(type: :tcp, host: "pdv.local", port: 9200)
    end

    it "interpreta alvos seriais" do
      expect(described_class.parse_target("/dev/ttyUSB0")).to eq(type: :serial, path: "/dev/ttyUSB0", baud: 9600)
      expect(described_class.parse_target("COM3")).to eq(type: :serial, path: "COM3", baud: 9600)
      expect(described_class.parse_target("serial:///dev/ttyUSB0?baud=115200&parity=even&stop_bits=2&data_bits=7&flow_control=rts_cts"))
        .to eq(type: :serial, path: "/dev/ttyUSB0", baud: 115_200, parity: :even, stop_bits: 2, data_bits: 7,
               flow_control: :rts_cts)
    end

    it "interpreta spool e arquivo" do
      expect(described_class.parse_target("spool:///tmp/saida.bin")).to eq(type: :spool, path: "/tmp/saida.bin")
      expect(described_class.parse_target("file:///tmp/saida.bin")).to eq(type: :spool, path: "/tmp/saida.bin")
    end

    it "rejeita host vazio" do
      expect { described_class.parse_target("tcp://") }.to raise_error(Bematech::Printer::ValidationError)
    end
  end

  describe ".run_agent" do
    def run_agent(*argv)
      out = StringIO.new
      err = StringIO.new
      status = described_class.run_agent(argv, out: out, err: err)
      [status, out.string, err.string]
    end

    it "mostra ajuda e versão" do
      status, out, = run_agent("--help")
      expect(status).to eq(0)
      expect(out).to include("--printer NAME=TARGET", "--allow-origin", "--token")

      status, out, = run_agent("--version")
      expect(status).to eq(0)
      expect(out).to eq("bematech-print-agent #{Bematech::Printer::VERSION}\n")
    end

    it "exige ao menos uma impressora e valida NAME=TARGET" do
      status, _out, err = run_agent("--port", "9199")
      expect(status).to eq(1)
      expect(err).to include("Informe ao menos uma impressora")

      status, _out, err = run_agent("--printer", "semIgual")
      expect(status).to eq(1)
      expect(err).to include("NAME=TARGET")
    end
  end
end
