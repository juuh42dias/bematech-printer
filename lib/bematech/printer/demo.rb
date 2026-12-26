# frozen_string_literal: true

module Bematech
  class Printer
    # Recibo de demonstração usado pela CLI e pelos exemplos.
    module Demo
      module_function

      def receipt(columns: 48)
        Receipt.new(columns: columns) do |r|
          r.title "PADARIA DA JU", size: :double
          r.center "CNPJ: 12.345.678/0001-90  IE: 123.456.789"
          r.center "Rua das Flores, 123 - Centro - Curitiba/PR"
          r.center "Tel.: (41) 3333-4444"
          r.blank
          r.separator "="
          r.center "PEDIDO Nº 1042", bold: true
          r.center "26/12/2026 17:05  |  Operador: Juliana"
          r.separator "-"
          r.item "001", "Pão francês", qty: 0.5, unit: "KG", unit_price: 12.90, total: 6.45
          r.item "002", "Café especial coado 200ml", qty: 2, unit: "UN", unit_price: 8.50, total: 17.00
          r.item "003", "Pão de queijo mineiro (unidade)", qty: 3, unit: "UN", unit_price: 4.50, total: 13.50
          r.item "004", "Bolo de cenoura com cobertura de chocolate", qty: 1, unit: "UN",
                unit_price: 9.90, total: 9.90
          r.separator "-"
          r.total "Subtotal", 46.85
          r.total "Desconto", -4.00
          r.total "TOTAL", 42.85, bold: true, size: :double
          r.blank
          r.columns_row "FORMA", "VALOR", widths: [columns - 12, 11], align: %i[left right], bold: true
          r.columns_row "PIX", r.money(42.85, symbol: false), widths: [columns - 12, 11], align: %i[left right]
          r.columns_row "Troco", r.money(0, symbol: false), widths: [columns - 12, 11], align: %i[left right]
          r.blank
          r.center "Obrigado pela preferência!"
          r.center "Volte sempre!"
          r.blank
          r.center "Consulte sua NFC-e:", size: 1
          r.qr_code "https://www.fazenda.pr.gov.br/nfce/qrcode?p=chave&c=1&t=2", module_size: 4,
                    error_correction: :m, label: "QR Code (exemplo ilustrativo)"
          r.blank
          r.barcode "1234567890128", symbology: :ean13, height: 70, width: 3, hri: :below
          r.blank
          r.center "Documento sem valor fiscal - demonstração", italic: true
          r.feed(2)
          r.cut(feed: 3)
        end
      end
    end
  end
end
