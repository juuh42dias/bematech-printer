# frozen_string_literal: true

module Bematech
  class Printer
    # Construtor de recibos/cupons para PDV.
    #
    # O recibo é uma lista de operações independente do protocolo; ao aplicar em
    # um construtor de protocolo (ESC/POS ou ESC/Bema), as operações viram
    # comandos de impressão. Isso permite montar o recibo uma vez e renderizar
    # para impressoras diferentes (48 ou 32 colunas, por exemplo).
    #
    #   recibo = Bematech::Printer::Receipt.new(columns: 48) do |r|
    #     r.title "PADARIA DA JU", size: :double
    #     r.center "CNPJ: 12.345.678/0001-90"
    #     r.separator
    #     r.item "001", "Pão francês", qty: 0.5, unit: "KG", unit_price: 12.90, total: 6.45
    #     r.total "TOTAL", 6.45, bold: true
    #     r.payment "PIX", 6.45
    #     r.qr_code "https://exemplo.com/nfce/123"
    #     r.cut
    #   end
    class Receipt
      ALIGNMENTS = %i[left center right].freeze

      attr_reader :columns, :ops

      def self.money(value, symbol: true)
        return value.to_s if value.is_a?(String) || value.is_a?(Symbol)

        cents = (value.to_f.abs * 100).round
        reais, centavos = cents.divmod(100)
        integer = reais.to_s.reverse.scan(/\d{1,3}/).join(".").reverse
        prefix = symbol ? "R$ " : ""
        result = "#{prefix}#{integer},#{format('%02d', centavos)}"
        value.to_f.negative? && cents.positive? ? "-#{result}" : result
      end

      def self.quantity(value)
        text = format("%.3f", value.to_f).sub(/0+\z/, "").sub(/\.\z/, "")
        text.tr(".", ",")
      end

      def initialize(columns: 48, init: true)
        @columns = Integer(columns)
        raise ValidationError, "columns deve ser maior que zero" unless @columns.positive?

        @init = init
        @ops = []
        yield self if block_given?
      end

      def init?
        @init
      end

      def money(value, symbol: true)
        self.class.money(value, symbol: symbol)
      end

      def quantity(value)
        self.class.quantity(value)
      end

      # Adiciona texto (com quebra automática de linha) e opções de estilo.
      #
      #   size: :double (largura e altura 2x), :triple, ou width:/height: 1..8
      #   align: :left, :center ou :right
      def text(content, align: :left, bold: false, underline: false, italic: false,
               reverse: false, size: nil, width: nil, height: nil, wrap: true)
        width_mult, height_mult = normalize_size(size, width, height)
        align = normalize_align(align)
        effective = effective_columns(width_mult)

        content.to_s.split("\n", -1).each do |paragraph|
          wrap_paragraph(paragraph, effective, wrap).each do |line|
            push_text(line, align: align, bold: bold, underline: underline, italic: italic,
                              reverse: reverse, width: width_mult, height: height_mult)
          end
        end
        self
      end
      alias line text

      def left(content, **opts)
        text(content, **opts.merge(align: :left))
      end

      def center(content, **opts)
        text(content, **opts.merge(align: :center))
      end

      def right(content, **opts)
        text(content, **opts.merge(align: :right))
      end

      # Título centralizado, em negrito e com tamanho ampliado por padrão.
      def title(content, size: :double, **opts)
        center(content, **opts.merge(bold: true, size: size))
      end

      # Avança `lines` linhas em branco.
      def blank(lines = 1)
        @ops << { type: :feed, lines: Integer(lines) }
        self
      end
      alias feed blank

      # Linha separadora ocupando toda a largura disponível.
      def separator(char = "-", size: nil, bold: false)
        width_mult, = normalize_size(size, nil, nil)
        text(char.to_s * (columns / width_mult), size: size, bold: bold)
      end
      alias rule separator

      # Monta uma linha em colunas. `widths` são as larguras (em caracteres) de
      # cada célula; o recibo adiciona `gap` espaços entre elas. Células que não
      # couberem são quebradas em várias linhas.
      #
      #   r.columns_row "COD", "DESCRIÇÃO", "TOTAL",
      #                 widths: [5, 34, 9], align: [:left, :left, :right], bold: true
      def columns_row(*cells, widths:, align: nil, bold: false, underline: false, size: nil, gap: 1)
        cells = cells.flatten
        widths = widths.map { |w| Integer(w) }
        raise ValidationError, "widths deve ter o mesmo tamanho de cells" unless widths.size == cells.size

        raise ValidationError, "widths devem ser positivos" if widths.any? { |w| w <= 0 }

        gap = Integer(gap)
        raise ValidationError, "gap não pode ser negativo" if gap.negative?

        width_mult, height_mult = normalize_size(size, nil, nil)
        effective = effective_columns(width_mult)
        total = widths.sum + gap * (cells.size - 1)
        if total > effective
          raise ValidationError, "Colunas ocupam #{total} caracteres, mas o recibo tem #{effective} disponíveis"
        end

        aligns = normalize_column_aligns(align, cells.size)
        wrapped = cells.each_with_index.map { |cell, index| wrap_paragraph(cell.to_s, widths[index], true) }
        row_count = wrapped.map(&:size).max || 0

        row_count.times do |row_index|
          line = wrapped.each_with_index.map do |lines, index|
            pad(lines[row_index] || "", widths[index], aligns[index])
          end.join(" " * gap).rstrip

          push_text(line, align: :left, bold: bold, underline: underline, width: width_mult, height: height_mult)
        end
        self
      end

      # Item de venda no formato usado em cupons brasileiros:
      #
      #   001 Pão francês
      #       0,5 KG x 12,90       6,45
      def item(code, description, qty: nil, unit: nil, unit_price: nil, total: nil, bold: false)
        code_str = code.to_s
        description_str = description.to_s
        if code_str.length >= columns
          raise ValidationError, "Código do item muito longo (máximo #{columns - 1} caracteres)"
        end

        columns_row(code_str, description_str, widths: [code_str.length, columns - code_str.length - 1], bold: bold)

        return self if qty.nil? && unit_price.nil? && total.nil?

        left = +""
        if qty || unit_price
          qty_str = qty.is_a?(Numeric) ? quantity(qty) : qty.to_s
          unit_str = unit.to_s
          price_str = unit_price.is_a?(Numeric) ? money(unit_price, symbol: false) : unit_price.to_s
          left << "  #{qty_str}"
          left << " #{unit_str}" unless unit_str.empty?
          left << " x #{price_str}" unless price_str.empty?
        end
        left = left.rstrip

        total_str = if total.nil?
                      ""
                    elsif total.is_a?(Numeric)
                      money(total, symbol: false)
                    else
                      total.to_s
                    end

        if total_str.empty?
          push_text(left, bold: bold)
        else
          left_width = columns - total_str.length - 1
          raise ValidationError, "Valor total muito longo para o recibo" if left_width < 1

          if left.length <= left_width
            push_text("#{left.ljust(left_width)} #{total_str}", bold: bold)
          else
            push_text(left, bold: bold)
            text(total_str, align: :right, bold: bold)
          end
        end
        self
      end

      # Linha de total/pagamento: rótulo à esquerda, valor alinhado à direita.
      # Valores numéricos são formatados como moeda brasileira (R$ 1.234,56).
      def total(label, amount, bold: false, size: nil, symbol: true, underline: false)
        width_mult, height_mult = normalize_size(size, nil, nil)
        effective = effective_columns(width_mult)
        value = amount.is_a?(Numeric) ? money(amount, symbol: symbol) : amount.to_s
        label_str = label.to_s

        if label_str.length + 1 + value.length <= effective
          content = label_str + (" " * (effective - label_str.length - value.length)) + value
          push_text(content, align: :left, bold: bold, underline: underline, width: width_mult, height: height_mult)
        else
          text(label_str, bold: bold, size: size, underline: underline)
          text(value, align: :right, bold: bold, size: size, underline: underline)
        end
        self
      end
      alias payment total

      # Código de barras 1D (ver opções em Protocol::Base#barcode).
      def barcode(data, symbology: :code128, height: 80, width: 3, hri: :below, align: :center)
        align = normalize_align(align)
        @ops << {
          type: :barcode, align: align, data: data.to_s,
          options: { symbology: symbology, height: height, width: width, hri: hri }
        }
        self
      end

      # QR Code. `label` (opcional) é impresso centralizado antes do código.
      # As opções específicas de cada protocolo (ex.: encoding no ESC/Bema,
      # model no ESC/POS) podem ser passadas em `options`.
      def qr_code(data, module_size: 4, error_correction: :m, align: :center, label: nil, **options)
        align = normalize_align(align)
        center(label) if label
        @ops << {
          type: :qr_code, align: align, data: data.to_s,
          options: { module_size: module_size, error_correction: error_correction }.merge(options)
        }
        self
      end

      # Imprime imagem (PNG/PBM ou objeto Image) com alinhamento.
      def image(source, align: :center, **options)
        align = normalize_align(align)
        @ops << { type: :image, align: align, source: source, options: options }
        self
      end

      # Avança `feed` linhas e corta o papel (parcial ou total).
      def cut(partial: false, feed: 3)
        @ops << { type: :cut, partial: !!partial, feed: feed }
        self
      end

      # Aciona a gaveta de dinheiro.
      def drawer(pin: 1, on_time: 100, off_time: 100)
        @ops << { type: :drawer, options: { pin: pin, on_time: on_time, off_time: off_time } }
        self
      end

      # Emite sinal sonoro.
      def beep(count: 1, duration: 100, interval: 100)
        @ops << { type: :beep, options: { count: count, duration: duration, interval: interval } }
        self
      end

      # Envia bytes crus (comandos avançados) no meio do recibo.
      def raw(bytes)
        @ops << { type: :raw, data: bytes.to_s.b }
        self
      end

      # Força um reset da impressora no ponto atual do recibo.
      def reset
        @ops << { type: :reset }
        self
      end

      # Renderiza as operações no construtor de protocolo informado.
      def apply(builder)
        builder.reset if @init
        reverse_active = false

        @ops.each do |op|
          case op[:type]
          when :text
            apply_text(builder, op, reverse_active)
            reverse_active = op[:reverse]
          when :feed
            builder.feed(op[:lines])
          when :barcode
            builder.align(op[:align])
            builder.barcode(op[:data], **op[:options])
            builder.feed(1)
          when :qr_code
            builder.align(op[:align])
            builder.qr_code(op[:data], **op[:options])
            builder.feed(1)
          when :image
            builder.align(op[:align])
            builder.image(op[:source], **op[:options])
          when :cut
            builder.cut(partial: op[:partial], feed: op[:feed])
          when :drawer
            builder.drawer_kick(**op[:options])
          when :beep
            builder.beep(**op[:options])
          when :raw
            builder.raw(op[:data])
          when :reset
            builder.reset
            reverse_active = false
          else
            raise Error, "Operação desconhecida no recibo: #{op[:type].inspect}"
          end
        end
        builder
      end

      private

      # Adiciona uma linha já formatada (sem quebra/refluxo de espaços).
      def push_text(content, align: :left, bold: false, underline: false, italic: false,
                    reverse: false, width: 1, height: nil)
        @ops << {
          type: :text, content: content.to_s, align: align, bold: !!bold, underline: !!underline,
          italic: !!italic, reverse: !!reverse, width: width, height: height || width
        }
        self
      end

      def apply_text(builder, op, reverse_active)
        builder.align(op[:align])
        builder.bold(op[:bold])
        builder.underline(op[:underline])
        builder.italic(op[:italic])
        builder.text_size(op[:width], op[:height])
        if builder.supports?(:reverse)
          builder.reverse(op[:reverse]) if op[:reverse] || reverse_active
        elsif op[:reverse]
          raise UnsupportedError, "Modo reverso não é suportado neste protocolo/modelo; use size/bold ou mode: :esc_pos"
        end
        builder.line(op[:content])
      end

      def normalize_align(align)
        value = align.to_sym
        return value if ALIGNMENTS.include?(value)

        raise ValidationError, "Alinhamento inválido: #{align.inspect} (use :left, :center ou :right)"
      end

      SIZE_NAMES = { normal: 1, double: 2, triplo: 3, triple: 3, quadruplo: 4, quadruple: 4 }.freeze

      def normalize_size(size, width, height)
        if size
          multiplier =
            case size
            when Integer then size
            when Symbol, String
              SIZE_NAMES.fetch(size.to_s.downcase.to_sym) do
                raise ValidationError, "Tamanho inválido: #{size.inspect} (use 1..8, :double, :triple...)"
              end
            else
              raise ValidationError, "Tamanho inválido: #{size.inspect}"
            end
          w = width ? Integer(width) : multiplier
          h = height ? Integer(height) : multiplier
        else
          w = width.nil? ? 1 : Integer(width)
          h = height.nil? ? w : Integer(height)
        end
        unless (1..8).cover?(w) && (1..8).cover?(h)
          raise ValidationError, "Tamanho do texto deve estar entre 1 e 8 (recebido: #{w}x#{h})"
        end
        [w, h]
      end

      def effective_columns(width_mult)
        raise ValidationError, "Largura do texto não pode ser zero ou negativa" if width_mult <= 0

        result = columns / width_mult
        raise ValidationError, "Largura do texto (#{width_mult}x) maior que as #{columns} colunas do recibo" if result < 1

        result
      end

      def normalize_column_aligns(align, count)
        if align.nil?
          Array.new(count, :left)
        elsif align.is_a?(Array)
          raise ValidationError, "align deve ter o mesmo tamanho de cells" unless align.size == count

          align.map { |value| normalize_align(value) }
        else
          Array.new(count, normalize_align(align))
        end
      end

      def wrap_paragraph(paragraph, width, wrap)
        return [paragraph] unless wrap
        return [""] if paragraph.empty?

        words = paragraph.split(" ")
        lines = []
        current = +""

        words.each do |word|
          while word.length > width
            unless current.empty?
              lines << current
              current = +""
            end
            lines << word[0, width]
            word = word[width..] || ""
          end
          next if word.empty? && !current.empty?

          if current.empty?
            current = +word
          elsif current.length + 1 + word.length <= width
            current << " " << word
          else
            lines << current
            current = +word
          end
        end
        lines << current unless current.empty?
        lines.empty? ? [""] : lines
      end

      def pad(text, width, align)
        length = text.length
        return text if length >= width

        spaces = width - length
        case align
        when :right
          (" " * spaces) + text
        when :center
          left = spaces / 2
          (" " * left) + text + (" " * (spaces - left))
        else
          text + (" " * spaces)
        end
      end
    end
  end
end
