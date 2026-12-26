# frozen_string_literal: true

require_relative "transport/base"
require_relative "transport/memory"
require_relative "transport/tcp"
require_relative "transport/spool"
require_relative "transport/serial"
require_relative "transport/http"

module Bematech
  class Printer
    # Transportes disponíveis para enviar bytes à impressora.
    module Transport
      TYPES = {
        tcp: Tcp,
        memory: Memory,
        spool: Spool,
        file: Spool,
        serial: Serial,
        http: Http,
        agent: Http
      }.freeze

      module_function

      # Transport.build(:tcp, host: "192.168.0.50", port: 9100)
      # Transport.build(type: :spool, path: "saida.bin")
      # Transport.build({ type: :spool, path: "saida.bin" })
      def build(type = nil, **options)
        if type.is_a?(Hash)
          options = type.merge(options)
          type = nil
        end
        type ||= options.delete(:type)
        raise ValidationError, "Tipo de transporte não informado" if type.nil?

        klass = TYPES[type.to_sym]
        unless klass
          raise ValidationError,
                "Transporte desconhecido: #{type.inspect}. Use um de: #{TYPES.keys.join(', ')}"
        end
        klass.new(**options)
      end

      # Converte um objeto em transporte: instância, hash com :type ou símbolo.
      def coerce(object, **options)
        case object
        when Base then object
        when Hash then build(**object, **options)
        when Symbol, String then build(object, **options)
        when nil then nil
        else
          raise ValidationError, "Transporte inválido: #{object.inspect}"
        end
      end
    end
  end
end
