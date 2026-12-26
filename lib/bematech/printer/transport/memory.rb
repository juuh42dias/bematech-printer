# frozen_string_literal: true

module Bematech
  class Printer
    module Transport
      # Transporte em memória: acumula tudo o que foi escrito e permite enfileirar
      # respostas para simular o status ou a impressora fiscal em testes.
      class Memory < Base
        attr_reader :output, :chunks

        def initialize
          super
          @output = +"".b
          @chunks = []
          @input = +"".b
          @closed = false
        end

        def write(bytes)
          data = bytes.to_s.b
          @output << data
          @chunks << data
          data.bytesize
        end

        def read(max_bytes = 1024, timeout: nil)
          return "".b if @input.empty?

          chunk = @input.byteslice(0, max_bytes)
          @input = @input.byteslice(chunk.bytesize..) || +"".b
          chunk
        end

        # Enfileira bytes que serão devolvidos por #read (simula a impressora).
        def stub_read(bytes)
          @input << bytes.to_s.b
          self
        end

        def clear!
          @output = +"".b
          @chunks = []
          @input = +"".b
          self
        end

        def close
          @closed = true
        end

        def connected?
          !@closed
        end
      end
    end
  end
end
