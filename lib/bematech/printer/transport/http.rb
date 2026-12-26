# frozen_string_literal: true

require "net/http"
require "openssl"
require "uri"

module Bematech
  class Printer
    module Transport
      # Cliente HTTP para o agente local de impressão (bematech-print-agent).
      #
      # O payload (bytes já renderizados em ESC/POS ou ESC/Bema) é enviado como
      # corpo binário via POST para a URL do agente.
      class Http < Base
        attr_reader :url, :printer_name

        def initialize(url:, printer: nil, token: nil, open_timeout: 2.0, read_timeout: 15.0, headers: {})
          super()
          @url = URI.parse(url.to_s)
          unless @url.is_a?(URI::HTTP)
            raise ValidationError, "URL inválida para o agente: #{url.inspect}"
          end

          @printer_name = printer&.to_s
          @token = token
          @open_timeout = open_timeout
          @read_timeout = read_timeout
          @headers = headers.transform_keys(&:to_s)
        end

        def write(bytes)
          data = bytes.to_s.b
          request = Net::HTTP::Post.new(@url)
          request["Content-Type"] = "application/octet-stream"
          request["X-Bematech-Printer"] = @printer_name if @printer_name
          request["X-Bematech-Token"] = @token if @token
          @headers.each { |key, value| request[key] = value }
          request.body = data

          response = Net::HTTP.start(
            @url.host, @url.port,
            use_ssl: @url.scheme == "https",
            open_timeout: @open_timeout,
            read_timeout: @read_timeout
          ) { |http| http.request(request) }

          unless response.is_a?(Net::HTTPSuccess)
            preview = response.body.to_s.dup.force_encoding(Encoding::UTF_8).scrub("?")[0, 300]
            raise ConnectionError, "Agente de impressão respondeu HTTP #{response.code}: #{preview}"
          end
          data.bytesize
        rescue ConnectionError
          raise
        rescue Timeout::Error, SystemCallError, SocketError, EOFError, IOError, OpenSSL::SSL::SSLError => e
          raise ConnectionError, "Falha ao contatar o agente de impressão em #{@url}: #{e.message}"
        end
      end
    end
  end
end
