# frozen_string_literal: true

require "optparse"
require "uri"

module Bematech
  class Printer
    # Interface de linha de comando (bematech-printer) e servidor do agente
    # local (bematech-print-agent).
    module CLI
      module_function

      def run(argv, out: $stdout, err: $stderr)
        args = argv.dup
        command = args.shift
        case command
        when nil, "-h", "--help", "help"
          out.puts(help)
          0
        when "-v", "--version", "version"
          out.puts("bematech-printer #{VERSION}")
          0
        when "models"
          print_models(out)
          0
        when "demo"
          cmd_demo(args, out, err)
        when "text"
          cmd_text(args, out, err)
        when "status"
          cmd_status(args, out, err)
        when "raw"
          cmd_raw(args, out, err)
        when "fiscal-capture"
          cmd_fiscal_capture(args, out, err)
        else
          err.puts "Comando desconhecido: #{command}"
          err.puts help
          1
        end
      rescue Error, OptionParser::ParseError, SystemCallError => e
        err.puts "Erro: #{e.message}"
        1
      end

      def help
        <<~HELP
          bematech-printer #{VERSION} — impressoras térmicas e fiscais Bematech

          Uso: bematech-printer COMANDO [opções]

          Comandos:
            models            Lista os modelos/perfis suportados
            demo              Gera/imprime um recibo de demonstração
            text TEXTO...     Imprime texto simples (uma linha por argumento)
            status            Consulta o status estendido (GS F8h 31)
            raw HEX           Envia bytes crus em hexadecimal (ex.: "1B 40 41 0A")
            fiscal-capture G [I]  Executa a Captura Eletrônica de Dados (ESC-ECF)
            version           Mostra a versão
            help              Mostra esta ajuda

          Conexão (para demo, text, status, raw):
            --host HOST            Impressora em rede (TCP; porta padrão 9100)
            --port PORT            Porta TCP
            --serial PATH          Porta serial (/dev/ttyUSB0, COM3...)
            --baud N               Baudrate serial (padrão: 9600)
            --spool PATH           Grava os bytes em arquivo/dispositivo
            --agent URL            Envia para um agente local (POST /print)
            --token TOKEN          Token do agente (X-Bematech-Token)
            --printer NAME         Nome da impressora no agente
            --model MODEL          Modelo (padrão: mp_4200_th)
            --mode MODE            esc_pos ou esc_bema (padrão do modelo)
            --code-page PAGE       cp850 (padrão), cp860, cp437, cp858, cp866, cp864, utf8
            --columns N            Colunas do recibo
            --[no-]switch-mode     Troca temporária de modo antes do reset (padrão: sim)

          Exemplos:
            bematech-printer demo --host 192.168.0.50
            bematech-printer demo --out recibo.bin --mode esc_bema
            bematech-printer text "Olá, PDV!" "Segunda linha" --serial /dev/ttyUSB0 --cut
            bematech-printer status --host 192.168.0.50
            bematech-printer raw "1B 40 53 61 63 6F 6C 61 0A" --spool /tmp/saida.bin
            bematech-printer fiscal-capture 4 0 --serial /dev/ttyUSB0 --baud 115200

          Agente local:
            bematech-print-agent --help
        HELP
      end

      def print_models(out)
        out.puts format("%-20s %-9s %-8s %-7s %s", "MODELO", "COLUNAS", "PONTOS", "MODOS", "DESCRIÇÃO")
        Models::SPECS.each do |key, spec|
          out.puts format(
            "%-20s %-9d %-8d %-7s %s",
            key, spec[:columns], spec[:max_dots], spec[:modes].join("/"), spec[:name]
          )
        end
      end

      def cmd_demo(args, out, _err)
        opts = {}
        parser = OptionParser.new do |p|
          p.banner = "Uso: bematech-printer demo [opções]"
          add_connection_options(p, opts)
          p.on("--out FILE", "Grava os bytes em FILE (use - para stdout) em vez de imprimir") { |v| opts[:out] = v }
          p.on("-h", "--help", "Mostra esta ajuda") do
            out.puts p
            return 0
          end
        end
        parser.parse!(args)

        printer = build_printer(opts, allow_memory: !opts[:out].nil?)
        receipt = Demo.receipt(columns: printer.columns)

        if opts[:out]
          bytes = printer.render { |builder| receipt.apply(builder) }
          if opts[:out] == "-"
            out.binmode if out.respond_to?(:binmode)
            out.write(bytes)
            out.flush if out.respond_to?(:flush)
          else
            ::File.binwrite(opts[:out], bytes)
            out.puts "Recibo gravado em #{opts[:out]} (#{bytes.bytesize} bytes)."
          end
        else
          written = printer.print(receipt)
          out.puts "Recibo de demonstração enviado (#{written} bytes)."
        end
        0
      end

      def cmd_text(args, out, _err)
        opts = {}
        parser = OptionParser.new do |p|
          p.banner = "Uso: bematech-printer text TEXTO... [opções]"
          add_connection_options(p, opts)
          p.on("--[no-]cut", "Corta o papel após o texto (padrão: não)") { |v| opts[:cut] = v }
          p.on("-h", "--help", "Mostra esta ajuda") do
            out.puts p
            return 0
          end
        end
        parser.parse!(args)
        if args.empty?
          out.puts parser
          return 1
        end

        printer = build_printer(opts)
        written = printer.print do |b|
          b.reset
          args.each { |line| b.line(line) }
          b.feed(2)
          b.cut(feed: 2) if opts[:cut]
        end
        out.puts "#{written} bytes enviados."
        0
      end

      def cmd_status(args, out, _err)
        opts = {}
        parser = OptionParser.new do |p|
          p.banner = "Uso: bematech-printer status [opções]"
          add_connection_options(p, opts)
          p.on("--timeout SEGUNDOS", Float, "Timeout da consulta (padrão: 2.0)") { |v| opts[:timeout] = v }
          p.on("-h", "--help", "Mostra esta ajuda") do
            out.puts p
            return 0
          end
        end
        parser.parse!(args)

        printer = build_printer(opts)
        st = printer.status(timeout: opts[:timeout] || 2.0)
        out.puts "Online:          #{st.online?}"
        out.puts "OK:              #{st.ok?}"
        out.puts "Buffer vazio:    #{st.buffer_empty?} (ocupado: #{st.busy?})"
        out.puts "Pouco papel:     #{st.paper_low?}"
        out.puts "Sem papel:       #{st.paper_out?}"
        out.puts "Tampa aberta:    #{st.cover_open?}"
        out.puts "Gaveta aberta:   #{st.drawer_open?}"
        out.puts "Erro:            #{st.error?} (recuperável: #{st.recoverable_error?}, não recuperável: #{st.non_recoverable_error?})"
        out.puts "Guilhotina:      ausente=#{st.cutter_absent?} erro=#{st.cutter_error?}"
        out.puts "Cabeçote quente: #{st.head_overheated?}"
        out.puts "Conjunto ativo:  #{st.command_set}"
        out.puts "Firmware:        #{st.firmware}"
        out.puts "Bytes:           #{st.raw.unpack1('H*').upcase}"
        0
      end

      def cmd_raw(args, out, _err)
        opts = {}
        parser = OptionParser.new do |p|
          p.banner = "Uso: bematech-printer raw HEX [opções]"
          add_connection_options(p, opts)
          p.on("-h", "--help", "Mostra esta ajuda") do
            out.puts p
            return 0
          end
        end
        parser.parse!(args)

        hex = args.join(" ").gsub(/0x/i, "").gsub(/\\x/i, "").gsub(/[\s,;:]/, "")
        raise ValidationError, "Informe os bytes em hexadecimal (ex.: \"1B 40 41 0A\")" if hex.empty?
        raise ValidationError, "Hex inválido: quantidade ímpar de dígitos" if hex.length.odd?
        raise ValidationError, "Hex inválido: use apenas 0-9 e A-F" unless hex.match?(/\A[0-9a-fA-F]+\z/)

        bytes = [hex].pack("H*")
        printer = build_printer(opts)
        written = printer.print(bytes)
        out.puts "#{written} bytes enviados."
        0
      end

      def cmd_fiscal_capture(args, out, _err)
        opts = {}
        parser = OptionParser.new do |p|
          p.banner = "Uso: bematech-printer fiscal-capture GRUPO [ÍNDICE] [opções]"
          p.on("--serial PATH", "Porta serial da impressora fiscal") { |v| opts[:serial] = v }
          p.on("--baud N", Integer, "Baudrate serial (padrão: 9600)") { |v| opts[:baud] = v }
          p.on("--host HOST", "Impressora fiscal em rede (TCP)") { |v| opts[:host] = v }
          p.on("--port PORT", Integer, "Porta TCP (padrão: 9100)") { |v| opts[:port] = v }
          p.on("--timeout SEGUNDOS", Float, "Timeout (padrão: 15.0)") { |v| opts[:timeout] = v }
          p.on("-h", "--help", "Mostra esta ajuda") do
            out.puts p
            return 0
          end
        end
        parser.parse!(args)
        raise ValidationError, "Informe o grupo da captura (ex.: 4 para totalizadores gerais)" if args.empty?

        group = Integer(args[0], exception: false)
        raise ValidationError, "Grupo inválido: #{args[0].inspect}" if group.nil?

        index = args[1].nil? ? 0 : Integer(args[1], exception: false)
        raise ValidationError, "Índice inválido: #{args[1].inspect}" if index.nil?

        transport = transport_spec(opts)
        raise ValidationError, "Informe --serial ou --host" if transport.nil?

        fiscal = Fiscal.new(transport: transport, timeout: opts[:timeout] || 15.0)
        out.puts fiscal.capture(group: group, index: index)
        0
      ensure
        fiscal&.close
      end

      # ---- agente local -------------------------------------------------------

      def run_agent(argv, out: $stdout, err: $stderr)
        opts = { bind: "127.0.0.1", port: 9101, printers: {}, origins: [] }
        parser = OptionParser.new do |p|
          p.banner = "Uso: bematech-print-agent --printer NAME=TARGET [opções]"
          p.on("--bind HOST", "Endereço de escuta (padrão: 127.0.0.1)") { |v| opts[:bind] = v }
          p.on("--port PORT", Integer, "Porta HTTP (padrão: 9101)") { |v| opts[:port] = v }
          p.on("--printer NAME=TARGET", "Impressora (repetível). Ex.: caixa1=192.168.0.50:9100, " \
                                        "caixa2=/dev/ttyUSB0, caixa3=serial:///dev/ttyUSB0?baud=9600, " \
                                        "caixa4=spool:///tmp/saida.bin") do |value|
            name, target = value.split("=", 2)
            if name.to_s.strip.empty? || target.to_s.strip.empty?
              raise OptionParser::InvalidArgument, "--printer espera NAME=TARGET"
            end
            opts[:printers][name.strip] = parse_target(target)
          end
          p.on("--default NAME", "Impressora usada quando nenhuma for informada") { |v| opts[:default] = v }
          p.on("--token TOKEN", "Exige o cabeçalho X-Bematech-Token") { |v| opts[:token] = v }
          p.on("--allow-origin ORIGIN", "Origem CORS permitida (repetível; padrão: *)") { |v| opts[:origins] << v }
          p.on("--max-body BYTES", Integer, "Tamanho máximo do corpo em bytes") { |v| opts[:max_body] = v }
          p.on("--quiet", "Não exibe logs") { opts[:quiet] = true }
          p.on("--version", "Mostra a versão") do
            out.puts "bematech-print-agent #{VERSION}"
            return 0
          end
          p.on("-h", "--help", "Mostra esta ajuda") do
            out.puts p
            return 0
          end
        end
        parser.parse!(argv)

        if opts[:printers].empty?
          raise ValidationError, "Informe ao menos uma impressora com --printer NAME=TARGET"
        end

        agent_options = {
          printers: opts[:printers],
          default: opts[:default],
          token: opts[:token],
          allowed_origins: opts[:origins].empty? ? ["*"] : opts[:origins]
        }
        agent_options[:max_body_bytes] = opts[:max_body] if opts[:max_body]
        agent = Agent.new(**agent_options)
        server = Agent::Server.new(
          app: agent, host: opts[:bind], port: opts[:port], quiet: opts[:quiet] || false,
          logger: ->(message) { out.puts(message) }
        )

        %w[INT TERM].each do |signal|
          trap(signal) { Thread.new { server.stop } }
        end

        unless opts[:quiet]
          out.puts "#{Agent::SERVICE_NAME} #{VERSION} em http://#{opts[:bind]}:#{opts[:port]} " \
                   "(impressoras: #{agent.printer_names.join(', ')})"
          out.flush if out.respond_to?(:flush)
        end
        server.start
        agent.close
        0
      rescue Error, OptionParser::ParseError => e
        err.puts "Erro: #{e.message}"
        1
      end

      # Converte um alvo textual em opções de transporte:
      #   tcp://host:port | host:port | host
      #   serial:///dev/ttyUSB0?baud=9600 | /dev/ttyUSB0 | COM3
      #   spool:///caminho/arquivo.bin | file:///caminho/arquivo.bin
      def parse_target(target)
        value = target.to_s.strip
        case value
        when %r{\Atcp://(.*)\z}i
          parse_tcp_target(Regexp.last_match(1))
        when %r{\Aserial://(.*)\z}i
          parse_serial_target(Regexp.last_match(1))
        when %r{\A(?:spool|file)://(.*)\z}i
          path = Regexp.last_match(1)
          raise ValidationError, "Caminho de spool inválido: #{target.inspect}" if path.empty?

          { type: :spool, path: path }
        when /\ACOM\d+\z/i, %r{\A/}
          { type: :serial, path: value, baud: 9600 }
        else
          parse_tcp_target(value)
        end
      end

      def parse_tcp_target(value)
        host, port = value.split(":", 2)
        raise ValidationError, "Host inválido: #{value.inspect}" if host.to_s.empty?

        port_number =
          if port.nil? || port.empty?
            9100
          else
            Integer(port, exception: false)
          end
        if port_number.nil? || !(1..65_535).cover?(port_number)
          raise ValidationError, "Porta TCP inválida: #{port.inspect}"
        end

        { type: :tcp, host: host, port: port_number }
      end

      def parse_serial_target(value)
        path, query = value.split("?", 2)
        raise ValidationError, "Caminho serial inválido: #{value.inspect}" if path.to_s.empty?

        params = query ? URI.decode_www_form(query).to_h : {}
        options = { type: :serial, path: path, baud: (params["baud"] || 9600).to_i }
        options[:data_bits] = params["data_bits"].to_i if params["data_bits"]
        options[:stop_bits] = params["stop_bits"].to_i if params["stop_bits"]
        options[:parity] = params["parity"].to_sym if params["parity"]
        options[:flow_control] = params["flow_control"].to_sym if params["flow_control"]
        options
      end

      def add_connection_options(parser, opts)
        parser.on("--model MODEL", "Modelo (padrão: mp_4200_th)") { |v| opts[:model] = v }
        parser.on("--mode MODE", "Modo: esc_pos ou esc_bema (padrão do modelo)") { |v| opts[:mode] = v.to_sym }
        parser.on("--code-page PAGE", "Página de código (padrão: cp850)") { |v| opts[:code_page] = v }
        parser.on("--columns N", Integer, "Colunas do recibo (padrão do modelo)") { |v| opts[:columns] = v }
        parser.on("--host HOST", "Impressora em rede (TCP)") { |v| opts[:host] = v }
        parser.on("--port PORT", Integer, "Porta TCP (padrão: 9100)") { |v| opts[:port] = v }
        parser.on("--serial PATH", "Porta serial (ex.: /dev/ttyUSB0, COM3)") { |v| opts[:serial] = v }
        parser.on("--baud N", Integer, "Baudrate serial (padrão: 9600)") { |v| opts[:baud] = v }
        parser.on("--spool PATH", "Arquivo/dispositivo de saída") { |v| opts[:spool] = v }
        parser.on("--agent URL", "URL do agente local de impressão") { |v| opts[:agent] = v }
        parser.on("--token TOKEN", "Token do agente (X-Bematech-Token)") { |v| opts[:token] = v }
        parser.on("--printer NAME", "Nome da impressora no agente") { |v| opts[:printer] = v }
        parser.on("--[no-]switch-mode", "Envia troca temporária de modo antes do reset (padrão: sim)") do |v|
          opts[:switch] = v
        end
      end

      def transport_spec(opts)
        if opts[:host]
          { type: :tcp, host: opts[:host], port: opts[:port] || 9100 }
        elsif opts[:serial]
          { type: :serial, path: opts[:serial], baud: opts[:baud] || 9600 }
        elsif opts[:spool]
          { type: :spool, path: opts[:spool] }
        elsif opts[:agent]
          { type: :http, url: opts[:agent], printer: opts[:printer], token: opts[:token] }
        end
      end

      def build_printer(opts, allow_memory: false)
        transport = transport_spec(opts)
        transport = :memory if transport.nil? && allow_memory
        Printer.new(
          model: opts[:model] || :mp_4200_th,
          mode: opts[:mode],
          code_page: opts[:code_page] || :cp850,
          columns: opts[:columns],
          switch_mode: opts.fetch(:switch, true),
          transport: transport
        )
      end
    end
  end
end
