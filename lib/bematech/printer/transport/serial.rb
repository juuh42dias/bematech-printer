# frozen_string_literal: true

require "rbconfig"

module Bematech
  class Printer
    module Transport
      # Comunicação com impressoras conectadas via serial (RS-232) ou emulador de
      # porta serial USB (ex.: /dev/ttyUSB0, /dev/tty.usbserial, COM3).
      #
      # Em sistemas POSIX (Linux/macOS) a porta é configurada com `stty` antes de
      # ser aberta (baudrate, bits de dados, paridade, stop bits e fluxo). No
      # Windows a porta é aberta diretamente (configure-a previamente, se
      # necessário, ou prefira Ethernet/agente local).
      class Serial < Base
        attr_reader :path, :baud

        def initialize(path:, baud: 9600, data_bits: 8, stop_bits: 1, parity: :none,
                       flow_control: :none, read_timeout: 2.0, configure: true)
          super()
          raise ValidationError, "path é obrigatório" if path.to_s.strip.empty?

          @path = path.to_s
          @baud = Integer(baud)
          @data_bits = Integer(data_bits)
          @stop_bits = Integer(stop_bits)
          @parity = parity.to_sym
          @flow_control = flow_control.to_sym
          @read_timeout = read_timeout
          @configure = configure
          @io = nil
          @mutex = Mutex.new
        end

        def write(bytes)
          data = bytes.to_s.b
          @mutex.synchronize do
            io = open_port!
            write_all(io, data)
          end
          data.bytesize
        rescue ConnectionError, TimeoutError
          close
          raise
        rescue SystemCallError, IOError => e
          close
          raise ConnectionError, "Falha ao escrever na porta serial #{@path}: #{e.message}"
        end

        def read(max_bytes = 1024, timeout: @read_timeout)
          @mutex.synchronize do
            io = open_port!
            wait = timeout.nil? ? @read_timeout : timeout
            read_some(io, max_bytes, wait)
          end
        rescue ConnectionError, TimeoutError
          raise
        rescue SystemCallError, IOError => e
          close
          raise ConnectionError, "Falha ao ler da porta serial #{@path}: #{e.message}"
        end

        def close
          @mutex.synchronize { close_io }
        end

        def connected?
          @mutex.synchronize { !@io.nil? && !@io.closed? }
        end

        # Monta os argumentos do stty (exposto para testes e diagnóstico).
        def stty_arguments
          settings = [@baud.to_s, data_bits_flag, @stop_bits == 2 ? "cstopb" : "-cstopb"]
          settings << case @parity
                      when :none then "-parenb"
                      when :even then "parenb -parodd"
                      when :odd then "parenb parodd"
                      else raise ValidationError, "Paridade inválida: #{@parity.inspect} (use :none, :even ou :odd)"
                      end
          settings << case @flow_control
                      when :none then "-crtscts -ixon -ixoff"
                      when :rts_cts, :hardware then "crtscts -ixon -ixoff"
                      when :xon_xoff, :software then "-crtscts ixon ixoff"
                      else
                        raise ValidationError,
                              "Controle de fluxo inválido: #{@flow_control.inspect} " \
                              "(use :none, :rts_cts, :hardware, :xon_xoff ou :software)"
                      end
          settings + ["raw", "-echo"]
        end

        private

        def data_bits_flag
          case @data_bits
          when 5 then "cs5"
          when 6 then "cs6"
          when 7 then "cs7"
          when 8 then "cs8"
          else raise ValidationError, "data_bits inválido: #{@data_bits} (use 5..8)"
          end
        end

        def windows?
          RbConfig::CONFIG["host_os"] =~ /mswin|mingw|cygwin/i
        end

        def open_port!
          return @io if @io && !@io.closed?

          @io = ::File.open(@path, "r+b")
          @io.sync = true
          configure_port! if @configure && !windows?
          @io
        rescue ConnectionError
          close_io
          raise
        rescue SystemCallError => e
          close_io
          raise ConnectionError, "Não foi possível abrir a porta serial #{@path}: #{e.message}"
        end

        def close_io
          @io&.close
        rescue IOError, SystemCallError
          nil
        ensure
          @io = nil
        end

        def configure_port!
          flag = RbConfig::CONFIG["host_os"] =~ /darwin/i ? "-f" : "-F"
          args = ["stty", flag, @path] + stty_arguments.flat_map(&:split)
          success = system(*args, out: ::File::NULL, err: ::File::NULL)
          return if success

          raise ConnectionError,
                "Não foi possível configurar a porta serial #{@path} com stty " \
                "(verifique se o dispositivo existe e as permissões de acesso)"
        end

        def write_all(io, data)
          offset = 0
          total = data.bytesize
          while offset < total
            chunk = data.byteslice(offset, 4096)
            begin
              written = io.write_nonblock(chunk, exception: false)
            rescue IO::WaitWritable
              written = :wait_writable
            end
            case written
            when :wait_writable
              ready = IO.select(nil, [io], nil, 10)
              raise TimeoutError, "Timeout ao escrever na porta serial #{@path}" if ready.nil?
            when :wait_readable
              ready = IO.select([io], nil, nil, 10)
              raise TimeoutError, "Timeout ao escrever na porta serial #{@path}" if ready.nil?
            else
              offset += written
            end
          end
        end

        def read_some(io, max_bytes, timeout)
          loop do
            result = io.read_nonblock(max_bytes, exception: false)
            case result
            when :wait_readable
              ready = IO.select([io], nil, nil, timeout)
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
