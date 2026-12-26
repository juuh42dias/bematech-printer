# frozen_string_literal: true

module Bematech
  class Printer
    module Protocol
      # Conjunto de comandos ESC/Bema (padrão histórico da Bematech), suportado
      # pela MP-4200 TH/HS/ADV, MP-4000 TH e impressoras mais antigas como
      # MP-2000, MP-3000, MP-5100 TH, entre outras.
      #
      # Referências: MP-4200 TH Programmer's Manual (Rev. 1.0, capítulo 3) e
      # MP-4000 TH Programmer's Manual (Rev. 1.4, seção 3).
      class EscBema < Base
        FEATURES = {
          reverse: false,
          upside_down: false,
          italic: true,
          raster_image: false,
          qr: true
        }.freeze

        BARCODE_WIDTH_RANGE = (2..4)

        # ESC @ + seleção da página de código. Em impressoras de dupla linguagem,
        # seleciona ESC/Bema em modo temporário (GS F9h 20h 30h) antes do reset.
        def reset
          raw(GS + "\xF9\x20\x30".b) if @switch_mode
          raw(ESC + "@")
          self.code_page = @code_page
          self
        end

        # Alinhamento: 0 esquerda, 1 centro, 2 direita (ESC a n).
        def align(position)
          raw(ESC + "a" + alignment_value(position).chr)
        end

        # Ênfase: ESC E liga, ESC F desliga.
        def bold(enabled = true)
          raw(ESC + (enabled ? "E" : "F"))
        end

        # Sublinhado: ESC - n.
        def underline(enabled = true)
          raw(ESC + "-" + (enabled ? 1 : 0).chr)
        end

        # Itálico: ESC 4 liga, ESC 5 desliga.
        def italic(enabled = true)
          raw(ESC + (enabled ? "4" : "5"))
        end

        # No ESC/Bema o modo reverso (branco sobre preto) não é suportado.
        def reverse(_enabled = true)
          ensure_supported!(:reverse, "Modo reverso não é suportado no ESC/Bema; use mode: :esc_pos")
        end

        def upside_down(_enabled = true)
          ensure_supported!(:upside_down, "Modo invertido não é suportado no ESC/Bema; use mode: :esc_pos")
        end

        # Tamanho do caractere: 1 (normal) ou 2 (duplo) em largura e altura.
        # Implementado com ESC ! n (bit 4 = altura dupla, bit 5 = largura dupla).
        def text_size(width = 1, height = width)
          w = Integer(width)
          h = Integer(height)
          unless [1, 2].include?(w) && [1, 2].include?(h)
            raise UnsupportedError,
                  "No modo ESC/Bema o tamanho máximo é 2x (recebido: #{w}x#{h}); use mode: :esc_pos para 3x a 8x"
          end

          n = 0
          n |= 0x10 if h == 2
          n |= 0x20 if w == 2
          raw(ESC + "!" + n.chr)
        end

        # Fonte A (normal): ESC H; fonte B (condensada): SI.
        def font(which = :a)
          case which.to_sym
          when :a then raw(ESC + "H")
          when :b then raw("\x0F".b)
          else raise ValidationError, "Fonte inválida: #{which.inspect} (use :a ou :b)"
          end
        end

        # Modo condensado: SI liga, ESC H desliga.
        def condensed(enabled = true)
          raw(enabled ? "\x0F".b : ESC + "H")
        end

        # Seleciona a página de código (ESC t n no ESC/Bema; aceita UTF-8 com n=8).
        def code_page=(page)
          @code_page = CodePage.normalize(page)
          raw(ESC + "t" + CodePage.code_for(@code_page, :esc_bema).chr)
        end

        # Espaçamento entre linhas: nil volta ao padrão (1/6"); valor em n/144".
        def line_spacing(value = nil)
          if value.nil?
            raw(ESC + "2")
          else
            n = Integer(value)
            raise ValidationError, "Espaçamento deve estar entre 1 e 255" unless (1..255).cover?(n)

            raw(ESC + "3" + n.chr)
          end
        end

        # Avança o papel (opcionalmente) e corta: ESC w (total) ou ESC m (parcial).
        def cut(partial: false, feed: nil)
          self.feed(Integer(feed)) if feed && Integer(feed).positive?
          raw(ESC + (partial ? "m" : "w"))
        end

        # Aciona a gaveta: ESC v n (gaveta 1) ou ESC 80h n (gaveta 2), com
        # acionamento em milissegundos (50 a 250 ms). off_time não se aplica.
        def drawer_kick(pin: 1, on_time: 100, off_time: nil)
          time = Integer(on_time)
          unless (50..250).cover?(time)
            raise ValidationError, "No ESC/Bema on_time deve estar entre 50 e 250 ms (recebido: #{time})"
          end

          case Integer(pin)
          when 1 then raw(ESC + "v" + time.chr)
          when 2 then raw(ESC + "\x80".b + time.chr)
          else raise ValidationError, "pin deve ser 1 ou 2"
          end
        end

        # Bipe: ESC ( A 4 0 1 nL nH vol — duração em milissegundos (1..65535).
        # O parâmetro interval não é utilizado pelo ESC/Bema; count repete o bipe.
        def beep(count: 1, duration: 100, interval: nil)
          ms = Integer(duration)
          raise ValidationError, "duration deve estar entre 1 e 65535 ms" unless (1..65_535).cover?(ms)

          command = ESC + "(A" + [4, 0, 1, ms & 0xFF, (ms >> 8) & 0xFF, 1].pack("C6")
          Integer(count).times { raw(command) }
          self
        end

        # QR Code nativo ESC/Bema (GS k Q n1 n2 n3 n4 n5 n6 dados).
        #
        #   error_correction: :l (0), :m (1), :q (2) ou :h (3)
        #   module_size: 1..127 (n2 = module_size * 2 + flag de micro QR, 0..255)
        #   model: :model2 (QR Code comum) ou :micro
        #   encoding: 0 numérico, 1 alfanumérico, 2 binário (padrão), 3 kanji
        #
        # Observação: o QR Code depende de firmware compatível (MP-4200 TH/HS/ADV
        # recentes). Teste na impressora antes de usar em produção.
        def qr_code(data, module_size: 4, error_correction: :m, model: :model2, encoding: 2)
          ensure_supported!(:qr, "QR Code não suportado neste modelo/modo")
          size = Integer(module_size)
          raise ValidationError, "module_size deve estar entre 1 e 127" unless (1..127).cover?(size)

          n1 = { l: 0, m: 1, q: 2, h: 3 }.fetch(error_correction.to_s.downcase.to_sym) do
            raise ValidationError, "Nível de correção inválido: #{error_correction.inspect} (use :l, :m, :q ou :h)"
          end
          model_bit = { model2: 0, micro: 1 }.fetch(model.to_sym) do
            raise ValidationError, "No modo ESC/Bema use model: :model2 ou :micro"
          end
          n2 = (size << 1) | model_bit
          n4 = Integer(encoding)
          raise ValidationError, "encoding deve estar entre 0 e 3" unless (0..3).cover?(n4)

          payload = data.to_s.b
          raise ValidationError, "Dados do QR Code muito longos" if payload.bytesize > 7089

          length = payload.bytesize
          raw(GS + "kQ" + [n1, n2, 0, n4, length & 0xFF, (length >> 8) & 0xFF].pack("C6") + payload)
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
