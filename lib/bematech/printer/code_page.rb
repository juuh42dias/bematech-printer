# frozen_string_literal: true

module Bematech
  class Printer
    # Codificações de texto suportadas pelas impressoras Bematech.
    #
    # Cada página de código possui um número próprio em cada conjunto de comandos
    # (ESC/POS e ESC/Bema), conforme os manuais de programação da MP-4000 TH e
    # MP-4200 TH. O Ruby não possui a página CP858 nativamente; por isso ela é
    # montada a partir da CP850 trocando o byte 0xD5 pelo símbolo do Euro.
    module CodePage
      PAGES = {
        cp437: { encoding: "IBM437", esc_pos: 0, esc_bema: 3 },
        cp850: { encoding: "IBM850", esc_pos: 2, esc_bema: 2 },
        cp860: { encoding: "IBM860", esc_pos: 3, esc_bema: 4 },
        cp858: { encoding: "IBM850", esc_pos: 19, esc_bema: 5, cp858: true },
        cp866: { encoding: "IBM866", esc_pos: 17, esc_bema: 6 },
        cp864: { encoding: "IBM864", esc_pos: 22, esc_bema: 7 },
        utf8: { encoding: "UTF-8", esc_pos: nil, esc_bema: 8 }
      }.freeze

      ALIASES = {
        "437" => :cp437, "cp437" => :cp437, "pc437" => :cp437,
        "850" => :cp850, "cp850" => :cp850, "pc850" => :cp850, "latin1" => :cp850,
        "860" => :cp860, "cp860" => :cp860, "pc860" => :cp860, "portuguese" => :cp860,
        "858" => :cp858, "cp858" => :cp858, "pc858" => :cp858,
        "866" => :cp866, "cp866" => :cp866, "pc866" => :cp866,
        "864" => :cp864, "cp864" => :cp864, "pc864" => :cp864,
        "utf8" => :utf8, "utf-8" => :utf8, "unicode" => :utf8
      }.freeze

      module_function

      def normalize(page)
        key = page.to_s.strip.downcase
        ALIASES.fetch(key) do
          raise ValidationError,
                "Code page desconhecida: #{page.inspect}. Use uma de: #{PAGES.keys.join(', ')}"
        end
      end

      # Número do comando ESC t para o protocolo informado (:esc_pos ou :esc_bema).
      def code_for(page, protocol)
        spec = PAGES.fetch(normalize(page))
        value = spec[protocol.to_sym]
        raise UnsupportedError, "Code page #{page} não suportada no modo #{protocol}" if value.nil?

        value
      end

      # Converte o texto UTF-8 para bytes na página de código configurada.
      # Caracteres não representáveis viram "?".
      def encode(text, page)
        page = normalize(page)
        utf8 = text.to_s.encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: "?")
        return utf8.b if page == :utf8

        spec = PAGES.fetch(page)
        if spec[:cp858]
          utf8.gsub("€", "\u0001")
              .encode("IBM850", invalid: :replace, undef: :replace, replace: "?")
              .b
              .tr("\x01".b, "\xD5".b)
        else
          utf8.encode(spec[:encoding], invalid: :replace, undef: :replace, replace: "?").b
        end
      end
    end
  end
end
