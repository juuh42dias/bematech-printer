# frozen_string_literal: true

require "pathname"
require "zlib"

module Bematech
  class Printer
    # Imagem monocromática para impressão térmica.
    #
    # Decodifica PNG (sem entrelaçamento, 1 a 16 bits, cinza/RGB/paleta/cinza+alfa/RGBA)
    # e PBM (P1 e P4) usando apenas a biblioteca padrão do Ruby, converte para
    # luminância e gera o raster de 1 bit por ponto usado pelo comando GS v 0.
    #
    #   img = Bematech::Printer::Image.load("logo.png")
    #   printer.print { |b| b.reset.image(img) }
    class Image
      PNG_SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze

      # Raster pronto para impressão: cada linha ocupa width_bytes bytes,
      # bit mais significativo primeiro, 1 = ponto preto.
      class Raster
        attr_reader :width, :height, :data

        def initialize(width:, height:, data:)
          @width = width
          @height = height
          @data = data.b
        end

        def width_bytes
          (@width + 7) / 8
        end
      end

      attr_reader :width, :height, :rows

      def self.to_raster(source, max_width: nil, threshold: 128, dither: false)
        load(source).to_raster(max_width: max_width, threshold: threshold, dither: dither)
      end

      # Aceita um objeto Image, caminho de arquivo (String/Pathname), IO ou
      # uma String contendo os bytes de um PNG/PBM.
      def self.load(source)
        return source if source.is_a?(Image)

        if source.is_a?(String) && (source.start_with?(PNG_SIGNATURE) || source.start_with?("P4", "P1"))
          return parse(source)
        end

        data =
          if source.respond_to?(:read)
            source.read
          elsif source.is_a?(String) || source.is_a?(Pathname)
            path = source.to_s
            if path.include?("\x00")
              raise ValidationError, "Formato de imagem não suportado (use PNG sem entrelaçamento ou PBM P1/P4)"
            end
            raise ValidationError, "Arquivo de imagem não encontrado: #{path}" unless ::File.file?(path)

            ::File.binread(path)
          else
            raise ValidationError, "Imagem inválida: informe caminho, IO, bytes PNG/PBM ou um Bematech::Printer::Image"
          end

        parse(data)
      end

      def self.parse(data)
        bytes = data.to_s.b
        if bytes.start_with?(PNG_SIGNATURE)
          decode_png(bytes)
        elsif bytes.start_with?("P4")
          decode_pbm_binary(bytes)
        elsif bytes.start_with?("P1")
          decode_pbm_ascii(bytes)
        else
          raise ValidationError,
                "Formato de imagem não suportado (use PNG sem entrelaçamento ou PBM P1/P4)"
        end
      end

      def initialize(width, height, rows)
        @width = width
        @height = height
        @rows = rows
      end

      # Converte para raster de 1 bit. Se max_width for menor que a largura,
      # redimensiona proporcionalmente (vizinho mais próximo). O dithering de
      # Floyd-Steinberg suaviza fotos/gradientes; para logos, use dither: false.
      def to_raster(max_width: nil, threshold: 128, dither: false)
        tw, th, grid = resample(max_width)
        Raster.new(width: tw, height: th, data: binarize(grid, tw, th, Integer(threshold), dither))
      end

      class << self
        private

        # ---- decodificação PNG -------------------------------------------------

        def decode_png(bytes)
          width = height = bit_depth = color_type = interlace = nil
          palette = nil
          transparency = nil
          idat = +"".b

          pos = 8
          while pos + 8 <= bytes.bytesize
            length, type = bytes.byteslice(pos, 8).unpack("Na4")
            chunk = bytes.byteslice(pos + 8, length) || +"".b
            pos += 12 + length
            case type
            when "IHDR"
              width, height, bit_depth, color_type, _compression, _filter, interlace = chunk.unpack("NNCCCCC")
            when "PLTE"
              palette = chunk.bytes.each_slice(3).to_a
            when "tRNS"
              transparency = chunk.bytes
            when "IDAT"
              idat << chunk
            when "IEND"
              break
            end
          end

          raise ValidationError, "PNG inválido: cabeçalho IHDR ausente" unless width && height
          raise ValidationError, "PNG com dimensões inválidas" if width.zero? || height.zero?
          raise ValidationError, "PNG entrelaçado não é suportado (salve o PNG sem interlace)" unless interlace.zero?

          channels = { 0 => 1, 2 => 3, 3 => 1, 4 => 2, 6 => 4 }[color_type]
          raise ValidationError, "Tipo de cor PNG não suportado: #{color_type}" if channels.nil?

          unless [1, 2, 4, 8, 16].include?(bit_depth)
            raise ValidationError, "Profundidade de bits PNG não suportada: #{bit_depth}"
          end
          raise ValidationError, "PNG com paleta sem PLTE" if color_type == 3 && palette.nil?

          begin
            raw = Zlib::Inflate.inflate(idat)
          rescue Zlib::Error => e
            raise ValidationError, "PNG corrompido: #{e.message}"
          end

          bits_per_pixel = channels * bit_depth
          row_bytes = (width * bits_per_pixel + 7) / 8
          expected = height * (row_bytes + 1)
          raise ValidationError, "PNG corrompido: dados de imagem insuficientes" if raw.bytesize < expected

          filter_bpp = [(bits_per_pixel + 7) / 8, 1].max
          previous = Array.new(row_bytes, 0)
          offset = 0
          rows = []

          height.times do
            filter = raw.getbyte(offset)
            offset += 1
            row = raw.byteslice(offset, row_bytes).bytes
            offset += row_bytes
            unfilter_row!(row, previous, filter, filter_bpp, row_bytes)
            previous = row
            rows << luminance_row(row, width, channels, bit_depth, color_type, palette, transparency)
          end

          new(width, height, rows)
        end

        def unfilter_row!(row, previous, filter, bpp, length)
          case filter
          when 0 # None
            nil
          when 1 # Sub
            (0...length).each do |i|
              left = i >= bpp ? row[i - bpp] : 0
              row[i] = (row[i] + left) & 0xFF
            end
          when 2 # Up
            (0...length).each { |i| row[i] = (row[i] + previous[i]) & 0xFF }
          when 3 # Average
            (0...length).each do |i|
              left = i >= bpp ? row[i - bpp] : 0
              row[i] = (row[i] + ((left + previous[i]) >> 1)) & 0xFF
            end
          when 4 # Paeth
            (0...length).each do |i|
              left = i >= bpp ? row[i - bpp] : 0
              up = previous[i]
              up_left = i >= bpp ? previous[i - bpp] : 0
              estimate = left + up - up_left
              da = (estimate - left).abs
              db = (estimate - up).abs
              dc = (estimate - up_left).abs
              predictor = if da <= db && da <= dc
                            left
                          elsif db <= dc
                            up
                          else
                            up_left
                          end
              row[i] = (row[i] + predictor) & 0xFF
            end
          else
            raise ValidationError, "Filtro PNG inválido: #{filter}"
          end
        end

        def extract_samples(row, width, channels, bit_depth)
          count = width * channels
          case bit_depth
          when 8
            row.first(count)
          when 16
            # Usa o byte mais significativo de cada amostra de 16 bits.
            row.each_slice(2).map(&:first).first(count)
          else
            mask = (1 << bit_depth) - 1
            Array.new(count) do |index|
              bit_offset = index * bit_depth
              byte = row[bit_offset / 8]
              shift = 8 - bit_depth - (bit_offset % 8)
              (byte >> shift) & mask
            end
          end
        end

        def luminance_row(row, width, channels, bit_depth, color_type, palette, transparency)
          samples = extract_samples(row, width, channels, bit_depth)
          max_value = (1 << bit_depth) - 1

          case color_type
          when 0 # cinza
            scale = 255.0 / max_value
            samples.map { |value| (value * scale).round }
          when 2 # RGB
            samples.each_slice(3).map { |r, g, b| luminance(r, g, b) }
          when 3 # paleta
            samples.map do |index|
              entry = palette[index]
              raise ValidationError, "PNG com índice de paleta inválido: #{index}" if entry.nil?

              alpha = transparency && transparency[index] ? transparency[index] : 255
              r, g, b = entry.map { |channel| composite_on_white(channel, alpha) }
              luminance(r, g, b)
            end
          when 4 # cinza + alfa
            samples.each_slice(2).map do |gray, alpha|
              composite_on_white(gray, alpha)
            end
          when 6 # RGBA
            samples.each_slice(4).map do |r, g, b, alpha|
              luminance(
                composite_on_white(r, alpha),
                composite_on_white(g, alpha),
                composite_on_white(b, alpha)
              )
            end
          end
        end

        def composite_on_white(channel, alpha)
          return channel if alpha == 255
          return 255 if alpha.zero?

          (channel * alpha + 255 * (255 - alpha)) / 255
        end

        def luminance(red, green, blue)
          (0.299 * red + 0.587 * green + 0.114 * blue).round.clamp(0, 255)
        end

        # ---- decodificação PBM -------------------------------------------------

        def decode_pbm_binary(bytes)
          match = /\AP4\s+(?:#[^\r\n]*[\r\n]+\s*)*(\d+)\s+(?:#[^\r\n]*[\r\n]+\s*)*(\d+)\s/n.match(bytes)
          raise ValidationError, "PBM (P4) inválido: cabeçalho não reconhecido" unless match

          width = match[1].to_i
          height = match[2].to_i
          raise ValidationError, "PBM com dimensões inválidas" if width.zero? || height.zero?

          row_bytes = (width + 7) / 8
          pixels = bytes.byteslice(match.end(0)..) || +"".b
          if pixels.bytesize < height * row_bytes
            raise ValidationError, "PBM (P4) truncado: esperados #{height * row_bytes} bytes"
          end

          rows = Array.new(height) do |y|
            row_data = pixels.byteslice(y * row_bytes, row_bytes)
            Array.new(width) do |x|
              bit = (row_data.getbyte(x / 8) >> (7 - (x % 8))) & 1
              bit == 1 ? 0 : 255
            end
          end
          new(width, height, rows)
        end

        def decode_pbm_ascii(bytes)
          text = bytes.each_line.reject { |line| line.lstrip.start_with?("#") }.join
          tokens = text.split
          raise ValidationError, "PBM (P1) inválido: cabeçalho ausente" unless tokens.first == "P1" && tokens.size >= 3

          width = tokens[1].to_i
          height = tokens[2].to_i
          raise ValidationError, "PBM com dimensões inválidas" if width.zero? || height.zero?

          values = tokens[3..] || []
          if values.size < width * height
            raise ValidationError, "PBM (P1) truncado: esperados #{width * height} pixels"
          end

          rows = Array.new(height) do |y|
            Array.new(width) do |x|
              value = values[y * width + x]
              raise ValidationError, "PBM (P1) inválido: pixel #{value.inspect}" unless %w[0 1].include?(value)

              value == "1" ? 0 : 255
            end
          end
          new(width, height, rows)
        end
      end

      private

      def resample(max_width)
        limit = max_width.nil? ? nil : Integer(max_width)
        raise ValidationError, "max_width deve ser > 0" if limit && limit <= 0

        return [@width, @height, @rows] if limit.nil? || @width <= limit

        target_width = limit
        target_height = [(@height * limit.to_f / @width).round, 1].max
        grid = Array.new(target_height) do |y|
          source_y = [((y + 0.5) * @height / target_height).floor, @height - 1].min
          source_row = @rows[source_y]
          Array.new(target_width) do |x|
            source_x = [((x + 0.5) * @width / target_width).floor, @width - 1].min
            source_row[source_x]
          end
        end
        [target_width, target_height, grid]
      end

      def binarize(grid, width, height, threshold, dither)
        unless (0..255).cover?(threshold)
          raise ValidationError, "threshold deve estar entre 0 e 255"
        end

        values = grid.map(&:dup)
        bytes_per_row = (width + 7) / 8
        output = +"".b

        height.times do |y|
          row_bytes = Array.new(bytes_per_row, 0)
          width.times do |x|
            old_value = values[y][x].to_f
            new_value = old_value < threshold ? 0.0 : 255.0
            row_bytes[x / 8] |= (0x80 >> (x % 8)) if new_value.zero?
            if dither
              error = old_value - new_value
              spread_error(values, y, x, error, width, height)
            end
            values[y][x] = new_value
          end
          output << row_bytes.pack("C*")
        end
        output
      end

      def spread_error(values, y, x, error, width, height)
        right = x + 1
        left = x - 1
        below = y + 1
        return if below >= height

        values[y][right] += error * 7.0 / 16 if right < width
        values[below][left] += error * 3.0 / 16 if left >= 0
        values[below][x] += error * 5.0 / 16
        values[below][right] += error * 1.0 / 16 if right < width
      end
    end
  end
end
