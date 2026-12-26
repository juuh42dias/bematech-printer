# frozen_string_literal: true

module Bematech
  class Printer
    module Transport
      # Interface comum dos transportes.
      #
      # Um transporte precisa implementar #write(bytes). Para consultas de status
      # e para o protocolo fiscal (ESC-ECF), também #read(max_bytes, timeout:).
      class Base
        # Envia todos os bytes para a impressora. Retorna a quantidade de bytes.
        def write(_bytes)
          raise NotImplementedError, "#{self.class.name} precisa implementar #write"
        end

        # Lê até max_bytes bytes. Retorna uma String binária (possivelmente vazia
        # em caso de timeout) ou nil em caso de EOF. O timeout é em segundos.
        def read(_max_bytes = 1024, timeout: nil)
          raise UnsupportedError, "#{self.class.name} não suporta leitura"
        end

        # Lê exatamente count bytes ou levanta TimeoutError.
        def read_exact(count, timeout: 2.0)
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
          buffer = +"".b
          while buffer.bytesize < count
            remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            if remaining <= 0
              raise TimeoutError,
                    "Timeout aguardando #{count} byte(s) da impressora (recebidos #{buffer.bytesize})"
            end

            chunk = read(count - buffer.bytesize, timeout: remaining)
            if chunk.nil? || chunk.empty?
              raise TimeoutError,
                    "Timeout aguardando #{count} byte(s) da impressora (recebidos #{buffer.bytesize})"
            end

            buffer << chunk.b
          end
          buffer
        end

        def close; end

        def connected?
          false
        end
      end
    end
  end
end
