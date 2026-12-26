# frozen_string_literal: true

require "socket"

module Bematech
  class Printer
    module Transport
      # Envia bytes crus para impressoras com interface Ethernet/Wi-Fi (porta 9100
      # por padrão, a mesma usada por impressoras térmicas em modo raw/JetDirect).
      class Tcp < Base
        attr_reader :host, :port

        def initialize(host:, port: 9100, connect_timeout: 3.0, write_timeout: 10.0, read_timeout: 2.0)
          super()
          raise ValidationError, "host é obrigatório" if host.to_s.strip.empty?

          @host = host.to_s
          @port = Integer(port)
          @connect_timeout = connect_timeout
          @write_timeout = write_timeout
          @read_timeout = read_timeout
          @socket = nil
          @mutex = Mutex.new
        end

        def write(bytes)
          data = bytes.to_s.b
          @mutex.synchronize do
            sock = connect!
            write_all(sock, data)
          end
          data.bytesize
        rescue ConnectionError, TimeoutError
          close
          raise
        rescue SystemCallError, IOError, SocketError => e
          close
          raise ConnectionError, "Falha ao enviar dados para #{@host}:#{@port}: #{e.message}"
        end

        def read(max_bytes = 1024, timeout: @read_timeout)
          @mutex.synchronize do
            sock = connect!
            wait = timeout.nil? ? @read_timeout : timeout
            read_some(sock, max_bytes, wait)
          end
        rescue ConnectionError, TimeoutError
          raise
        rescue SystemCallError, IOError, SocketError => e
          close
          raise ConnectionError, "Falha ao ler de #{@host}:#{@port}: #{e.message}"
        end

        def close
          @mutex.synchronize do
            @socket&.close
          rescue IOError, SystemCallError
            nil
          ensure
            @socket = nil
          end
        end

        def connected?
          @mutex.synchronize { !@socket.nil? && !@socket.closed? }
        end

        private

        def connect!
          return @socket if @socket && !@socket.closed?

          @socket = Socket.tcp(@host, @port, connect_timeout: @connect_timeout)
          @socket.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY, 1)
          @socket
        rescue Errno::ETIMEDOUT
          raise TimeoutError, "Timeout ao conectar em #{@host}:#{@port}"
        rescue SystemCallError, SocketError => e
          raise ConnectionError, "Não foi possível conectar em #{@host}:#{@port}: #{e.message}"
        end

        def write_all(sock, data)
          offset = 0
          total = data.bytesize
          while offset < total
            chunk = data.byteslice(offset, 16_384)
            result = sock.write_nonblock(chunk, exception: false)
            case result
            when :wait_writable
              ready = IO.select(nil, [sock], nil, @write_timeout)
              raise TimeoutError, "Timeout ao enviar dados para #{@host}:#{@port}" if ready.nil?
            when :wait_readable
              ready = IO.select([sock], nil, nil, @write_timeout)
              raise TimeoutError, "Timeout ao enviar dados para #{@host}:#{@port}" if ready.nil?
            else
              offset += result
            end
          end
        end

        def read_some(sock, max_bytes, timeout)
          loop do
            result = sock.read_nonblock(max_bytes, exception: false)
            case result
            when :wait_readable
              ready = IO.select([sock], nil, nil, timeout)
              return "".b if ready.nil?
            when nil
              return nil
            else
              return result.b
            end
          end
        end
      end
    end
  end
end
