# frozen_string_literal: true

require "time"

RSpec.describe Bematech::Printer::Fiscal do
  let(:transport) { Bematech::Printer::Transport::Memory.new }
  subject(:fiscal) { described_class.new(transport: transport, timeout: 0.5, poll_interval: 0) }

  # ---- helpers de teste -------------------------------------------------------

  def result_packet(seq:, command:, ext: 0, category: 0, ret: "\x00\x00\x00\x00".b, data: "", checksum: nil)
    payload = data.to_s.b
    body = [seq, command, ext, category].pack("C4") + ret.to_s.b + [payload.bytesize & 0xFF, (payload.bytesize >> 8) & 0xFF].pack("C2") + payload
    chk = checksum.nil? ? (body.bytes.sum & 0xFF) : checksum
    [0x01].pack("C") + body + [chk & 0xFF].pack("C")
  end

  def stub_ok(command, data: "", ext: 0, category: 0, ret: "\x00\x00\x00\x00".b, seq: nil, checksum: nil)
    code = command.is_a?(Symbol) ? described_class::COMMANDS.fetch(command) : command
    packet = result_packet(seq: seq.nil? ? fiscal.sequence : seq, command: code, ext: ext,
                           category: category, ret: ret, data: data, checksum: checksum)
    transport.stub_read("\x06".b + packet)
  end

  # Retorna os pacotes de comando (exclui os ENQ de polling de 2 bytes).
  def command_packets
    transport.chunks.reject { |chunk| chunk.bytesize == 2 && chunk.getbyte(0) == 0x05 }
  end

  def poll_packets
    transport.chunks.select { |chunk| chunk.bytesize == 2 && chunk.getbyte(0) == 0x05 }
  end

  def last_command_packet
    command_packets.last
  end

  def last_command_code
    last_command_packet.getbyte(2)
  end

  def last_command_ext
    last_command_packet.getbyte(3)
  end

  def last_command_params
    packet = last_command_packet
    length = packet.getbyte(4) | (packet.getbyte(5) << 8)
    packet.byteslice(6, length).dup.force_encoding("Windows-1252").encode("UTF-8")
  end

  def expect_command(symbol, expected_params, data: "")
    stub_ok(symbol, data: data)
    yield
    expect(last_command_code).to eq(described_class::COMMANDS.fetch(symbol))
    expect(last_command_params).to eq(expected_params)
  end

  # ---- construção de pacotes -------------------------------------------------

  describe "#build_packet" do
    it "monta SOH + SEQ + CMD + EXT + TBC(L/H) + BCD + CHK" do
      packet = fiscal.build_packet(:read_x, "0|", sequence: 0)
      # 01 | 00 14 00 02 00 | 30 7C | C2
      expect(hex(packet)).to eq("01 00 14 00 02 00 307C C2")
    end

    it "incrementa a sequência a cada pacote e dá a volta em 255" do
      p0 = fiscal.build_packet(:read_x, "0|")
      p1 = fiscal.build_packet(:read_x, "0|")
      expect(p0.getbyte(1)).to eq(0)
      expect(p1.getbyte(1)).to eq(1)
      expect(fiscal.sequence).to eq(2)

      wrap = described_class.new(transport: transport, sequence: 255)
      expect(wrap.build_packet(:read_x, "0|").getbyte(1)).to eq(255)
      expect(wrap.build_packet(:read_x, "0|").getbyte(1)).to eq(0)
    end

    it "aceita comando numérico e comando de fabricante (CMD 0xFF + EXT)" do
      packet = fiscal.build_packet(0xFF, "abc", ext: 15, sequence: 7)
      expect(packet.getbyte(2)).to eq(0xFF)
      expect(packet.getbyte(3)).to eq(15)

      expect { fiscal.build_packet(:read_x, "0|", ext: 2) }
        .to raise_error(Bematech::Printer::ValidationError, /EXT só pode/)
      expect { fiscal.build_packet(0xFF, "abc", ext: 300) }
        .to raise_error(Bematech::Printer::ValidationError, /EXT deve/)
    end

    it "codifica parâmetros em Windows-1252 e calcula checksum sobre os bytes" do
      packet = fiscal.build_packet(:open_receipt, "12345678909|João|Rua A|", sequence: 0)
      expect(packet).to include("\x4A\x6F\xE3\x6F".b) # João em CP1252
      length = packet.getbyte(4) | (packet.getbyte(5) << 8)
      body = packet.byteslice(1, 5 + length)
      expect(packet.getbyte(6 + length)).to eq(body.bytes.sum & 0xFF)
    end

    it "valida comando desconhecido e buffer maior que 1024 bytes" do
      expect { fiscal.build_packet(:voar) }.to raise_error(Bematech::Printer::ValidationError, /desconhecido/)
      expect { fiscal.build_packet(:read_x, "x" * 1025) }
        .to raise_error(Bematech::Printer::ValidationError, /1024 bytes/)
    end
  end

  # ---- fluxo de comunicação --------------------------------------------------

  describe "#execute" do
    it "envia o comando, recebe ACK, faz ENQ de status e lê o resultado" do
      stub_ok(:read_x)
      response = fiscal.read_x

      expect(response).to be_success
      expect(response).to eq(response)
      expect(response.category).to eq(0)
      expect(response.data).to eq("")
      expect(response.command).to eq(0x14)
      expect(fiscal.last_response).to equal(response)

      expect(command_packets.size).to eq(1)
      expect(hex(command_packets.first)).to eq("01 00 14 00 02 00 307C C2")
      expect(hex(poll_packets.first)).to eq("0500")
    end

    it "incrementa a sequência entre comandos" do
      stub_ok(:read_x)
      fiscal.read_x
      stub_ok(:capture, data: "a|b|")
      expect(fiscal.capture(group: 1, index: 0)).to eq("a|b|")

      expect(command_packets.map { |p| p.getbyte(1) }).to eq([0, 1])
      expect(command_packets[1].getbyte(2)).to eq(0x1A)
    end

    it "reenvia o pacote quando a impressora responde WAK antes do ACK" do
      transport.stub_read("\x11\x00\x00\x00\x00\x00".b)
      stub_ok(:read_x)
      expect(fiscal.read_x).to be_success

      expect(command_packets.size).to eq(2)
      expect(command_packets[0]).to eq(command_packets[1])
    end

    it "repete o ENQ enquanto a impressora responde WAK durante o processamento" do
      transport.stub_read("\x06".b + "\x11\x00\x00\x00\x00\x00".b + result_packet(seq: 0, command: 0x14))
      expect(fiscal.read_x).to be_success
      expect(poll_packets.size).to eq(2)
    end

    it "levanta FiscalError quando a impressora responde NAK ao comando" do
      transport.stub_read("\x15\x01\x00\x00\x00\x00".b)
      expect { fiscal.read_x }.to raise_error(Bematech::Printer::FiscalError) do |error|
        expect(error.category).to eq(1)
        expect(error.reason).to eq(0)
        expect(error.command).to eq(0x14)
        expect(error.message).to include("Comando inválido")
        expect(error.message).to include("read_x")
      end
    end

    it "levanta FiscalError quando a impressora responde NAK ao ENQ" do
      transport.stub_read("\x06".b + "\x15\x02\x03\x00\x00\x00".b)
      expect { fiscal.read_x }.to raise_error(Bematech::Printer::FiscalError) do |error|
        expect(error.category).to eq(2)
        expect(error.reason).to eq(3)
        expect(error.message).to include("Erro em parâmetro do comando")
        expect(error.message).to include("excesso de parâmetros")
      end
    end

    it "levanta FiscalError com categoria/motivo quando o resultado retorna CAT != 0" do
      stub_ok(:open_receipt, category: 5, ret: "\x01\x00\x00\x00".b)
      expect { fiscal.open_receipt }.to raise_error(Bematech::Printer::FiscalError) do |error|
        expect(error.category).to eq(5)
        expect(error.reason).to eq(1)
        expect(error.ret).to eq("\x01\x00\x00\x00".b)
        expect(error.message).to include("Erro em Cupom Fiscal")
        expect(error.message).to include("existe um Cupom Fiscal aberto")
        expect(error.message).to include("open_receipt")
      end
    end

    it "usa descrição genérica para categoria/motivo sem descrição detalhada" do
      stub_ok(:read_x, category: 16, ret: "\x07\x00\x00\x00".b)
      expect { fiscal.read_x }.to raise_error(Bematech::Printer::FiscalError) do |error|
        expect(error.message).to include("Erro específico do fabricante")
        expect(error.message).to include("motivo 7")
        expect(error.message).not_to include(" - ")
      end
    end

    it "levanta TimeoutError quando a impressora não responde" do
      expect { fiscal.read_x }.to raise_error(Bematech::Printer::TimeoutError, /Timeout aguardando 1 byte/)
    end

    it "levanta TimeoutError quando a impressora dá ACK mas não devolve o resultado" do
      transport.stub_read("\x06".b)
      expect { fiscal.read_x }.to raise_error(Bematech::Printer::TimeoutError, /Timeout aguardando 1 byte/)
    end

    it "levanta ProtocolError para checksum inválido, sequência/comando errados ou resposta inesperada" do
      stub_ok(:read_x, checksum: 0x00)
      expect { fiscal.read_x }.to raise_error(Bematech::Printer::ProtocolError, /Checksum inválido/)

      transport.clear!
      stub_ok(:read_x, seq: 5)
      expect { fiscal.read_x }.to raise_error(Bematech::Printer::ProtocolError, /Sequência/)

      transport.clear!
      transport.stub_read("\x06".b + result_packet(seq: fiscal.sequence, command: 0x01))
      expect { fiscal.read_x }.to raise_error(Bematech::Printer::ProtocolError, /Comando/)

      transport.clear!
      transport.stub_read("\x99".b)
      expect { fiscal.read_x }.to raise_error(Bematech::Printer::ProtocolError, /Resposta inesperada/)
    end

    it "decodifica o BRS de Windows-1252 para UTF-8" do
      stub_ok(:capture, data: "João|1|".encode("Windows-1252").b)
      expect(fiscal.capture(group: 8, index: 0)).to eq("João|1|")
    end

    it "executa comando de fabricante com EXT" do
      stub_ok(0xFF, ext: 15, data: "ok")
      response = fiscal.execute_manufacturer(15, "param")
      expect(response).to be_success
      expect(last_command_code).to eq(0xFF)
      expect(last_command_ext).to eq(15)
      expect(last_command_params).to eq("param")
    end
  end

  describe "#sync" do
    it "lê a sequência processada pela impressora" do
      transport.stub_read("\x16\x07".b)
      expect(fiscal.sync).to eq(7)
      expect(hex(transport.output)).to eq("16")
    end

    it "levanta ProtocolError para resposta inválida" do
      transport.stub_read("\x00\x00".b)
      expect { fiscal.sync }.to raise_error(Bematech::Printer::ProtocolError, /sincronismo/)
    end
  end

  # ---- comandos do cupom fiscal ----------------------------------------------

  describe "comandos do cupom fiscal" do
    it "open_receipt sem consumidor envia campos vazios" do
      expect_command(:open_receipt, "|||") { fiscal.open_receipt }
    end

    it "open_receipt com consumidor" do
      expect_command(:open_receipt, "99999999999999|MARLEI DA SILVA|AVENIDA BRASIL 123|") do
        fiscal.open_receipt(cpf_cnpj: "99999999999999", name: "MARLEI DA SILVA", address: "AVENIDA BRASIL 123")
      end
    end

    it "sell_item reproduz o exemplo do manual (quantidade e preço com 2 casas)" do
      stub_ok(:sell_item)
      fiscal.sell_item(code: "78900012345678", description: "SABAO EM PO", tax_situation: "T1",
                       unit: "UN", quantity: 30.0, quantity_decimals: 2, unit_price: 42.0, price_decimals: 2)
      expect(last_command_code).to eq(0x02)
      expect(last_command_params).to eq("78900012345678|SABAO EM PO|T1|UN|3000|2|4200|2|A")
    end

    it "sell_item usa 0 casas para quantidade inteira e 3 para fracionária" do
      expect_command(:sell_item, "001|Café|T1|UN|2|0|350|2|A") do
        fiscal.sell_item(code: "001", description: "Café", quantity: 2, unit_price: 3.5)
      end
      expect_command(:sell_item, "002|Pão|T1|KG|1500|3|1290|2|A") do
        fiscal.sell_item(code: "002", description: "Pão", tax_situation: "T1", unit: "KG",
                         quantity: 1.5, unit_price: 12.9)
      end
    end

    it "sell_item aceita casas decimais e cálculo personalizados e remove pipes" do
      expect_command(:sell_item, "003|AB|S1|UN|12345|4|123456|3|T") do
        fiscal.sell_item(code: "003", description: "A|B", tax_situation: "S1", unit: "UN",
                         quantity: 1.2345, quantity_decimals: 4, unit_price: 123.456, price_decimals: 3,
                         calculation: "T")
      end
    end

    it "cancel_item, cancel_issued_receipt e cancel_current_receipt" do
      expect_command(:cancel_item, "2|") { fiscal.cancel_item(2) }
      expect_command(:cancel_issued_receipt, "023405|123123123000101") do
        fiscal.cancel_issued_receipt(coo: "023405", cnpj: "123123123000101")
      end
      expect_command(:cancel_current, "") { fiscal.cancel_current_receipt }
    end

    it "payment reproduz o exemplo do manual" do
      expect_command(:payment, "02|1000|2|Parcelado pelo cartão|") do
        fiscal.payment(index: "02", value: 10.0, installments: 2, info: "Parcelado pelo cartão")
      end
    end

    it "payment com código do meio de pagamento e sem informações" do
      expect_command(:payment, "1|645|1||01") do
        fiscal.payment(index: 1, value: "6,45", installments: 1, method_code: "01")
      end
    end

    it "close_receipt reproduz o exemplo do manual e variações" do
      expect_command(:close_receipt, "0|1|Mensagem Promocional|") do
        fiscal.close_receipt(message: "Mensagem Promocional")
      end
      expect_command(:close_receipt, "1|0||") do
        fiscal.close_receipt(additional_copy: true, cut: false)
      end
    end

    it "consumer_footer" do
      expect_command(:consumer_footer, "99999999999|João da Silva|Rua do Ouvidor, 28|") do
        fiscal.consumer_footer(cpf_cnpj: "99999999999", name: "João da Silva", address: "Rua do Ouvidor, 28")
      end
    end

    it "descontos e acréscimos em item e subtotal" do
      # Exemplos do manual
      expect_command(:discount_item, "0|1|130||") { fiscal.discount_item(value: 1.30) }
      expect_command(:discount_item, "1|1|130|3|") do
        fiscal.discount_item(value: 1.30, item: 3, operation: :increase)
      end
      expect_command(:discount_item, "0|0|10||") { fiscal.discount_item(value: 10, type: :percentage) }
      expect_command(:discount_item, "0|1|500|1|") { fiscal.discount_item(value: 5, item: 1) }

      expect_command(:cancel_discount_item, "0|12|") { fiscal.cancel_discount_item(item: 12) }
      expect_command(:cancel_discount_item, "1|3|") { fiscal.cancel_discount_item(item: 3, operation: :increase) }

      expect_command(:discount_subtotal, "0|1|120|") { fiscal.discount_subtotal(value: 1.20) }
      expect_command(:discount_subtotal, "1|0|5|") do
        fiscal.discount_subtotal(value: 5, operation: :increase, type: :percentage)
      end
      expect_command(:cancel_discount_subtotal, "0|120|") { fiscal.cancel_discount_subtotal(value: 1.20) }
    end

    it "valida os dados do cupom" do
      expect { fiscal.open_receipt(name: "N" * 31) }.to raise_error(Bematech::Printer::ValidationError, /name/)
      expect { fiscal.open_receipt(cpf_cnpj: "1" * 21) }.to raise_error(Bematech::Printer::ValidationError, /cpf_cnpj/)
      expect { fiscal.sell_item(code: "12", description: "x") }
        .to raise_error(Bematech::Printer::ValidationError, /code/)
      expect { fiscal.sell_item(code: "123", description: "") }
        .to raise_error(Bematech::Printer::ValidationError, /description/)
      expect { fiscal.sell_item(code: "123", description: "x", quantity: 12_345_678) }
        .to raise_error(Bematech::Printer::ValidationError, /quantity/)
      expect { fiscal.sell_item(code: "123", description: "x", unit_price: 1_234_567.89) }
        .to raise_error(Bematech::Printer::ValidationError, /unit_price/)
      expect { fiscal.sell_item(code: "123", description: "x", calculation: "X") }
        .to raise_error(Bematech::Printer::ValidationError, /calculation/)
      expect { fiscal.sell_item(code: "123", description: "x", unit_price: -1) }
        .to raise_error(Bematech::Printer::ValidationError, /negativo/)
      expect { fiscal.sell_item(code: "123", description: "x", unit_price: "abc") }
        .to raise_error(Bematech::Printer::ValidationError, /numérico/)
      expect { fiscal.cancel_item(0) }.to raise_error(Bematech::Printer::ValidationError, /entre 1 e 999/)
      expect { fiscal.payment(index: "", value: 1) }.to raise_error(Bematech::Printer::ValidationError, /index/)
      expect { fiscal.payment(index: "01", value: 1, info: "x" * 85) }
        .to raise_error(Bematech::Printer::ValidationError, /info/)
      expect { fiscal.close_receipt(message: "x" * 481) }
        .to raise_error(Bematech::Printer::ValidationError, /480 bytes/)
      expect { fiscal.cancel_issued_receipt(coo: "1234567", cnpj: "1") }
        .to raise_error(Bematech::Printer::ValidationError, /coo/)
      expect { fiscal.discount_item(value: 10, operation: :doido) }
        .to raise_error(Bematech::Printer::ValidationError, /Operação de desconto/)
      expect { fiscal.discount_item(value: 10, type: :doido) }
        .to raise_error(Bematech::Printer::ValidationError, /Tipo de desconto/)
      expect { fiscal.discount_item(value: 12.5, type: :percentage) }
        .to raise_error(Bematech::Printer::ValidationError, /Percentual/)
    end
  end

  # ---- relatórios, leituras e diversos ---------------------------------------

  describe "relatórios, leituras e comandos diversos" do
    it "read_x, reduce_z, read_memory_fiscal, read_rtpa e reprint_mfd" do
      expect_command(:read_x, "0|") { fiscal.read_x }
      expect_command(:read_x, "0|") { fiscal.read_x(media: 0) }
      expect_command(:reduce_z, "19042008|104000|1|") do
        fiscal.reduce_z(date: Time.new(2008, 4, 19, 10, 40, 0), transmit: true)
      end
      expect_command(:reduce_z, "26122026|171500|0|") do
        fiscal.reduce_z(date: "2026-12-26 17:15:00", transmit: false)
      end
      expect_command(:read_mf, "0|1|2|20|32|") do
        fiscal.read_memory_fiscal(media: 0, type: 1, mode: 2, initial: 20, final: 32)
      end
      expect_command(:read_rtpa, "0|") { fiscal.read_rtpa }
      expect_command(:reprint_mfd, "2|1125|1230|") { fiscal.reprint_mfd(type: 2, initial: 1125, final: 1230) }

      expect { fiscal.reduce_z(date: "não é data") }
        .to raise_error(Bematech::Printer::ValidationError, /Data inválida/)
    end

    it "relatório gerencial, texto, RTD e mensagem complementar" do
      expect_command(:open_report, "5|") { fiscal.open_report(index: 5) }
      expect_command(:text, "Texto da Operadora|") { fiscal.report_text("Texto da Operadora") }
      expect_command(:close_report, "1|") { fiscal.close_report }
      expect_command(:close_report, "0|") { fiscal.close_report(cut: false) }
      expect_command(:rtd, "RTD HQXytr87 jed...|") { fiscal.rtd("RTD HQXytr87 jed...") }
      expect_command(:complement_message, "Meu PDV 1.0|") { fiscal.complement_message("Meu PDV 1.0") }

      expect { fiscal.complement_message("x" * 85) }
        .to raise_error(Bematech::Printer::ValidationError, /text/)
      expect { fiscal.report_text("x" * 1001) }
        .to raise_error(Bematech::Printer::ValidationError, /1000 bytes/)
    end

    it "gaveta, guilhotina e interrupção de leituras" do
      expect_command(:open_drawer, "") { fiscal.open_drawer }
      expect_command(:cut_paper, "") { fiscal.cut_paper }
      expect_command(:abort_readings, "") { fiscal.abort_readings }
    end
  end

  # ---- comprovantes não fiscais ----------------------------------------------

  describe "comprovantes não fiscais" do
    it "abertura, item, encerramento, sangria e estorno" do
      expect_command(:open_non_fiscal, "123.123.123/0001-01|Maria da Silva|Rua do Ouvidor, 128|") do
        fiscal.open_non_fiscal(cpf_cnpj: "123.123.123/0001-01", name: "Maria da Silva",
                               address: "Rua do Ouvidor, 128")
      end
      expect_command(:non_fiscal_item, "3|1000|") { fiscal.non_fiscal_item(index: 3, value: 10) }
      expect_command(:close_non_fiscal, "1|Mensagem Promocional|") do
        fiscal.close_non_fiscal(message: "Mensagem Promocional")
      end
      expect_command(:sangria, "0|10000|Mensagem suplementar|") do
        fiscal.sangria(value: 100, type: 0, message: "Mensagem suplementar")
      end
      expect_command(:sangria, "1|5000||") { fiscal.sangria(value: 50, type: 1) }
      expect_command(:reverse_payment, "1|2|1000|3|Mensagem") do
        fiscal.reverse_payment(from_index: 1, to_index: 2, value: 10, installments: 3, message: "Mensagem")
      end

      expect { fiscal.sangria(value: 10, type: 2) }.to raise_error(Bematech::Printer::ValidationError, /type/)
      expect { fiscal.non_fiscal_item(index: "123", value: 1) }
        .to raise_error(Bematech::Printer::ValidationError, /index/)
    end
  end

  # ---- captura eletrônica de dados -------------------------------------------

  describe "captura eletrônica de dados" do
    it "capture envia grupo/índice e devolve o BRS" do
      expect_command(:capture, "1|0|", data: "1|000123|2|000045|") do
        expect(fiscal.capture(group: 1, index: 0)).to eq("1|000123|2|000045|")
      end
    end

    it "fixed_counters, general_totals e payment_totals devolvem hashes" do
      stub_ok(:capture, data: "1|000123|2|000045|3|000001|")
      expect(fiscal.fixed_counters).to eq("1" => "000123", "2" => "000045", "3" => "000001")
      expect(last_command_params).to eq("1|0|")

      stub_ok(:capture, data: "1|100000|2|25000|7|23000|")
      expect(fiscal.general_totals).to eq("1" => "100000", "2" => "25000", "7" => "23000")
      expect(last_command_params).to eq("4|0|")

      stub_ok(:capture, data: "1|1000|02|500|")
      expect(fiscal.payment_totals).to eq("1" => "1000", "02" => "500")
      expect(last_command_params).to eq("7|0|")

      stub_ok(:capture, data: "1|1000|")
      expect(fiscal.fixed_counters(index: 1)).to eq("1" => "1000")
      expect(last_command_params).to eq("1|1|")
    end

    it "movement_status, clock e operating_times" do
      stub_ok(:capture, data: "26122026|1|000123|000456|")
      expect(fiscal.movement_status).to eq(
        date: "26122026", status_code: "1", status: :open, coo_initial: "000123", gt_initial: "000456"
      )
      expect(last_command_params).to eq("8|0|")

      stub_ok(:capture, data: "26122026170500 |")
      expect(fiscal.clock).to eq("26122026170500")
      expect(last_command_params).to eq("9|0|")

      stub_ok(:capture, data: "013000|020000|")
      expect(fiscal.operating_times).to eq(%w[013000 020000])
      expect(last_command_params).to eq("10|0|")
    end

    it "mapeia status desconhecido" do
      stub_ok(:capture, data: "26122026|9|000123|000456|")
      expect(fiscal.movement_status[:status]).to eq(:unknown)

      stub_ok(:capture, data: "26122026|0|000123|000456|")
      expect(fiscal.movement_status[:status]).to eq(:no_movement)

      stub_ok(:capture, data: "26122026|2|000123|000456|")
      expect(fiscal.movement_status[:status]).to eq(:z_pending)
    end
  end

  describe "inicialização" do
    it "aceita hash de transporte" do
      f = described_class.new(transport: { type: :memory })
      expect(f.last_response).to be_nil
    end

    it "exige transporte" do
      expect { described_class.new(transport: nil) }.to raise_error(Bematech::Printer::ValidationError, /transporte/)
    end

    it "fecha o transporte" do
      fiscal.close
      expect(transport.connected?).to be(false)
    end
  end
end
