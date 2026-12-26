# frozen_string_literal: true

require "json"
require "socket"
require "stringio"
require "time"
require "uri"

module Bematech
  class Printer
    class Agent
      # Servidor HTTP/1.1 mínimo (sem dependências externas) para rodar o
      # Agent na máquina do caixa. Cada conexão é tratada em uma thread e
      # fechada após a resposta (Connection: close).
      class Server
        REASONS = {
          200 => "OK", 201 => "Created", 204 => "No Content", 400 => "Bad Request",
          401 => "Unauthorized", 403 => "Forbidden", 404 => "Not Found", 405 => "Method Not Allowed",
          413 => "Payload Too Large", 500 => "Internal Server Error", 502 => "Bad Gateway",
          503 => "Service Unavailable"
        }.freeze

        attr_reader :host, :port, :app

        def initialize(app:, host: "127.0.0.1", port: 9101, quiet: false, logger: nil)
          @app = app
          @host = host.to_s
          @port = Integer(port)
          @quiet = quiet
          @logger = logger
          @server = nil
          @running = false
          @threads = []
        end

        # Inicia o servidor e bloqueia até #stop ser chamado.
        def start
          @server = TCPServer.new(@host, @port)
          @port = @server.addr[1]
          @running = true

          while @running
            begin
              socket = @server.accept
            rescue IOError, Errno::EBADF, Errno::EINVAL
              break
            end
            thread = Thread.new(socket) { |client| handle_connection(client) }
            @threads << thread
            @threads.reject! { |t| !t.alive? }
          end
        ensure
          @running = false
          begin
            @server&.close
          rescue IOError, SystemCallError
            nil
          end
        end

        # Solicita a parada do servidor (pode ser chamado de outra thread ou
        # de um handler de sinal).
        def stop
          @running = false
          @server&.close
        rescue IOError, SystemCallError
          nil
        end

        def running?
          @running
        end

        def log(message)
          return if @quiet

          if @logger
            @logger.call(message)
          else
            warn(message)
          end
        end

        private

        def handle_connection(socket)
          socket.binmode
          request_line = read_line(socket)
          return if request_line.nil? || request_line.empty?

          method, target, _version = request_line.split(" ", 3)
          headers = read_headers(socket)
          path, query = target.to_s.split("?", 2)
          body = read_body(socket, headers["content-length"].to_i)

          env = build_env(method, decode_path(path), query.to_s, headers, body, socket)
          status, response_headers, response_body = @app.call(env)

          payload = +"".b
          if response_body.respond_to?(:each)
            response_body.each { |chunk| payload << chunk.to_s.b }
          end
          response_body.close if response_body.respond_to?(:close)

          write_response(socket, status, response_headers, payload)
        rescue StandardError => e
          log "Erro ao processar requisição: #{e.class}: #{e.message}"
          begin
            write_response(socket, 500, { "content-type" => "application/json; charset=utf-8" },
                           JSON.generate(ok: false, error: "erro interno: #{e.message}").b)
          rescue StandardError
            nil
          end
        ensure
          begin
            socket.close
          rescue StandardError
            nil
          end
        end

        def read_line(socket)
          line = socket.gets("\n", 16_384)
          return nil if line.nil?

          line.sub(/\r?\n\z/, "")
        end

        def read_headers(socket)
          headers = {}
          100.times do
            line = read_line(socket)
            break if line.nil? || line.empty?

            key, value = line.split(":", 2)
            headers[key.to_s.strip.downcase] = value.to_s.strip if key
          end
          headers
        end

        def read_body(socket, length)
          return +"".b if length <= 0

          data = socket.read(length)
          (data || +"".b).b
        end

        def decode_path(path)
          value = path.to_s
          value.gsub(/%([0-9A-Fa-f]{2})/) { Regexp.last_match(1).to_i(16).chr }
               .force_encoding(Encoding::UTF_8)
        rescue StandardError
          path.to_s
        end

        def build_env(method, path, query, headers, body, socket)
          env = {
            "REQUEST_METHOD" => method.to_s,
            "SCRIPT_NAME" => "",
            "PATH_INFO" => path,
            "QUERY_STRING" => query,
            "SERVER_NAME" => @host,
            "SERVER_PORT" => @port.to_s,
            "SERVER_PROTOCOL" => "HTTP/1.1",
            "rack.version" => [1, 3],
            "rack.url_scheme" => "http",
            "rack.input" => StringIO.new(body),
            "rack.errors" => $stderr,
            "rack.multithread" => true,
            "rack.multiprocess" => false,
            "rack.run_once" => false
          }
          begin
            env["REMOTE_ADDR"] = socket.peeraddr&.last.to_s
          rescue StandardError
            nil
          end
          headers.each do |key, value|
            if key == "content-type"
              env["CONTENT_TYPE"] = value
            elsif key == "content-length"
              env["CONTENT_LENGTH"] = value
            else
              env["HTTP_#{key.upcase.tr('-', '_')}"] = value
            end
          end
          env
        end

        def write_response(socket, status, headers, body)
          code = status.to_i
          head = +"HTTP/1.1 #{code} #{REASONS.fetch(code, 'OK')}\r\n"
          out = {}
          (headers || {}).each { |key, value| out[key.to_s.downcase] = value.to_s }
          out["content-length"] = body.bytesize.to_s
          out["connection"] = "close"
          out["date"] ||= Time.now.utc.httpdate
          out.each { |key, value| head << "#{key}: #{value}\r\n" }
          head << "\r\n"
          socket.write(head)
          socket.write(body) unless body.empty?
        end
      end
    end
  end
end
