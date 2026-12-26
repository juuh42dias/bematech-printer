# frozen_string_literal: true

require "time"

module Bematech
  class Printer
    # Cliente do protocolo fiscal ESC-ECF (Ato Cotepe/ICMS e manual da
    # Bematech MP-4200 TH FI / MP-4200 TH FI II).
    #
    # O ESC-ECF é o protocolo de comunicação direta usado pelos ECFs Bematech
    # (impressoras fiscais com módulo fiscal blindado). Os pacotes são:
    #
    #   Envio:    SOH SEQ CMD EXT TBC_L TBC_H BCD... CHK
    #   Aceite:   ACK  (ou NAK CAT RET / WAK CAT RET)
    #   Status:   ENQ SPR  -> WAK ... ou Resultado:
    #   Resultado: SOH SEQ CMD EXT CAT RET(4) TBR_L TBR_H BRS... CHK
    #
    #   CHK = soma módulo 256 dos bytes após o SOH.
    #
    # Exemplo de venda:
    #
    #   fiscal = Bematech::Printer::Fiscal.new(
    #     transport: { type: :serial, path: "/dev/ttyUSB0", baud: 115200 }
    #   )
    #   fiscal.open_receipt
    #   fiscal.sell_item(code: "001", description: "Pão francês", tax_situation: "T1",
    #                    unit: "KG", quantity: 0.5, unit_price: 12.90)
    #   fiscal.payment(index: "01", value: 6.45)
    #   fiscal.close_receipt(message: "Obrigado pela preferência!")
    #
    # IMPORTANTE: a emissão de documentos fiscais válidos exige que o
    # equipamento esteja regularizado perante o Fisco e que o software
    # aplicativo atenda às exigências do PAF-ECF (quando aplicável). Esta gem
    # implementa o protocolo de comunicação, mas não substitui as
    # obrigações legais do aplicativo nem o programa fiscal do fabricante.
    class Fiscal
      SOH = 0x01
      ENQ = 0x05
      ACK = 0x06
      WAK = 0x11
      NAK = 0x15
      SYN = 0x16

      # Códigos ESC-ECF (hex) conforme manual MP-4200 TH FI II (capítulo 11).
      COMMANDS = {
        open_receipt: 0x01, sell_item: 0x02, cancel_item: 0x03, payment: 0x04, close_receipt: 0x05,
        open_drawer: 0x06, cancel_issued_receipt: 0x07,
        open_ccd: 0x08, text: 0x09, close_report: 0x0A, cut_paper: 0x0B,
        open_report: 0x0C, open_ccd_reversal: 0x0D, ccd_second_copy: 0x0E, reprint_ccd: 0x0F,
        open_non_fiscal: 0x10, non_fiscal_item: 0x11, close_non_fiscal: 0x12, reverse_payment: 0x13,
        read_x: 0x14, reduce_z: 0x15, read_mf: 0x16, sangria: 0x17,
        complement_message: 0x18, abort_readings: 0x19, capture: 0x1A,
        discount_item: 0x1B, cancel_discount_item: 0x1C, discount_subtotal: 0x1D,
        cancel_discount_subtotal: 0x1E, cancel_current: 0x1F,
        read_rtpa: 0x20, rtd: 0x23,
        enter_mil: 0x46, exit_mil: 0x47, exit_mit: 0x48, daylight_saving: 0x50,
        program_report: 0x56, reprint_mfd: 0x64, adjust_clock: 0x65,
        consumer_footer: 0x95, read_xml: 0x96, default_cfe_params: 0x9C, detailed_item: 0x9D
      }.freeze

      # Categorias de retorno (CAT) para mensagens de erro.
      CATEGORY_NAMES = {
        0 => "Sem erro",
        1 => "Comando inválido",
        2 => "Erro em parâmetro do comando",
        3 => "Overflow de capacidade",
        4 => "Erro de contexto",
        5 => "Erro em Cupom Fiscal",
        6 => "Erro em Comprovante Não Fiscal",
        7 => "Erro em Relatório Gerencial ou CCD",
        8 => "Erro em Redução Z",
        9 => "Erro de integridade",
        10 => "Erro em Cheque/CMC-7",
        11 => "Erro de autenticação",
        12 => "Sem papel",
        13 => "Erro de relógio",
        14 => "Erro de programação",
        15 => "Erro de protocolo",
        16 => "Erro específico do fabricante"
      }.freeze

      # Descrições dos motivos mais comuns (primeiro byte de RET).
      REASON_NAMES = {
        [1, 1] => "comando enviado não existe no software básico",
        [2, 1] => "conteúdo de parâmetro inválido",
        [2, 2] => "falta parâmetro no comando",
        [2, 3] => "excesso de parâmetros no comando",
        [2, 4] => "COO inicial maior que o COO final",
        [2, 5] => "CRZ inicial maior que o CRZ final",
        [2, 6] => "data inicial maior que a data final",
        [4, 1] => "comando só pode ser executado em intervenção",
        [4, 2] => "comando não pode ser executado em intervenção",
        [4, 3] => "comando não pode ser executado localmente",
        [4, 4] => "comando não pode ser executado remotamente",
        [5, 1] => "existe um Cupom Fiscal aberto",
        [5, 2] => "existe um Comprovante Não Fiscal aberto",
        [5, 3] => "existe um CCD aberto",
        [5, 4] => "existe um estorno de CCD aberto",
        [5, 5] => "existe um Relatório Gerencial aberto",
        [5, 6] => "o ECF está em repouso",
        [5, 7] => "quantidade máxima de itens no cupom ultrapassada",
        [5, 9] => "limite máximo de pagamentos por documento atingido",
        [5, 11] => "comando não pode ser executado em documento não pago",
        [5, 12] => "comando não pode ser executado após desconto/acréscimo em subtotal",
        [6, 1] => "existe um Cupom Fiscal aberto",
        [6, 2] => "existe um Comprovante Não Fiscal aberto",
        [7, 1] => "existe um Cupom Fiscal aberto",
        [7, 5] => "existe um Relatório Gerencial aberto",
        [8, 1] => "Redução Z pendente ou já realizada na data",
        [9, 17] => "checksum inválido no comando recebido pelo ECF",
        [11, 2] => "operação não permitida na condição atual",
        [12, 1] => "sem papel",
        [13, 3] => "relógio com data/hora anterior ao último documento gravado na MFD",
        [13, 4] => "data/hora do relógio inválida",
        [14, 1] => "índice de alíquota de ICMS já existente",
        [14, 4] => "índice de meio de pagamento já existente",
        [15, 1] => "caractere de controle inválido no comando recebido pelo ECF",
        [15, 2] => "checksum inválido no comando recebido pelo ECF"
      }.freeze

      DISCOUNT_OPERATIONS = { discount: "0", increase: "1" }.freeze
      DISCOUNT_TYPES = { percentage: "0", percent: "0", value: "1", absolute: "1" }.freeze

      # Resposta de um comando executado com sucesso.
      Response = Struct.new(:seq, :command, :extension, :category, :ret, :data, :raw_data, :raw, keyword_init: true) do
        def success?
          category.zero?
        end

        def reason
          ret.getbyte(0)
        end
      end

      attr_reader :sequence, :last_response

      # transport: instância de Transport::Base ou hash para Transport.build
      #   (ex.: { type: :serial, path: "/dev/ttyUSB0", baud: 115200 }).
      # timeout: tempo máximo (s) aguardando cada resposta/impressão.
      def initialize(transport:, timeout: 15.0, poll_interval: 0.05, sequence: 0, **transport_options)
        @transport =
          if transport.is_a?(Transport::Base)
            transport
          elsif transport.is_a?(Hash)
            Transport.build(**transport)
          else
            Transport.coerce(transport, **transport_options)
          end
        raise ValidationError, "Informe o transporte da impressora fiscal" if @transport.nil?

        @timeout = Float(timeout)
        @poll_interval = Float(poll_interval)
        @sequence = Integer(sequence) & 0xFF
        @last_response = nil
      end

      # Monta o pacote de comando (SOH SEQ CMD EXT TBC_L TBC_H BCD CHK) e
      # incrementa a sequência. Útil para inspeção/testes.
      def build_packet(command, params = "", ext: 0, sequence: nil)
        code = resolve_command(command)
        extension = Integer(ext)
        unless (0..255).cover?(extension)
          raise ValidationError, "EXT deve estar entre 0 e 255"
        end
        if extension != 0 && code != 0xFF
          raise ValidationError, "EXT só pode ser diferente de zero quando CMD = 0xFF (comando de fabricante)"
        end

        bcd = encode_buffer(params.to_s)
        if bcd.bytesize > 1024
          raise ValidationError, "Buffer de comando excede 1024 bytes (#{bcd.bytesize})"
        end

        seq = sequence.nil? ? @sequence : Integer(sequence) & 0xFF
        @sequence = (seq + 1) & 0xFF if sequence.nil?

        body = [seq, code, extension, bcd.bytesize & 0xFF, (bcd.bytesize >> 8) & 0xFF].pack("C5") + bcd
        checksum = body.bytes.sum & 0xFF
        [SOH].pack("C") + body + [checksum].pack("C")
      end

      # Executa um comando bruto e devolve a Response (com BRS em #data).
      #   fiscal.execute(:read_x, params: "0|")
      #   fiscal.execute(0xFF, ext: 15, params: "...") # comando de fabricante
      def execute(command, params = nil, ext: 0, timeout: nil, **options)
        params = options.delete(:params) if options.key?(:params)
        unless options.empty?
          raise ValidationError, "Argumento(s) desconhecido(s) em execute: #{options.keys.join(', ')}"
        end
        params = "" if params.nil?

        code = resolve_command(command)
        packet = build_packet(command, params, ext: ext)
        seq = packet.getbyte(1)
        deadline = monotonic + (timeout || @timeout)

        @transport.write(packet)

        loop do
          first = read_bytes(1, deadline).getbyte(0)
          case first
          when ACK
            response = poll_result(seq, code, ext, deadline)
            unless response.category.zero?
              raise build_fiscal_error(response.category, response.ret, code, response.seq)
            end

            @last_response = response
            return response
          when NAK
            error = read_error_payload(deadline)
            raise build_fiscal_error(error[0], error[1], code, seq)
          when WAK
            # Impressora ocupada: aguarda e reenvia o mesmo pacote.
            read_error_payload(deadline)
            pause
            @transport.write(packet)
          else
            raise ProtocolError,
                  format("Resposta inesperada da impressora fiscal: 0x%02X (esperado ACK/NAK/WAK)", first)
          end
        end
      end
      alias raw_command execute

      # Executa um comando de fabricante (CMD = 0xFF, EXT = código).
      def execute_manufacturer(ext, params = "", timeout: nil)
        execute(0xFF, params, ext: ext, timeout: timeout)
      end

      # ---- Cupom fiscal ------------------------------------------------------

      # Abertura de Cupom Fiscal (comando 0x01).
      # Os três campos do consumidor são opcionais; envie nil se não houver.
      def open_receipt(cpf_cnpj: nil, name: nil, address: nil)
        execute(:open_receipt, params: consumer_params(cpf_cnpj, name, address))
      end

      # Registro de Item em Cupom Fiscal (comando 0x02).
      #
      # quantity e unit_price são números decimais em reais/unidades.
      # quantity_decimals padrão: 0 para inteiros, 3 para fracionários.
      # price_decimals padrão: 2.
      # calculation: "A" (arredondado) ou "T" (truncado).
      def sell_item(code:, description:, tax_situation: "T1", unit: "UN", quantity: 1,
                    unit_price: 0, quantity_decimals: nil, price_decimals: 2, calculation: "A")
        params = item_params(code: code, description: description, tax_situation: tax_situation,
                             unit: unit, quantity: quantity, quantity_decimals: quantity_decimals,
                             unit_price: unit_price, price_decimals: price_decimals,
                             calculation: calculation)
        execute(:sell_item, params: params)
      end

      # Cancelamento de item em emissão (comando 0x03).
      def cancel_item(number)
        n = Integer(number)
        raise ValidationError, "Número do item deve estar entre 1 e 999" unless (1..999).cover?(n)

        execute(:cancel_item, params: "#{n}|")
      end

      # Pagamento (comando 0x04). index: índice do meio de pagamento (ex.: "01").
      # value: valor pago em reais. installments: parcelas. info: até 84 chars.
      # method_code: código do meio de pagamento (opcional, até 2 chars).
      def payment(index:, value:, installments: 1, info: nil, method_code: nil)
        idx = index.to_s
        check_length!("index", idx, 1, 2)
        digits = scaled_digits(value, 2)
        check_length!("value", digits, 1, 13)
        inst = installments.to_s
        check_length!("installments", inst, 1, 2)
        extra = sanitize(info.to_s)
        check_length!("info", extra, 0, 84)
        code = method_code.to_s
        check_length!("method_code", code, 0, 2)
        execute(:payment, params: [idx, digits, inst, extra, code].join("|"))
      end

      # Encerramento de Cupom Fiscal (comando 0x05).
      def close_receipt(message: nil, additional_copy: false, cut: true)
        msg = sanitize(message.to_s)
        raise ValidationError, "Mensagem promocional muito longa (máximo 480 bytes)" if msg.bytesize > 480

        params = "#{additional_copy ? 1 : 0}|#{cut ? 1 : 0}|#{msg}|"
        execute(:close_receipt, params: params)
      end

      # Cancela o cupom/comprovante em emissão (comando 0x1F).
      def cancel_current_receipt
        execute(:cancel_current, params: "")
      end
      alias cancel_current cancel_current_receipt

      # Cancela cupom ou comprovante já emitido (comando 0x07).
      def cancel_issued_receipt(coo:, cnpj:)
        coo_str = coo.to_s
        cnpj_str = cnpj.to_s
        check_length!("coo", coo_str, 1, 6)
        check_length!("cnpj", cnpj_str, 1, 20)
        execute(:cancel_issued_receipt, params: "#{coo_str}|#{cnpj_str}")
      end

      # Desconto ou acréscimo em item (comando 0x1B).
      #   operation: :discount (padrão) ou :increase
      #   type: :value (padrão, em reais) ou :percentage (percentual inteiro)
      #   item: número do item (nil = último item registrado)
      def discount_item(value:, item: nil, operation: :discount, type: :value)
        op = discount_operation(operation)
        tp, digits = discount_value(type, value)
        item_field = item.nil? ? "" : Integer(item).to_s
        check_length!("item", item_field, 0, 3)
        execute(:discount_item, params: "#{op}|#{tp}|#{digits}|#{item_field}|")
      end

      # Cancela desconto/acréscimo em item (comando 0x1C).
      def cancel_discount_item(item:, operation: :discount)
        op = discount_operation(operation)
        n = Integer(item)
        execute(:cancel_discount_item, params: "#{op}|#{n}|")
      end

      # Desconto ou acréscimo em subtotal (comando 0x1D).
      def discount_subtotal(value:, operation: :discount, type: :value)
        op = discount_operation(operation)
        tp, digits = discount_value(type, value)
        execute(:discount_subtotal, params: "#{op}|#{tp}|#{digits}|")
      end

      # Cancela desconto/acréscimo em subtotal (comando 0x1E).
      def cancel_discount_subtotal(value:, operation: :discount)
        op = discount_operation(operation)
        digits = scaled_digits(value, 2)
        check_length!("value", digits, 1, 13)
        execute(:cancel_discount_subtotal, params: "#{op}|#{digits}|")
      end

      # Identificação do consumidor no rodapé (comando 0x95).
      def consumer_footer(cpf_cnpj: nil, name: nil, address: nil)
        execute(:consumer_footer, params: consumer_params(cpf_cnpj, name, address))
      end

      # ---- Comprovantes não fiscais e sangria ---------------------------------

      # Abertura de Comprovante Não Fiscal (comando 0x10).
      def open_non_fiscal(cpf_cnpj: nil, name: nil, address: nil)
        execute(:open_non_fiscal, params: consumer_params(cpf_cnpj, name, address))
      end

      # Registro de item em Comprovante Não Fiscal (comando 0x11): índice do
      # totalizador não fiscal + valor em reais.
      def non_fiscal_item(index:, value:)
        idx = index.to_s
        check_length!("index", idx, 1, 2)
        digits = scaled_digits(value, 2)
        check_length!("value", digits, 1, 13)
        execute(:non_fiscal_item, params: "#{idx}|#{digits}|")
      end

      # Encerramento de Comprovante Não Fiscal (comando 0x12).
      def close_non_fiscal(cut: true, message: nil)
        msg = sanitize(message.to_s)
        raise ValidationError, "Mensagem muito longa (máximo 480 bytes)" if msg.bytesize > 480

        execute(:close_non_fiscal, params: "#{cut ? 1 : 0}|#{msg}|")
      end

      # Sangria / fundo de troco (comando 0x17).
      #   type: 0 (sangria) ou 1 (fundo de troco)
      def sangria(value:, type: 0, message: nil)
        t = Integer(type)
        raise ValidationError, "type deve ser 0 ou 1" unless [0, 1].include?(t)

        digits = scaled_digits(value, 2)
        check_length!("value", digits, 1, 13)
        msg = sanitize(message.to_s)
        check_length!("message", msg, 0, 200)
        execute(:sangria, params: "#{t}|#{digits}|#{msg}|")
      end

      # Estorno de meio de pagamento (comando 0x13).
      def reverse_payment(from_index:, to_index:, value:, installments: 1, message: nil)
        from = from_index.to_s
        to = to_index.to_s
        check_length!("from_index", from, 1, 2)
        check_length!("to_index", to, 1, 2)
        digits = scaled_digits(value, 2)
        check_length!("value", digits, 1, 13)
        inst = installments.to_s
        check_length!("installments", inst, 1, 2)
        msg = sanitize(message.to_s)
        check_length!("message", msg, 0, 200)
        execute(:reverse_payment, params: [from, to, digits, inst, msg].join("|"))
      end

      # ---- Relatórios e leituras ----------------------------------------------

      # Leitura X (comando 0x14). media: 0 (impressora).
      def read_x(media: 0)
        execute(:read_x, params: "#{Integer(media)}|")
      end

      # Redução Z (comando 0x15). date: Time/Date (padrão: agora).
      # transmit: true para transmitir os dados da RZ via BRS.
      def reduce_z(date: Time.now, transmit: true)
        formatted_date =
          begin
            date.respond_to?(:strftime) ? date : Time.parse(date.to_s)
          rescue ArgumentError, TypeError
            raise ValidationError, "Data inválida para a Redução Z: #{date.inspect} (use Time ou string parseável)"
          end
        params = "#{formatted_date.strftime('%d%m%Y')}|#{formatted_date.strftime('%H%M%S')}|#{transmit ? 1 : 0}|"
        execute(:reduce_z, params: params)
      end

      # Leitura da Memória Fiscal por data/CRZ (comando 0x16).
      def read_memory_fiscal(media: 0, type: 1, mode: 2, initial:, final:)
        params = [Integer(media), Integer(type), Integer(mode), initial, final].join("|") + "|"
        execute(:read_mf, params: params)
      end

      # Leitura RTPA (comando 0x20).
      def read_rtpa(media: 0)
        execute(:read_rtpa, params: "#{Integer(media)}|")
      end

      # Reimpressão de MFD (comando 0x64).
      def reprint_mfd(type:, initial:, final:)
        execute(:reprint_mfd, params: "#{Integer(type)}|#{initial}|#{final}|")
      end

      # Abertura de Relatório Gerencial (comando 0x0C).
      def open_report(index: 1)
        idx = index.to_s
        check_length!("index", idx, 1, 2)
        execute(:open_report, params: "#{idx}|")
      end

      # Texto livre para CCD/Relatório Gerencial (comando 0x09).
      def report_text(text)
        msg = sanitize(text.to_s)
        raise ValidationError, "Texto muito longo para o buffer de comando (máximo 1000 bytes)" if msg.bytesize > 1000

        execute(:text, params: "#{msg}|")
      end
      alias text report_text

      # Fechamento de CCD ou relatório gerencial (comando 0x0A).
      def close_report(cut: true)
        execute(:close_report, params: "#{cut ? 1 : 0}|")
      end

      # Imprime texto do RTD na Redução Z em emissão (comando 0x23).
      def rtd(text)
        msg = sanitize(text.to_s)
        raise ValidationError, "Texto RTD muito longo (máximo 1000 bytes)" if msg.bytesize > 1000

        execute(:rtd, params: "#{msg}|")
      end

      # Mensagem complementar de identificação do aplicativo (comando 0x18).
      def complement_message(text)
        msg = sanitize(text.to_s)
        check_length!("text", msg, 1, 84)
        execute(:complement_message, params: "#{msg}|")
      end

      # ---- Gaveta, guilhotina e diversos --------------------------------------

      # Abre a gaveta do caixa (comando 0x06).
      def open_drawer
        execute(:open_drawer, params: "")
      end

      # Aciona a guilhotina (comando 0x0B).
      def cut_paper
        execute(:cut_paper, params: "")
      end

      # Interrompe leituras em andamento (comando 0x19).
      def abort_readings
        execute(:abort_readings, params: "")
      end

      # ---- Captura eletrônica de dados (comando 0x1A) -------------------------

      # Captura grupo/índice de totalizadores, contadores e status.
      # Devolve o Buffer de Resposta (String UTF-8, campos separados por "|").
      #
      # Grupos principais:
      #   1 contadores fixos (COO, GNF, CRO, CRZ, CCF...)
      #   2 contador de relatório gerencial
      #   3 contador e totalizador não fiscal
      #   4 totalizadores gerais (GT, VB, cancels., descontos, líquido...)
      #   5 totalizadores ICMS/ISS
      #   6 totalizadores F/I/N
      #   7 totalizadores por meio de pagamento
      #   8 status do movimento
      #   9 relógio
      #   10 tempo emitindo documento fiscal / operacional
      #   11 tabela de alíquotas
      def capture(group:, index: 0)
        execute(:capture, params: "#{Integer(group)}|#{Integer(index)}|").data
      end

      # Contadores fixos (grupo 1), ex.: { "1" => "000123", "2" => "000045", ... }
      # Índices: 1 COO, 2 GNF, 3 CRO, 4 CRZ, 5 CCF, 7 CFD, 8 CCD, 9 GRG, 10 NFC,
      # 11 CFC, 14 NCN, 15 RZ restantes.
      def fixed_counters(index: 0)
        parse_pairs(capture(group: 1, index: index))
      end

      # Totalizadores gerais (grupo 4): 1 GT, 2 VB, 3 Can-T, 4 DT, 5 Can-S,
      # 6 DS, 7 Venda Líquida, 8 AT, 9 AS.
      def general_totals(index: 0)
        parse_pairs(capture(group: 4, index: index))
      end

      # Totalizadores por meio de pagamento (grupo 7), ex.: { "1" => "1000", ... }.
      def payment_totals(index: 0)
        parse_pairs(capture(group: 7, index: index))
      end

      # Status do movimento (grupo 8): data, status, COO inicial e GT inicial.
      def movement_status
        fields = capture(group: 8, index: 0).split("|")
        status_code = fields[1].to_s
        {
          date: fields[0].to_s,
          status_code: status_code,
          status: { "0" => :no_movement, "1" => :open, "2" => :z_pending }.fetch(status_code, :unknown),
          coo_initial: fields[2].to_s,
          gt_initial: fields[3].to_s
        }
      end

      # Relógio do ECF (grupo 9): "ddmmaaaahhmmssf" (f = flag de horário de verão).
      def clock
        capture(group: 9, index: 0).split("|").first.to_s.strip
      end

      # Tempo emitindo documento fiscal / tempo operacional (grupo 10): [hhmmss, hhmmss].
      def operating_times
        capture(group: 10, index: 0).split("|").first(2)
      end

      # Sincroniza o aplicativo com o ECF (SYN -> SYN SEQ). Devolve a última
      # sequência processada pela impressora (ou nil se a resposta for inválida).
      def sync(timeout: 1.0)
        @transport.write([SYN].pack("C"))
        data = read_bytes(2, monotonic + timeout)
        return data.getbyte(1) if data.getbyte(0) == SYN

        raise ProtocolError, format("Resposta de sincronismo inválida: %s", data.unpack1("H*"))
      end

      def close
        @transport.close
      end

      private

      def resolve_command(command)
        return command if command.is_a?(Integer) && (0..255).cover?(command)

        COMMANDS.fetch(command.to_sym) do
          raise ValidationError,
                "Comando fiscal desconhecido: #{command.inspect}. Use um símbolo de #{COMMANDS.keys.join(', ')} ou um inteiro 0..255"
        end
      end

      def poll_result(seq, command, ext, deadline)
        loop do
          @transport.write([ENQ, 0].pack("C2"))
          first = read_bytes(1, deadline).getbyte(0)
          case first
          when SOH
            return read_result_packet(seq, command, ext, deadline)
          when WAK
            read_error_payload(deadline)
            pause
          when NAK
            error = read_error_payload(deadline)
            raise build_fiscal_error(error[0], error[1], command, seq)
          else
            raise ProtocolError,
                  format("Resposta inesperada ao ENQ de status: 0x%02X", first)
          end
        end
      end

      def read_result_packet(expected_seq, expected_command, expected_ext, deadline)
        header = read_bytes(10, deadline)
        seq, command, ext, category = header.byteslice(0, 4).unpack("C4")
        ret = header.byteslice(4, 4)
        length = header.getbyte(8) | (header.getbyte(9) << 8)
        raise ProtocolError, "TBR inválido na resposta fiscal: #{length}" if length > 65_535

        body = read_bytes(length + 1, deadline)
        raw_data = body.byteslice(0, length) || +"".b
        checksum = body.getbyte(length)
        raw = [SOH].pack("C") + header + body

        computed = (header.bytes.sum + raw_data.bytes.sum) & 0xFF
        if computed != checksum
          raise ProtocolError,
                format("Checksum inválido na resposta fiscal (recebido 0x%02X, calculado 0x%02X)", checksum, computed)
        end
        if seq != expected_seq
          raise ProtocolError, "Sequência da resposta fiscal não confere (esperado #{expected_seq}, recebido #{seq})"
        end
        if command != expected_command
          raise ProtocolError,
                format("Comando da resposta fiscal não confere (esperado 0x%02X, recebido 0x%02X)", expected_command, command)
        end
        if ext != expected_ext
          raise ProtocolError, "Extensão da resposta fiscal não confere (esperado #{expected_ext}, recebido #{ext})"
        end

        data = decode_buffer(raw_data)
        Response.new(
          seq: seq, command: command, extension: ext, category: category, ret: ret,
          data: data, raw_data: raw_data, raw: raw
        )
      end

      def read_error_payload(deadline)
        payload = read_bytes(5, deadline)
        [payload.getbyte(0), payload.byteslice(1, 4)]
      end

      def read_bytes(count, deadline)
        buffer = +"".b
        while buffer.bytesize < count
          remaining = deadline - monotonic
          if remaining <= 0
            raise TimeoutError,
                  "Timeout aguardando #{count} byte(s) da impressora fiscal (recebidos #{buffer.bytesize})"
          end

          chunk = @transport.read(count - buffer.bytesize, timeout: remaining)
          if chunk.nil? || chunk.empty?
            raise TimeoutError,
                  "Timeout aguardando #{count} byte(s) da impressora fiscal (recebidos #{buffer.bytesize})"
          end

          buffer << chunk.b
        end
        buffer
      end

      def pause
        sleep(@poll_interval) if @poll_interval.positive?
      end

      def monotonic
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def encode_buffer(text)
        text.encode(Encoding::Windows_1252, invalid: :replace, undef: :replace, replace: "?").b
      end

      def decode_buffer(bytes)
        bytes.dup.force_encoding(Encoding::Windows_1252)
             .encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: "?")
      end

      def build_fiscal_error(category, ret, command, seq)
        reason = ret.getbyte(0)
        category_name = CATEGORY_NAMES[category] || "Categoria desconhecida"
        reason_name = REASON_NAMES[[category, reason]]
        command_label = COMMANDS.key(command) || format("0x%02X", command)
        details = reason_name ? " - #{reason_name}" : ""
        FiscalError.new(
          "Erro fiscal: categoria #{category} (#{category_name}), motivo #{reason}#{details} " \
          "[comando #{command_label}, seq #{seq}]",
          category: category, reason: reason, command: command, ret: ret
        )
      end

      # ---- montagem de parâmetros ---------------------------------------------

      def sanitize(text)
        text.to_s.delete("|")
      end

      def check_length!(name, value, min, max)
        length = value.to_s.length
        return if length >= min && length <= max

        raise ValidationError, "#{name} deve ter entre #{min} e #{max} caracteres (recebido: #{length})"
      end

      def consumer_params(cpf_cnpj, name, address)
        cpf = sanitize(cpf_cnpj.to_s)
        nome = sanitize(name.to_s)
        endereco = sanitize(address.to_s)
        # O manual cita 14 caracteres, mas os próprios exemplos usam CNPJ/CPF
        # formatados (com pontos, barra e hífen), que ocupam até 19 caracteres.
        check_length!("cpf_cnpj", cpf, 0, 20)
        check_length!("name", nome, 0, 30)
        check_length!("address", endereco, 0, 79)
        "#{cpf}|#{nome}|#{endereco}|"
      end

      def item_params(code:, description:, tax_situation:, unit:, quantity:, quantity_decimals:,
                      unit_price:, price_decimals:, calculation:)
        codigo = sanitize(code.to_s)
        check_length!("code", codigo, 3, 14)
        descricao = sanitize(description.to_s)
        check_length!("description", descricao, 1, 233)
        tax = sanitize(tax_situation.to_s)
        check_length!("tax_situation", tax, 1, 2)
        unidade = sanitize(unit.to_s)
        check_length!("unit", unidade, 1, 3)

        qdec = quantity_decimals.nil? ? (quantity.is_a?(Integer) ? 0 : 3) : Integer(quantity_decimals)
        unless (0..6).cover?(qdec)
          raise ValidationError, "quantity_decimals deve estar entre 0 e 6"
        end
        qty_digits = scaled_digits(quantity, qdec)
        check_length!("quantity", qty_digits, 1, 7)

        pdec = Integer(price_decimals)
        raise ValidationError, "price_decimals deve estar entre 0 e 6" unless (0..6).cover?(pdec)

        price_digits = scaled_digits(unit_price, pdec)
        check_length!("unit_price", price_digits, 1, 8)

        calc = calculation.to_s.upcase
        unless %w[A T].include?(calc)
          raise ValidationError, "calculation deve ser 'A' (arredondado) ou 'T' (truncado)"
        end

        [codigo, descricao, tax, unidade, qty_digits, qdec, price_digits, pdec, calc].join("|")
      end

      # Converte um valor decimal (ex.: 12.90) para os dígitos escalados pela
      # quantidade de casas decimais (ex.: "1290" para 2 casas).
      def scaled_digits(value, decimals)
        number =
          case value
          when Integer then value
          when Numeric then value.to_f
          when String
            begin
              Float(value.strip.tr(",", "."))
            rescue ArgumentError
              raise ValidationError, "Valor numérico inválido: #{value.inspect}"
            end
          else
            raise ValidationError, "Valor numérico inválido: #{value.inspect}"
          end
        scaled = (number.to_f * (10**decimals)).round
        raise ValidationError, "Valor não pode ser negativo: #{value.inspect}" if scaled.negative?

        scaled.to_s
      end

      def discount_operation(operation)
        DISCOUNT_OPERATIONS.fetch(operation.to_sym) do
          raise ValidationError, "Operação de desconto inválida: #{operation.inspect} (use :discount ou :increase)"
        end
      end

      def discount_value(type, value)
        tp = DISCOUNT_TYPES.fetch(type.to_sym) do
          raise ValidationError, "Tipo de desconto inválido: #{type.inspect} (use :value ou :percentage)"
        end
        digits =
          if tp == "1"
            scaled_digits(value, 2)
          else
            if value.is_a?(Numeric) && value.to_f != value.to_i
              raise ValidationError, "Percentual deve ser um número inteiro (ex.: 10 para 10%)"
            end
            begin
              Integer(value).to_s
            rescue ArgumentError, TypeError
              raise ValidationError, "Percentual deve ser um número inteiro (ex.: 10 para 10%)"
            end
          end
        check_length!("value", digits, 1, 13)
        [tp, digits]
      end

      def parse_pairs(data)
        tokens = data.to_s.split("|")
        tokens.pop if tokens.last == ""
        result = {}
        tokens.each_slice(2) { |key, value| result[key] = value }
        result
      end
    end
  end
end
