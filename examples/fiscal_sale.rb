# frozen_string_literal: true

# Exemplo de emissão de Cupom Fiscal em uma impressora fiscal Bematech
# MP-4200 TH FI / FI II usando o protocolo ESC-ECF (sem DLL do fabricante).
#
# ATENÇÃO: use somente em impressora de homologação/treinamento. Em produção,
# o equipamento precisa estar regularizado e o aplicativo deve atender às
# exigências do PAF-ECF do seu estado.
#
#   ruby -Ilib examples/fiscal_sale.rb --serial /dev/ttyUSB0 --baud 115200 --dry-run
#   ruby -Ilib examples/fiscal_sale.rb --serial /dev/ttyUSB0 --baud 115200
#   ruby -Ilib examples/fiscal_sale.rb --host 192.168.0.60 --port 9100 --read-x

require "optparse"
require "bematech-printer"

options = { baud: 115_200, timeout: 30.0, tax: "T1", dry_run: false, read_x: false, serial: nil, host: nil }

OptionParser.new do |parser|
  parser.banner = "Uso: ruby examples/fiscal_sale.rb --serial PATH [opções] | --host HOST"
  parser.on("--serial PATH", "Porta serial/USB virtual da impressora fiscal") { |v| options[:serial] = v }
  parser.on("--baud N", Integer, "Baudrate (padrão 115200)") { |v| options[:baud] = v }
  parser.on("--host HOST", "Impressora fiscal em rede (TCP)") { |v| options[:host] = v }
  parser.on("--port PORT", Integer, "Porta TCP (padrão 9100)") { |v| options[:port] = v }
  parser.on("--tax SITUACAO", "Situação tributária (padrão T1)") { |v| options[:tax] = v }
  parser.on("--read-x", "Emite Leitura X antes da venda") { options[:read_x] = true }
  parser.on("--dry-run", "Apenas mostra os pacotes que seriam enviados (transporte memória)") { options[:dry_run] = true }
  parser.on("-h", "--help", "Mostra esta ajuda") do
    puts parser
    exit
  end
end.parse!

transport =
  if options[:dry_run]
    Bematech::Printer::Transport::Memory.new
  elsif options[:serial]
    { type: :serial, path: options[:serial], baud: options[:baud] }
  elsif options[:host]
    { type: :tcp, host: options[:host], port: options[:port] || 9100 }
  else
    abort "Informe --serial PATH, --host HOST ou --dry-run"
  end

fiscal = Bematech::Printer::Fiscal.new(transport: transport, timeout: options[:timeout])

# Itens da venda: quantidade, preço unitário e total em reais.
items = [
  { code: "001", description: "Pão francês", unit: "KG", quantity: 0.5, unit_price: 12.90 },
  { code: "002", description: "Café especial coado 200ml", unit: "UN", quantity: 2, unit_price: 8.50 },
  { code: "003", description: "Pão de queijo (unidade)", unit: "UN", quantity: 3, unit_price: 4.50 }
]
total = items.sum { |item| (item[:quantity] * item[:unit_price]).round(2) }

if options[:dry_run]
  # Simula as respostas da impressora para cada comando e mostra os pacotes.
  code_by_command = {
    read_x: 0x14, open_receipt: 0x01, sell_item: 0x02, payment: 0x04, close_receipt: 0x05
  }
  packets = []
  fake = Class.new(Bematech::Printer::Transport::Memory) do
    define_method(:write) do |bytes|
      packets << bytes
      # Para cada pacote de comando, enfileira ACK + resultado de sucesso.
      if bytes.bytesize > 2
        seq = bytes.getbyte(1)
        cmd = bytes.getbyte(2)
        body = [seq, cmd, 0, 0, 0, 0, 0, 0, 0, 0].pack("C10")
        result = [0x01].pack("C") + body + [(body.bytes.sum & 0xFF)].pack("C")
        stub_read([0x06].pack("C") + result)
      end
      super(bytes)
    end
  end.new

  fiscal = Bematech::Printer::Fiscal.new(transport: fake, timeout: 1)

  fiscal.read_x if options[:read_x]
  fiscal.open_receipt(cpf_cnpj: "12345678909", name: "CLIENTE EXEMPLO", address: "RUA EXEMPLO, 123")
  items.each do |item|
    fiscal.sell_item(tax_situation: options[:tax], **item)
  end
  fiscal.payment(index: "01", value: total)
  fiscal.close_receipt(message: "Obrigado pela preferência!")

  # Imprime os comandos (pacotes de 2 bytes são ENQ de polling).
  packets.reject { |p| p.bytesize == 2 && p.getbyte(0) == 0x05 }.each do |packet|
    cmd = packet.getbyte(2)
    length = packet.getbyte(4) | (packet.getbyte(5) << 8)
    params = packet.byteslice(6, length)
    puts format("CMD 0x%02X params=%p", cmd, params)
  end
  puts "Total: R$ #{format('%.2f', total)} (dry-run concluído)"
  exit 0
end

begin
  fiscal.read_x if options[:read_x]

  puts "Abrindo cupom fiscal..."
  fiscal.open_receipt(cpf_cnpj: "12345678909", name: "CLIENTE EXEMPLO", address: "RUA EXEMPLO, 123")

  items.each do |item|
    puts "Item #{item[:code]} - #{item[:description]}"
    fiscal.sell_item(tax_situation: options[:tax], **item)
  end

  puts "Pagamento PIX: R$ #{format('%.2f', total)}"
  fiscal.payment(index: "01", value: total, info: "PIX")

  puts "Encerrando cupom..."
  fiscal.close_receipt(message: "Obrigado pela preferência!")
  puts "Cupom emitido com sucesso."
rescue Bematech::Printer::FiscalError => e
  warn "A impressora fiscal rejeitou a operação: #{e.message}"
  warn "Categoria=#{e.category} Motivo=#{e.reason} RET=#{e.ret.unpack1('H*')}"
  exit 1
rescue Bematech::Printer::Error => e
  warn "Falha de comunicação: #{e.message}"
  exit 1
ensure
  fiscal.close
end
