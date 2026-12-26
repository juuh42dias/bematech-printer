# frozen_string_literal: true

require "json"
require "time"
require "uri"
require_relative "agent/server"

module Bematech
  class Printer
    # Agente local de impressão compatível com Rack.
    #
    # Roda na máquina do caixa (onde a impressora está conectada via USB,
    # serial ou rede local) e expõe uma API HTTP simples para receber bytes
    # ESC/POS ou ESC/Bema já renderizados pelo sistema web:
    #
    #   POST /print            corpo binário = bytes de impressão
    #                          impressora via ?printer=nome, cabeçalho
    #                          X-Bematech-Printer ou a impressora padrão
    #   GET  /health           lista impressoras configuradas
    #
    # Segurança: escuta apenas 127.0.0.1 por padrão, aceita --token
    # (cabeçalho X-Bematech-Token) e restringe origens CORS com --allow-origin.
    #
    #   agent = Bematech::Printer::Agent.new(
    #     printers: {
    #       "caixa1" => { type: :tcp, host: "192.168.0.50", port: 9100 },
    #       "caixa2" => printer_serial
    #     },
    #     default: "caixa1",
    #     token: "segredo",
    #     allowed_origins: ["https://pdv.minhaempresa.com.br"]
    #   )
    #   agent.call(rack_env) # => [status, headers, body]
    class Agent
      SERVICE_NAME = "bematech-print-agent"
      MAX_BODY_BYTES = 5 * 1024 * 1024

      attr_reader :default_printer, :allowed_origins, :printer_names

      def initialize(printers: {}, default: nil, token: nil, allowed_origins: ["*"],
                     max_body_bytes: MAX_BODY_BYTES)
        @printers = {}
        printers.each { |name, target| @printers[name.to_s] = target }
        @printer_names = @printers.keys
        @default_printer = (default || (@printers.size == 1 ? @printers.keys.first : nil))&.to_s
        if @default_printer && !@printers.key?(@default_printer)
          raise ValidationError, "Impressora padrão #{@default_printer.inspect} não está configurada"
        end

        @token = token&.to_s
        @allowed_origins = Array(allowed_origins).map(&:to_s)
        @allowed_origins = ["*"] if @allowed_origins.empty?
        @max_body_bytes = Integer(max_body_bytes)
        @transports = {}
        @mutex = Mutex.new
      end

      # Interface Rack: app.call(env) => [status, headers, body].
      def call(env)
        method = env["REQUEST_METHOD"].to_s.upcase
        path = env["PATH_INFO"].to_s
        origin = env["HTTP_ORIGIN"]

        if origin && !origin_allowed?(origin)
          cors = cors_headers(nil)
          return json_response(403, cors, ok: false, error: "origem não permitida: #{origin}")
        end

        cors = cors_headers(origin)

        return [204, cors.merge("content-length" => "0"), []] if method == "OPTIONS"

        case [method, path]
        when ["GET", "/health"], ["GET", "/"]
          json_response(200, cors, ok: true, service: SERVICE_NAME, version: VERSION,
                                     default_printer: @default_printer, printers: @printer_names)
        when ["POST", "/print"]
          handle_print(env, cors)
        else
          json_response(404, cors, ok: false, error: "rota não encontrada: #{method} #{path}")
        end
      rescue StandardError => e
        json_response(500, {}, ok: false, error: "erro interno: #{e.class}: #{e.message}")
      end

      # Monta o objeto de transporte para uma impressora configurada.
      def transport_for(name)
        target = @printers[name.to_s]
        raise ValidationError, "Impressora não configurada: #{name.inspect}" if target.nil?

        @mutex.synchronize do
          @transports[name.to_s] ||= build_transport(target)
        end
      end

      def close
        @transports.each_value do |transport|
          transport.close if transport.respond_to?(:close)
        end
        @transports.clear
      end

      private

      def handle_print(env, cors)
        return unauthorized(cors) unless authorized?(env)

        name = requested_printer(env)
        if name.nil? || name.empty?
          if @printers.empty?
            return json_response(503, cors, ok: false, error: "nenhuma impressora configurada no agente")
          elsif @default_printer.nil?
            return json_response(400, cors, ok: false,
                                       error: "informe a impressora (?printer=nome ou cabeçalho X-Bematech-Printer)",
                                       printers: @printer_names)
          else
            name = @default_printer
          end
        end

        unless @printers.key?(name)
          return json_response(404, cors, ok: false, error: "impressora desconhecida: #{name}",
                                             printers: @printer_names)
        end

        body = read_body(env)
        return json_response(413, cors, ok: false, error: "corpo excede #{@max_body_bytes} bytes") if body == :too_large
        return json_response(400, cors, ok: false, error: "corpo vazio: envie os bytes de impressão") if body.empty?

        begin
          written = transport_for(name).write(body)
          json_response(200, cors, ok: true, printer: name, bytes: written)
        rescue Error => e
          json_response(502, cors, ok: false, error: e.message, printer: name)
        end
      end

      def authorized?(env)
        return true if @token.nil? || @token.empty?

        env["HTTP_X_BEMATECH_TOKEN"].to_s == @token
      end

      def unauthorized(cors)
        cors = cors.merge("www-authenticate" => "X-Bematech-Token")
        json_response(401, cors, ok: false, error: "token inválido ou ausente (cabeçalho X-Bematech-Token)")
      end

      def requested_printer(env)
        header = env["HTTP_X_BEMATECH_PRINTER"]
        return header.to_s.strip unless header.nil? || header.to_s.strip.empty?

        query = env["QUERY_STRING"].to_s
        return nil if query.empty?

        params = URI.decode_www_form(query).to_h
        value = params["printer"]
        value.nil? || value.strip.empty? ? nil : value.strip
      rescue ArgumentError
        nil
      end

      def read_body(env)
        input = env["rack.input"]
        return +"".b if input.nil?

        data = input.read(@max_body_bytes + 1)
        return :too_large if data && data.bytesize > @max_body_bytes

        (data || +"".b).b
      end

      def build_transport(target)
        case target
        when Transport::Base then target
        when Printer then target.transport
        when Hash then Transport.build(**target)
        when Symbol, String then Transport.build(target)
        else
          return target if target.respond_to?(:write)

          raise ValidationError, "Alvo de impressora inválido: #{target.inspect}"
        end
      end

      def origin_allowed?(origin)
        @allowed_origins.include?("*") || @allowed_origins.include?(origin.to_s)
      end

      def cors_headers(origin)
        headers = {
          "access-control-allow-methods" => "GET, POST, OPTIONS",
          "access-control-allow-headers" => "Content-Type, X-Bematech-Printer, X-Bematech-Token",
          "access-control-max-age" => "600"
        }
        if @allowed_origins.include?("*")
          headers["access-control-allow-origin"] = "*"
        elsif origin && @allowed_origins.include?(origin.to_s)
          headers["access-control-allow-origin"] = origin.to_s
          headers["vary"] = "Origin"
        end
        headers
      end

      def json_response(status, headers, payload)
        body = JSON.generate(payload).b
        merged = headers.merge(
          "content-type" => "application/json; charset=utf-8",
          "content-length" => body.bytesize.to_s
        )
        [status, merged, [body]]
      end
    end
  end
end
