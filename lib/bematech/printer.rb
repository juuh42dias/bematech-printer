# frozen_string_literal: true

require_relative "printer/version"
require_relative "printer/errors"
require_relative "printer/code_page"
require_relative "printer/models"
require_relative "printer/transport"
require_relative "printer/protocol/base"
require_relative "printer/protocol/esc_pos"
require_relative "printer/protocol/esc_bema"
require_relative "printer/image"
require_relative "printer/status"
require_relative "printer/receipt"

module Bematech
  # Cliente de impressão para impressoras térmicas Bematech.
  #
  #   printer = Bematech::Printer.new(
  #     model: :mp_4200_th,
  #     transport: { type: :tcp, host: "192.168.0.50", port: 9100 }
  #   )
  #
  #   printer.print do |b|
  #     b.reset
  #     b.align(:center).bold(true).text_size(2, 2).line("PADARIA DA JU")
  #     b.bold(false).text_size(1, 1).line("CNPJ: 12.345.678/0001-90")
  #     b.feed(2).cut(feed: 2)
  #   end
  #
  # Para recibos completos, use #receipt / #print_receipt com Receipt.
  class Printer
    attr_reader :model, :profile, :mode, :transport, :columns, :code_page

    def self.models
      Models::SPECS.map do |key, spec|
        { key: key, name: spec[:name], columns: spec[:columns], max_dots: spec[:max_dots],
          modes: spec[:modes], default_mode: spec[:default_mode], features: spec[:features] }
      end
    end

    def initialize(model: :mp_4200_th, transport: nil, mode: nil, protocol: nil, code_page: :cp850,
                   columns: nil, switch_mode: true, features: {}, host: nil, port: 9100,
                   **transport_options)
      @model, @profile = Models.resolve(model)
      @mode = (mode || protocol || @profile[:default_mode]).to_sym
      unless @profile[:modes].include?(@mode)
        raise ValidationError,
              "Modo #{@mode.inspect} não suportado por #{@model} (modos: #{@profile[:modes].join(', ')})"
      end

      @columns = Integer(columns || @profile[:columns])
      raise ValidationError, "columns deve ser maior que zero" unless @columns.positive?

      @code_page = CodePage.normalize(code_page)
      @switch_mode = switch_mode
      @features = @profile[:features].merge(features.transform_keys(&:to_sym))
      @transport = resolve_transport(transport, host, port, transport_options)
    end

    # Cria um novo construtor de protocolo (buffer de comandos) configurado
    # para este modelo/modo/página de código.
    def builder
      klass = @mode == :esc_pos ? Protocol::EscPos : Protocol::EscBema
      klass.new(
        columns: @columns,
        max_dots: @profile[:max_dots],
        code_page: @code_page,
        switch_mode: @switch_mode && @profile[:switchable],
        capabilities: @features.merge(switchable: @profile[:switchable])
      )
    end

    # Renderiza comandos em memória e devolve os bytes (ASCII-8BIT) sem enviar
    # para a impressora.
    def render(&block)
      b = builder
      yield b if block_given?
      b.bytes
    end

    # Envia para a impressora:
    #   * bytes crus (String): printer.print(bytes)
    #   * um Receipt: printer.print(recibo)
    #   * um bloco que recebe o construtor de protocolo: printer.print { |b| ... }
    #
    # Retorna a quantidade de bytes enviados.
    def print(payload = nil)
      bytes =
        if block_given?
          b = builder
          yield b
          b.bytes
        elsif payload.is_a?(Receipt)
          b = builder
          payload.apply(b)
          b.bytes
        elsif payload.respond_to?(:to_str)
          payload.to_str.b
        else
          raise ValidationError, "Informe bytes (String), um Receipt ou um bloco"
        end

      @transport.write(bytes)
    end

    # Monta um Receipt usando a largura (colunas) desta impressora.
    def receipt(**options, &block)
      Receipt.new(columns: @columns, **options, &block)
    end

    # Monta e imprime um recibo. Aceita um Receipt pronto ou um bloco.
    #
    #   printer.print_receipt do |r|
    #     r.title "PADARIA DA JU"
    #     r.total "TOTAL", 10.5, bold: true
    #     r.cut
    #   end
    def print_receipt(receipt = nil, **options, &block)
      doc = receipt || self.receipt(**options, &block)
      raise ValidationError, "print_receipt espera um Receipt ou um bloco" unless doc.is_a?(Receipt)

      print(doc)
    end

    # Consulta o status estendido (GS F8h 31). Requer transporte com leitura
    # (TCP ou serial). Retorna Bematech::Printer::Status.
    def status(timeout: 2.0)
      @transport.write("\x1D\xF81".b)
      raw = @transport.read_exact(5, timeout: timeout)
      Status.new(raw)
    end
    alias read_status status

    def close
      @transport.close
    end

    def connected?
      @transport.connected?
    end

    def inspect
      "#<#{self.class.name} model=#{@model} mode=#{@mode} columns=#{@columns} " \
        "code_page=#{@code_page} transport=#{@transport.class.name.split('::').last}>"
    end

    private

    def resolve_transport(transport, host, port, transport_options)
      case transport
      when Transport::Base
        transport
      when Hash
        Transport.build(**transport)
      when Symbol, String
        Transport.build(transport, **transport_options)
      when nil
        if host
          Transport::Tcp.new(host: host, port: port, **transport_options)
        elsif transport_options[:path]
          Transport::Spool.new(path: transport_options[:path], append: transport_options[:append] || false)
        else
          raise ValidationError,
                "Informe o transporte: transport: { type: :tcp, host: '192.168.0.50' }, " \
                "host: '192.168.0.50', path: 'saida.bin' ou transport: :memory"
        end
      else
        raise ValidationError, "Transporte inválido: #{transport.inspect}"
      end
    end
  end
end

require_relative "printer/demo"
require_relative "printer/fiscal"
require_relative "printer/agent"
require_relative "printer/cli"
