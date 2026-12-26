# frozen_string_literal: true

# Imprime um logotipo PNG/PBM no topo de um recibo (ESC/POS) e demonstra
# redimensionamento/dithering. Gera um PBM de exemplo se nenhuma imagem for dada.
#
#   ruby -Ilib examples/print_image.rb --image logo.png --out logo.bin
#   ruby -Ilib examples/print_image.rb --image logo.png --host 192.168.0.50

require "optparse"
require "bematech-printer"

options = { out: "logo.bin", dither: false, model: :mp_4200_th }

OptionParser.new do |parser|
  parser.banner = "Uso: ruby examples/print_image.rb [opções]"
  parser.on("--image PATH", "PNG sem entrelaçamento ou PBM P1/P4") { |v| options[:image] = v }
  parser.on("--host HOST", "Imprime via TCP") { |v| options[:host] = v }
  parser.on("--port PORT", Integer, "Porta TCP (padrão 9100)") { |v| options[:port] = v }
  parser.on("--out FILE", "Arquivo de saída (padrão logo.bin)") { |v| options[:out] = v }
  parser.on("--[no-]dither", "Usa dithering de Floyd-Steinberg (padrão: não)") { |v| options[:dither] = v }
  parser.on("--threshold N", Integer, "Limiar de preto (0..255, padrão 128)") { |v| options[:threshold] = v }
  parser.on("-h", "--help", "Mostra esta ajuda") do
    puts parser
    exit
  end
end.parse!

# PBM de exemplo: xadrez 16x16 (1 = preto na especificação PBM)
def checkerboard_pbm(size = 16)
  header = "P4\n#{size} #{size}\n"
  row_bytes = size / 8
  rows = Array.new(size) do |y|
    Array.new(row_bytes) do |byte_index|
      byte = 0
      8.times do |bit|
        x = byte_index * 8 + bit
        byte |= (0x80 >> bit) if ((x + y) % 2).zero?
      end
      byte
    end.pack("C*")
  end
  header.b + rows.join.b
end

source = options[:image] || checkerboard_pbm
transport = options[:host] ? { type: :tcp, host: options[:host], port: options[:port] || 9100 } : :memory
printer = Bematech::Printer.new(model: options[:model], transport: transport)

print_options = { dither: options[:dither] }
print_options[:threshold] = options[:threshold] if options[:threshold]

bytes = printer.render do |b|
  b.reset
  b.align(:center)
  b.image(source, **print_options)
  b.line("Imagem impressa em #{options[:image] ? File.basename(options[:image]) : 'PBM de exemplo'}")
  b.bold(true).line("Bematech #{printer.model}")
  b.bold(false).feed(2).cut(feed: 2)
end

if options[:host]
  printer.print(bytes)
  puts "Imagem enviada para #{options[:host]} (#{bytes.bytesize} bytes)."
else
  File.binwrite(options[:out], bytes)
  puts "Imagem gravada em #{options[:out]} (#{bytes.bytesize} bytes)."
end
