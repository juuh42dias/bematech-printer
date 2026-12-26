# frozen_string_literal: true

require "bematech-printer"
require "tmpdir"
require "tempfile"
require "zlib"

module SpecHelpers
  # String hexadecimal que ignora espaços na comparação (facilita testes).
  class HexString < String
    def ==(other)
      return super unless other.is_a?(String)

      delete(" \t\n\r").casecmp?(other.delete(" \t\n\r"))
    end
    alias eql? ==
  end

  # Converte bytes em hexadecimal maiúsculo.
  def hex(bytes)
    HexString.new(bytes.to_s.b.unpack1("H*").upcase)
  end

  # Converte uma string hexadecimal (com espaços) em bytes binários.
  def bytes(hex_string)
    [hex_string.to_s.gsub(/\s+/, "")].pack("H*")
  end

  # ---- geração de PNG para testes -------------------------------------------

  def png_chunk(type, data)
    [data.bytesize].pack("N") + type.b + data.b + [Zlib.crc32(type.b + data.b)].pack("N")
  end

  # rows: array de strings binárias já filtradas (primeiro byte de cada linha é
  # o tipo de filtro). Se raw_rows for true, rows já contém os bytes completos.
  def build_png(width:, height:, bit_depth: 8, color_type: 2, rows:, palette: nil, trns: nil, interlace: 0)
    ihdr = [width, height, bit_depth, color_type, 0, 0, interlace].pack("NNCCCCC")
    png = +"\x89PNG\r\n\x1A\n".b
    png << png_chunk("IHDR", ihdr)
    png << png_chunk("PLTE", palette.pack("C*")) if palette
    png << png_chunk("tRNS", trns.pack("C*")) if trns
    png << png_chunk("IDAT", Zlib::Deflate.deflate(rows.join))
    png << png_chunk("IEND", "")
    png
  end

  # Linhas sem filtro (filtro 0) a partir de bytes de pixel já montados.
  def raw_png_rows(pixel_rows)
    pixel_rows.map { |row| "\x00".b + row.b }
  end

  def paeth(a, b, c)
    p = a + b - c
    pa = (p - a).abs
    pb = (p - b).abs
    pc = (p - c).abs
    if pa <= pb && pa <= pc
      a
    elsif pb <= pc
      b
    else
      c
    end
  end
end

RSpec.configure do |config|
  config.include SpecHelpers
  config.disable_monkey_patching!
  config.order = :random
  Kernel.srand config.seed
  config.expect_with :rspec do |expectations|
    expectations.syntax = :expect
    expectations.max_formatted_output_length = 400
  end
end
