# frozen_string_literal: true

RSpec.describe Bematech::Printer do
  let(:memory) { Bematech::Printer::Transport::Memory.new }

  describe ".new" do
    it "usa padrões para MP-4200 TH em modo ESC/POS com 48 colunas" do
      printer = described_class.new(transport: memory)
      expect(printer.model).to eq(:mp_4200_th)
      expect(printer.mode).to eq(:esc_pos)
      expect(printer.columns).to eq(48)
      expect(printer.code_page).to eq(:cp850)
      expect(printer.transport).to equal(memory)
    end

    it "resolve aliases de modelos (incluindo Elgin/Bematech)" do
      expect(described_class.new(model: "MP-4200 HS", transport: :memory).model).to eq(:mp_4200_th)
      expect(described_class.new(model: "mp4200th", transport: :memory).model).to eq(:mp_4200_th)
      expect(described_class.new(model: :i9, transport: :memory).model).to eq(:elgin_esc_pos)
      expect(described_class.new(model: "MP-5100 TH", transport: :memory).model).to eq(:elgin_esc_pos)
      expect(described_class.new(model: :esc_bema_generic, transport: :memory).mode).to eq(:esc_bema)
    end

    it "aceita colunas e página de código personalizadas" do
      printer = described_class.new(model: :esc_pos_58mm, transport: :memory, columns: 42, code_page: "cp860")
      expect(printer.columns).to eq(42)
      expect(printer.code_page).to eq(:cp860)
    end

    it "rejeita modelo desconhecido" do
      expect { described_class.new(model: :mp_9999, transport: :memory) }
        .to raise_error(Bematech::Printer::ValidationError, /Modelo desconhecido/)
    end

    it "rejeita modo não suportado pelo modelo" do
      expect { described_class.new(model: :elgin_esc_pos, mode: :esc_bema, transport: :memory) }
        .to raise_error(Bematech::Printer::ValidationError, /não suportado/)
      expect { described_class.new(model: :esc_bema_generic, mode: :esc_pos, transport: :memory) }
        .to raise_error(Bematech::Printer::ValidationError, /não suportado/)
    end

    it "aceita protocol: como sinônimo de mode:" do
      printer = described_class.new(model: :mp_4200_th, protocol: :esc_bema, transport: :memory)
      expect(printer.mode).to eq(:esc_bema)
    end

    it "aceita colunas inválidas?" do
      expect { described_class.new(transport: :memory, columns: 0) }
        .to raise_error(Bematech::Printer::ValidationError, /columns/)
    end

    it "resolve as formas de transporte" do
      expect(described_class.new(transport: :memory).transport).to be_a(Bematech::Printer::Transport::Memory)
      expect(described_class.new(transport: { type: :tcp, host: "10.0.0.5", port: 9200 }).transport)
        .to have_attributes(host: "10.0.0.5", port: 9200)
      expect(described_class.new(host: "10.0.0.5", port: 9101).transport).to have_attributes(port: 9101)
      expect(described_class.new(transport: :serial, path: "/dev/ttyUSB0", baud: 115_200).transport)
        .to have_attributes(path: "/dev/ttyUSB0", baud: 115_200)

      Dir.mktmpdir do |dir|
        printer = described_class.new(path: File.join(dir, "saida.bin"))
        expect(printer.transport).to be_a(Bematech::Printer::Transport::Spool)
      end
    end

    it "exige transporte quando nenhum é informado" do
      expect { described_class.new }.to raise_error(Bematech::Printer::ValidationError, /Informe o transporte/)
      expect { described_class.new(transport: :foo) }.to raise_error(Bematech::Printer::ValidationError, /desconhecido/)
    end

    it "permite sobrescrever capacidades do modelo (ex.: QR em MP-4000 TH)" do
      printer = described_class.new(model: :mp_4000_th, transport: :memory)
      expect { printer.render { |b| b.qr_code("x") } }.to raise_error(Bematech::Printer::UnsupportedError)

      custom = described_class.new(model: :mp_4000_th, transport: :memory, features: { qr: true })
      expect(custom.render { |b| b.qr_code("x") }).to include(bytes("1D286B"))
    end
  end

  describe ".models" do
    it "lista os perfis disponíveis" do
      models = described_class.models
      keys = models.map { |m| m[:key] }
      expect(keys).to include(:mp_4200_th, :mp_4000_th, :elgin_esc_pos, :esc_pos_58mm, :esc_bema_generic)
      expect(models.find { |m| m[:key] == :esc_pos_58mm }).to include(columns: 32, max_dots: 384)
    end
  end

  describe "#builder e #render" do
    it "cria ESC/POS ou ESC/Bema conforme o modo" do
      expect(described_class.new(transport: :memory).builder).to be_a(Bematech::Printer::Protocol::EscPos)
      expect(described_class.new(mode: :esc_bema, transport: :memory).builder).to be_a(Bematech::Printer::Protocol::EscBema)
    end

    it "renderiza sem reset implícito" do
      printer = described_class.new(transport: :memory)
      expect(printer.render { |b| b.line("Oi") }).to eq("Oi\n".b)
      expect(printer.render).to eq("".b)
    end

    it "inclui troca de modo no reset apenas quando o modelo suporta" do
      dual = described_class.new(model: :mp_4200_th, mode: :esc_bema, transport: :memory)
      expect(hex(dual.render { |b| b.reset })).to eq("1DF920301B401B7402")

      no_switch = described_class.new(model: :mp_4200_th, transport: :memory, switch_mode: false)
      expect(hex(no_switch.render { |b| b.reset })).to eq("1B401B7402")

      elgin = described_class.new(model: :elgin_esc_pos, transport: :memory)
      expect(hex(elgin.render { |b| b.reset })).to eq("1B401B7402")
    end

    it "codifica textos na página de código configurada" do
      printer = described_class.new(transport: :memory, code_page: :cp860, switch_mode: false)
      bytes = printer.render { |b| b.reset.line("çã") }
      expect(hex(bytes)).to eq("1B401B7403" + hex("çã\n".encode("IBM860").b))
    end
  end

  describe "#print" do
    it "envia o resultado de um bloco" do
      printer = described_class.new(transport: memory)
      written = printer.print do |b|
        b.reset
        b.line("Oi")
      end
      expect(written).to eq(memory.output.bytesize)
      expect(hex(memory.output)).to eq("1DF920311B401B7402" + hex("Oi\n"))
    end

    it "envia bytes crus" do
      printer = described_class.new(transport: memory)
      expect(printer.print(bytes("1B 40 41 0A"))).to eq(4)
      expect(hex(memory.output)).to eq("1B40410A")
    end

    it "envia um Receipt" do
      printer = described_class.new(transport: memory)
      receipt = printer.receipt(init: false) { |r| r.line("Oi") }
      written = printer.print(receipt)
      expect(written).to eq(memory.output.bytesize)
      expect(memory.output).to include("Oi\n")
    end

    it "rejeita payload inválido" do
      printer = described_class.new(transport: memory)
      expect { printer.print(123) }.to raise_error(Bematech::Printer::ValidationError, /Informe bytes/)
    end
  end

  describe "#receipt e #print_receipt" do
    it "monta recibo com as colunas da impressora" do
      printer = described_class.new(model: :esc_pos_58mm, transport: memory)
      receipt = printer.receipt { |r| r.separator }
      expect(receipt.ops.first[:content].length).to eq(32)
    end

    it "monta e imprime o recibo em um bloco" do
      printer = described_class.new(transport: memory)
      written = printer.print_receipt(init: false) do |r|
        r.line("Oi")
        r.cut(feed: 0)
      end
      expect(memory.output).to include("Oi\n".b)
      expect(hex(memory.output)).to end_with("1D5600")
      expect(written).to eq(memory.output.bytesize)
    end

    it "aceita um Receipt já montado" do
      printer = described_class.new(transport: memory)
      receipt = Bematech::Printer::Receipt.new(columns: 48, init: false) { |r| r.line("Pronto") }
      printer.print_receipt(receipt)
      expect(memory.output).to include("Pronto\n")
    end

    it "rejeita argumento que não é Receipt" do
      printer = described_class.new(transport: memory)
      expect { printer.print_receipt("texto") }.to raise_error(Bematech::Printer::ValidationError, /Receipt/)
    end
  end

  describe "#status" do
    it "envia GS F8 31 e interpreta os 5 bytes de resposta" do
      printer = described_class.new(model: :mp_4200_th, transport: memory)
      memory.stub_read(bytes("10 91 00 40 12"))
      status = printer.status(timeout: 0.1)

      expect(hex(memory.output)).to eq("1DF831")
      expect(status.online?).to be(true)
      expect(status.command_set).to eq(:esc_pos)
      expect(status.firmware).to eq("1.2")
    end

    it "levanta TimeoutError quando a impressora não responde" do
      printer = described_class.new(transport: memory)
      expect { printer.status(timeout: 0.05) }.to raise_error(Bematech::Printer::TimeoutError, /Timeout/)
    end
  end

  describe "#close e #inspect" do
    it "fecha o transporte e descreve o objeto" do
      printer = described_class.new(model: :mp_4200_th, transport: memory)
      expect(printer.inspect).to include("model=mp_4200_th", "mode=esc_pos", "columns=48", "Memory")
      printer.close
      expect(printer.connected?).to be(false)
    end
  end
end
