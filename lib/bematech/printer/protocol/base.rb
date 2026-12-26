# frozen_string_literal: true

module Bematech
  class Printer
    module Protocol
      # Base dos construtores de comandos ESC/POS e ESC/Bema.
      #
      # Cada instância acumula bytes binários em @buffer. Os métodos de comando
      # retornam self, permitindo encadeamento:
      #
      #   b = printer.builder
      #   b.reset.align(:center).bold(true).text_size(2, 2).line("PADARIA").cut
      #   bytes = b.bytes
      class Base
        ESC = "\x1B".b
        GS = "\x1D".b
        LF = "\x0A".b

        BARCODE_CODES = {
          upc_a: 65, upc_e: 66, ean13: 67, ean8: 68,
          code39: 69, itf: 70, codabar: 71, code93: 72, code128: 73
        }.freeze

        BARCODE_ALIASES = {
          "upca" => :upc_a, "upc-a" => :upc_a, "upc_a" => :upc_a,
          "upce" => :upc_e, "upc-e" => :upc_e, "upc_e" => :upc_e,
          "ean" => :ean13, "ean-13" => :ean13, "ean_13" => :ean13, "jan13" => :ean13,
          "ean-8" => :ean8, "ean_8" => :ean8, "jan8" => :ean8,
          "code-39" => :code39, "code_39" => :code39, "code39" => :code39,
          "itf" => :itf, "interleaved2of5" => :itf,
          "codabar" => :codabar, "codebar" => :codabar,
          "code-93" => :code93, "code_93" => :code93, "code93" => :code93,
          "code-128" => :code128, "code_128" => :code128, "code128" => :code128
        }.freeze

        HRI_POSITIONS = { none: 0, above: 1, below: 2, both: 3 }.freeze
        ALIGNMENTS = { left: 0, center: 1, right: 2 }.freeze

        attr_reader :code_page, :columns, :max_dots, :buffer

        def initialize(columns: 48, max_dots: 576, code_page: :cp850, switch_mode: true, capabilities: {})
          @columns = Integer(columns)
          @max_dots = Integer(max_dots)
          @code_page = CodePage.normalize(code_page)
          @switch_mode = switch_mode
          @capabilities = capabilities.transform_keys(&:to_sym)
          @buffer = +"".b
        end

        # Bytes acumulados (String binária ASCII-8BIT).
        def bytes
          @buffer
        end
        alias to_s bytes

        def bytesize
          @buffer.bytesize
        end

        # Acrescenta bytes crus ao buffer.
        def raw(data)
          @buffer << data.to_s.b
          self
        end
        alias << raw

        # Verifica se o recurso é suportado pelo protocolo e pelo perfil do modelo.
        def supports?(feature)
          key = feature.to_sym
          !!self.class::FEATURES[key] && @capabilities.fetch(key, true)
        end

        def ensure_supported!(feature, message = nil)
          return if supports?(feature)

          raise UnsupportedError, message || "Recurso #{feature.inspect} não suportado " \
                                             "(protocolo #{self.class.name.split('::').last}, " \
                                             "capacidades: #{@capabilities.inspect})"
        end

        # Texto sem quebra de linha, codificado na página de código atual.
        def text(content)
          raw(CodePage.encode(content.to_s, @code_page))
        end

        # Texto seguido de LF (quebra de linha). String vazia apenas quebra a linha.
        def line(content = nil)
          text(content) unless content.nil?
          raw(LF)
        end

        # Avança o papel em `lines` linhas.
        def feed(lines = 1)
          count = Integer(lines)
          raise ValidationError, "lines deve ser >= 0" if count.negative?

          raw(LF * count)
        end

        # Imprime um código de barras 1D (GS k, formato com contagem de bytes).
        def barcode(data, symbology: :code128, height: 80, width: 3, hri: :below)
          sym = normalize_symbology(symbology)
          payload = data.to_s.b
          validate_barcode_data!(sym, payload)

          hri_value = HRI_POSITIONS.fetch(hri.to_sym) do
            raise ValidationError, "Posição de HRI inválida: #{hri.inspect} (use :none, :above, :below ou :both)"
          end

          barcode_height(height)
          barcode_width(width)
          raw(GS + "H" + hri_value.chr)
          raw(GS + "k" + BARCODE_CODES.fetch(sym).chr + payload.bytesize.chr + payload)
          self
        end

        def barcode_height(value)
          n = Integer(value)
          raise ValidationError, "Altura do código de barras deve estar entre 1 e 255" unless (1..255).cover?(n)

          raw(GS + "h" + n.chr)
        end

        def barcode_width(value)
          n = Integer(value)
          range = self.class::BARCODE_WIDTH_RANGE
          unless range.cover?(n)
            raise ValidationError, "Largura do código de barras deve estar entre #{range.min} e #{range.max}"
          end

          raw(GS + "w" + n.chr)
        end

        def reset
          raise NotImplementedError
        end

        def align(_position)
          raise NotImplementedError
        end

        def bold(_enabled = true)
          raise NotImplementedError
        end

        def underline(_enabled = true)
          raise NotImplementedError
        end

        def italic(_enabled = true)
          raise NotImplementedError
        end

        def text_size(_width = 1, _height = _width)
          raise NotImplementedError
        end

        def cut(partial: false, feed: nil)
          raise NotImplementedError
        end

        def drawer_kick(pin: 1, on_time: 100, off_time: 100)
          raise NotImplementedError
        end

        def qr_code(_data, module_size: 4, error_correction: :m, model: :model2, **)
          raise NotImplementedError
        end

        def image(_source, max_width: nil, mode: 0, threshold: 128, dither: false)
          raise UnsupportedError, "Imagens não suportadas neste protocolo"
        end

        private

        def normalize_symbology(symbology)
          key = symbology.to_s.strip.downcase
          sym = BARCODE_ALIASES[key] || key.to_sym
          return sym if BARCODE_CODES.key?(sym)

          raise ValidationError,
                "Simbiologia de código de barras desconhecida: #{symbology.inspect} " \
                "(use: #{BARCODE_CODES.keys.join(', ')})"
        end

        def validate_barcode_data!(sym, payload)
          if payload.empty?
            raise ValidationError, "Dados do código de barras não podem ser vazios"
          end

          digits = -> { raise ValidationError, "Código #{sym} aceita apenas dígitos" unless payload.match?(/\A\d+\z/) }

          case sym
          when :ean13
            digits.call
            unless [12, 13].include?(payload.bytesize)
              raise ValidationError, "EAN-13 requer 12 ou 13 dígitos (recebido: #{payload.bytesize})"
            end
          when :ean8
            digits.call
            unless [7, 8].include?(payload.bytesize)
              raise ValidationError, "EAN-8 requer 7 ou 8 dígitos (recebido: #{payload.bytesize})"
            end
          when :upc_a
            digits.call
            unless [11, 12].include?(payload.bytesize)
              raise ValidationError, "UPC-A requer 11 ou 12 dígitos (recebido: #{payload.bytesize})"
            end
          when :upc_e
            digits.call
            unless (6..12).cover?(payload.bytesize)
              raise ValidationError, "UPC-E requer entre 6 e 12 dígitos (recebido: #{payload.bytesize})"
            end
          when :itf
            digits.call
            raise ValidationError, "ITF requer quantidade par de dígitos" if payload.bytesize.odd?
          when :code39
            unless payload.match?(/\A[0-9A-Z $%+\-.\/]+\z/)
              raise ValidationError,
                    "CODE 39 aceita apenas 0-9, A-Z, espaço e $ % + - . / (sem minúsculas)"
            end
          when :code93, :code128
            if payload.bytes.any? { |byte| byte > 127 }
              raise ValidationError, "Código #{sym} aceita apenas caracteres ASCII (0..127)"
            end
          end

          return unless payload.bytesize > 255

          raise ValidationError, "Dados do código de barras excedem 255 bytes"
        end
      end
    end
  end
end
