# frozen_string_literal: true

module Bematech
  class Printer
    # Status estendido devolvido por GS F8h 31 (5 bytes), conforme manual da
    # MP-4200 TH / MP-4000 TH (seção "Printer extended status enquiry").
    #
    # Byte 0: status da impressora
    #   bit 2 OVR (overrun) | bit 3 Offline | bit 4 Wait (1 = buffer vazio) | bits 5-6 BufStat
    # Byte 1: status offline
    #   bit 1 PNES (pouco papel) | bit 2 PS (sem papel) | bit 4 Drawer | bit 5 NoPaper
    #   bit 6 Error | bit 7 Cover (0 = tampa aberta)
    # Byte 2: erros
    #   bit 2 CA (sem guilhotina) | bit 3 CE (erro guilhotina) | bit 5 NRE | bit 6 RE
    # Byte 3: cabeçote / conjunto de comandos
    #   bit 2 HOH (sobreaquecimento) | bit 6 CMD (0 = ESC/Bema, 1 = ESC/POS)
    # Byte 4: versão de firmware (nibble alto = versão, nibble baixo = revisão)
    class Status
      attr_reader :raw, :bytes

      def self.parse(raw)
        new(raw)
      end

      def initialize(raw)
        @raw = raw.to_s.b
        raise ValidationError, "Status inválido: esperados 5 bytes, recebidos #{@raw.bytesize}" if @raw.bytesize < 5

        @bytes = @raw.bytes.first(5)
      end

      def printer_byte = @bytes[0]
      def offline_byte = @bytes[1]
      def error_byte = @bytes[2]
      def head_byte = @bytes[3]
      def firmware_byte = @bytes[4]

      # Overrun: impressora pronta para receber, perdeu dados por excesso.
      def overrun?
        flag?(printer_byte, 0x04)
      end

      def offline?
        flag?(printer_byte, 0x08)
      end

      def online?
        !offline?
      end

      # Bit Wait = 1 indica buffer vazio aguardando dados; 0 indica imprimindo.
      def buffer_empty?
        flag?(printer_byte, 0x10)
      end

      def busy?
        !buffer_empty?
      end

      def buffer_status
        (printer_byte >> 5) & 0x03
      end

      def paper_low?
        flag?(offline_byte, 0x02)
      end

      def paper_out?
        flag?(offline_byte, 0x04) || flag?(offline_byte, 0x20)
      end

      def drawer_open?
        !flag?(offline_byte, 0x10)
      end

      def error?
        flag?(offline_byte, 0x40)
      end

      def cover_open?
        !flag?(offline_byte, 0x80)
      end

      def cutter_absent?
        flag?(error_byte, 0x04)
      end

      def cutter_error?
        flag?(error_byte, 0x08)
      end

      def non_recoverable_error?
        flag?(error_byte, 0x20)
      end

      def recoverable_error?
        flag?(error_byte, 0x40)
      end

      def head_overheated?
        flag?(head_byte, 0x04)
      end

      # Conjunto de comandos ativo na impressora no momento da consulta.
      def command_set
        flag?(head_byte, 0x40) ? :esc_pos : :esc_bema
      end

      def firmware_version
        (firmware_byte >> 4) & 0x0F
      end

      def firmware_revision
        firmware_byte & 0x0F
      end

      def firmware
        "#{firmware_version}.#{firmware_revision}"
      end

      def ok?
        online? && !paper_out? && !cover_open? && !error? && !cutter_error? && !head_overheated? &&
          !recoverable_error? && !non_recoverable_error?
      end

      def to_h
        {
          online: online?,
          busy: busy?,
          buffer_empty: buffer_empty?,
          overrun: overrun?,
          paper_low: paper_low?,
          paper_out: paper_out?,
          drawer_open: drawer_open?,
          cover_open: cover_open?,
          error: error?,
          cutter_absent: cutter_absent?,
          cutter_error: cutter_error?,
          head_overheated: head_overheated?,
          recoverable_error: recoverable_error?,
          non_recoverable_error: non_recoverable_error?,
          command_set: command_set,
          firmware: firmware,
          ok: ok?
        }
      end

      def inspect
        "#<#{self.class.name} online=#{online?} paper_out=#{paper_out?} paper_low=#{paper_low?} " \
          "cover_open=#{cover_open?} drawer_open=#{drawer_open?} command_set=#{command_set} " \
          "firmware=#{firmware} ok=#{ok?}>"
      end

      private

      def flag?(byte, mask)
        (byte & mask) != 0
      end
    end
  end
end
