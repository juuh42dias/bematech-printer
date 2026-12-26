# frozen_string_literal: true

module Bematech
  class Printer
    module Protocol
      # Conjunto de comandos ESC/POS suportado pelas Bematech MP-4000 TH,
      # MP-4200 TH/HS/ADV (e pela maioria das térmicas compatíveis com ESC/POS).
      #
      # Referências: MP-4200 TH Programmer's Manual (Rev. 1.0) e MP-4000 TH
      # Programmer's Manual (Rev. 1.4).
      class EscPos < Base
        FEATURES = {
          reverse: true,
          upside_down: true,
          italic: true,
          raster_image: true,
          qr: true
        }.freeze

        BARCODE_WIDTH_RANGE = (2..6)
        HRI_POSITIONS = { none: 0, above: 1, below: 2, both: 3 }.freeze

        # Inicializa a impressora. Se switch_mode estiver ativo (e o modelo for
        # compatível com dupla linguagem), seleciona ESC/POS em modo temporário
        # (GS F9h 20h 31h) antes do ESC @.
        def reset
          raw(GS + "\xF9\x20\x31".b) if @switch_mode
          raw(ESC + "@")
          self.code_page = @code_page
          self
        end

        # Alinhamento: :left, :center ou :right (ESC a n).
        def align(position)
          raw(ESC + "a" + alignment_value(position).chr)
        end

        # Ênfase (ESC E n).
        def bold(enabled = true)
          raw(ESC + "E" + (enabled ? 1 : 0).chr)
        end

        # Sublinhado (ESC - n).
        def underline(enabled = true)
          raw(ESC + "-" + (enabled ? 1 : 0).chr)
        end

        # Itálico (ESC 4 / ESC 5).
        def italic(enabled = true)
          raw(ESC + (enabled ? "4" : "5"))
        end

        # Impressão branco sobre preto (GS B n).
        def reverse(enabled = true)
          raw(GS + "B" + (enabled ? 1 : 0).chr)
        end

        # Impressão de cabeça para baixo (ESC { n).
        def upside_down(enabled = true)
          raw(ESC + "{" + (enabled ? 1 : 0).chr)
        end

        # Tamanho do caractere: largura e altura de 1 a 8 (GS ! n).
        def text_size(width = 1, height = width)
          w = Integer(width)
          h = Integer(height)
          unless (1..8).cover?(w) && (1..8).cover?(h)
            raise ValidationError, "Tamanho de texto deve estar entre 1 e 8 (recebido: #{w}x#{h})"
          end

          raw(GS + "!" + (((w - 1) << 4) | (h - 1)).chr)
        end

        # Fonte: :a (normal, 12x24) ou :b (condensada) — ESC M n.
        def font(which = :a)
          n = { a: 0, b: 1 }.fetch(which.to_sym) do
            raise ValidationError, "Fonte inválida: #{which.inspect} (use :a ou :b)"
          end
          raw(ESC + "M" + n.chr)
        end

        # Modo condensado (SI liga / DC2 desliga).
        def condensed(enabled = true)
          raw(enabled ? "\x0F".b : "\x12".b)
        end

        # Seleciona a página de código (ESC t n) e atualiza a codificação usada
        # pelos próximos textos.
        def code_page=(page)
          @code_page = CodePage.normalize(page)
          raw(ESC + "t" + CodePage.code_for(@code_page, :esc_pos).chr)
        end

        # Espaçamento entre linhas: nil volta ao padrão (1/6"), valor em pontos.
        def line_spacing(value = nil)
          if value.nil?
            raw(ESC + "2")
          else
            raw(ESC + "3" + Integer(value).clamp(0, 255).chr)
          end
        end

        # Avança o papel (opcionalmente) e corta: GS V 0 (total) ou GS V 1 (parcial).
        def cut(partial: false, feed: nil)
          self.feed(Integer(feed)) if feed && Integer(feed).positive?
          raw(GS + "V" + (partial ? 1 : 0).chr)
        end

        # Aciona a gaveta de dinheiro: ESC p m t1 t2.
        # pin 1 => conector pino 2; pin 2 => conector pino 5.
        # on_time/off_time em milissegundos (resolução de 2 ms).
        def drawer_kick(pin: 1, on_time: 100, off_time: 100)
          m = { 1 => 0, 2 => 1 }.fetch(Integer(pin)) do
            raise ValidationError, "pin deve ser 1 ou 2"
          end
          t1 = (Integer(on_time) / 2.0).round.clamp(1, 255)
          t2 = (Integer(off_time) / 2.0).round.clamp(0, 255)
          raw(ESC + "p" + [m, t1, t2].pack("C3"))
        end

        # Bipe: ESC ( A 5 0 'a' 'd' c t1 t2 (c ciclos, t1/t2 em unidades de 100 ms).
        def beep(count: 1, duration: 100, interval: 100)
          cycles = Integer(count).clamp(0, 63)
          on = (Integer(duration) / 100.0).ceil.clamp(1, 255)
          off = (Integer(interval) / 100.0).round.clamp(0, 255)
          raw(ESC + "(A" + [5, 0, 97, 100, cycles, on, off].pack("C7"))
        end

        # QR Code nativo ESC/POS (GS ( k, cn = 49).
        #
        #   model: :model1, :model2 (padrão) ou :micro
        #   error_correction: :l, :m (padrão), :q ou :h
        #   module_size: 1..16
        def qr_code(data, module_size: 4, error_correction: :m, model: :model2, encoding: nil)
          ensure_supported!(:qr, "QR Code não suportado neste modelo/modo")
          unless encoding.nil?
            raise UnsupportedError, "O parâmetro encoding é específico do ESC/Bema e não se aplica ao QR Code ESC/POS"
          end

          size = Integer(module_size)
          raise ValidationError, "module_size deve estar entre 1 e 16" unless (1..16).cover?(size)

          model_byte = { model1: 49, model2: 50, micro: 51 }.fetch(model.to_sym) do
            raise ValidationError, "Modelo de QR inválido: #{model.inspect} (use :model1, :model2 ou :micro)"
          end
          ec_byte = { l: 48, m: 49, q: 50, h: 51 }.fetch(error_correction.to_s.downcase.to_sym) do
            raise ValidationError, "Nível de correção inválido: #{error_correction.inspect} (use :l, :m, :q ou :h)"
          end
          payload = data.to_s.b
          if payload.bytesize > 7089
            raise ValidationError, "Dados do QR Code muito longos (#{payload.bytesize} bytes; máximo 7089)"
          end

          # Modelo: GS ( k 4 0 49 65 n1 n2
          raw(GS + "(k" + [4, 0, 49, 65, model_byte, 0].pack("C6"))
          # Tamanho do módulo: GS ( k 3 0 49 67 n
          raw(GS + "(k" + [3, 0, 49, 67, size].pack("C5"))
          # Nível de correção: GS ( k 3 0 49 69 n
          raw(GS + "(k" + [3, 0, 49, 69, ec_byte].pack("C5"))
          # Armazena dados: GS ( k pL pH 49 80 48 data
          length = payload.bytesize + 3
          raw(GS + "(k" + [length & 0xFF, (length >> 8) & 0xFF, 49, 80, 48].pack("C5") + payload)
          # Imprime: GS ( k 3 0 49 81 48
          raw(GS + "(k" + [3, 0, 49, 81, 48].pack("C5"))
          self
        end

        # Imprime uma imagem em raster (GS v 0). Aceita caminho de arquivo, IO,
        # String com bytes PNG/PBM ou um objeto Bematech::Printer::Image.
        #
        # A imagem é convertida para 1 bit por ponto (pontos pretos = 1),
        # redimensionada se ultrapassar max_width (padrão: 576 pontos em 80 mm
        # ou 384 pontos em 58 mm) e pode usar dithering de Floyd-Steinberg.
        def image(source, max_width: nil, mode: 0, threshold: 128, dither: false)
          ensure_supported!(:raster_image, "Impressão de imagens em raster não suportada neste modelo/modo")
          raster = Image.to_raster(source, max_width: max_width || @max_dots, threshold: threshold, dither: dither)
          m = Integer(mode)
          raise ValidationError, "mode deve estar entre 0 e 3" unless (0..3).cover?(m)

          x = raster.width_bytes
          y = raster.height
          raw(GS + "v0" + m.chr + [x & 0xFF, (x >> 8) & 0xFF, y & 0xFF, (y >> 8) & 0xFF].pack("C4") + raster.data)
          raw(LF)
          self
        end

        private

        def alignment_value(position)
          ALIGNMENTS.fetch(position.to_sym) do
            raise ValidationError, "Alinhamento inválido: #{position.inspect} (use :left, :center ou :right)"
          end
        end
      end
    end
  end
end
