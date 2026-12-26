# frozen_string_literal: true

module Bematech
  class Printer
    # Erro base da gem.
    class Error < StandardError; end

    # Falha ao conectar ou enviar dados à impressora/agente.
    class ConnectionError < Error; end

    # Tempo esgotado aguardando resposta da impressora.
    class TimeoutError < ConnectionError; end

    # Resposta fora do esperado (checksum, enquadramento, etc.).
    class ProtocolError < Error; end

    # Recurso não suportado pelo protocolo, modelo ou modo selecionado.
    class UnsupportedError < Error; end

    # Parâmetro inválido informado pelo chamador.
    class ValidationError < Error; end

    # Erro retornado pela impressora fiscal (protocolo ESC-ECF).
    class FiscalError < Error
      attr_reader :category, :reason, :command, :ret

      def initialize(message = nil, category: nil, reason: nil, command: nil, ret: nil)
        @category = category
        @reason = reason
        @command = command
        @ret = ret
        super(message || "Erro fiscal (categoria=#{category.inspect}, motivo=#{reason.inspect})")
      end
    end
  end
end
