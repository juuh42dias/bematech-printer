# frozen_string_literal: true

module Bematech
  class Printer
    module Transport
      # Grava os bytes em um arquivo ou dispositivo (spool).
      #
      # Útil para:
      #   * enviar direto para dispositivos como /dev/usb/lp0;
      #   * gerar arquivos .bin para conferência ou para enviar via CUPS
      #     (lp -o raw -d impressora arquivo.bin);
      #   * integrar com spoolers próprios.
      #
      # Por padrão o arquivo é sobrescrito a cada job (append: false).
      class Spool < Base
        attr_reader :path

        def initialize(path:, append: false)
          super()
          raise ValidationError, "path é obrigatório" if path.to_s.strip.empty?

          @path = path.to_s
          @append = append
        end

        def write(bytes)
          data = bytes.to_s.b
          ::File.open(@path, @append ? "ab" : "wb") { |file| file.write(data) }
          data.bytesize
        rescue SystemCallError, IOError => e
          raise ConnectionError, "Falha ao gravar em #{@path}: #{e.message}"
        end
      end
    end
  end
end
