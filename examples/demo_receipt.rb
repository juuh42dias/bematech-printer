# frozen_string_literal: true

# Gera um recibo de demonstração em arquivo ou imprime em uma impressora de rede.
#
#   ruby -Ilib examples/demo_receipt.rb                      # gera demo.bin (48 colunas, ESC/POS)
#   ruby -Ilib examples/demo_receipt.rb --host 192.168.0.50  # imprime na rede
#   ruby -Ilib examples/demo_receipt.rb --mode esc_bema --out demo_bema.bin
#   ruby -Ilib examples/demo_receipt.rb --model esc_pos_58mm --out demo58.bin

require "optparse"
require "bematech-printer"

options = { out: "demo.bin", model: :mp_4200_th, mode: nil }

OptionParser.new do |parser|
  parser.banner = "Uso: ruby examples/demo_receipt.rb [opções]"
  parser.on("--host HOST", "Imprime via TCP em HOST (porta 9100)") { |v| options[:host] = v }
  parser.on("--port PORT", Integer, "Porta TCP (padrão 9100)") { |v| options[:port] = v }
  parser.on("--serial PATH", "Imprime via porta serial") { |v| options[:serial] = v }
  parser.on("--baud N", Integer, "Baudrate serial (padrão 115200)") { |v| options[:baud] = v }
  parser.on("--model MODEL", "Perfil de modelo (padrão mp_4200_th)") { |v| options[:model] = v }
  parser.on("--mode MODE", "esc_pos ou esc_bema (padrão do modelo)") { |v| options[:mode] = v }
  parser.on("--out FILE", "Arquivo de saída quando não há --host/--serial (padrão demo.bin)") { |v| options[:out] = v }
  parser.on("-h", "--help", "Mostra esta ajuda") do
    puts parser
    exit
  end
end.parse!

transport =
  if options[:host]
    { type: :tcp, host: options[:host], port: options[:port] || 9100 }
  elsif options[:serial]
    { type: :serial, path: options[:serial], baud: options[:baud] || 115_200 }
  end

printer = Bematech::Printer.new(model: options[:model], mode: options[:mode], transport: transport || :memory)
receipt = Bematech::Printer::Demo.receipt(columns: printer.columns)

if transport
  written = printer.print(receipt)
  puts "Recibo enviado para a impressora (#{written} bytes)."
else
  bytes = printer.render { |builder| receipt.apply(builder) }
  File.binwrite(options[:out], bytes)
  puts "Recibo gravado em #{options[:out]} (#{bytes.bytesize} bytes)."
  puts "Envie com: lp -o raw -d NOME_DA_FILA #{options[:out]}  # ou cat #{options[:out]} > /dev/usb/lp0"
end
