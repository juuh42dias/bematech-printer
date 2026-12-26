# frozen_string_literal: true

module Bematech
  class Printer
    # Perfis das impressoras suportadas.
    #
    # Os números de colunas e de pontos por linha seguem os manuais de
    # programação da Bematech:
    #   * 80 mm: 48 colunas (fonte normal), 576 pontos horizontais;
    #   * 58 mm: 32 colunas, 384 pontos horizontais.
    module Models
      SPECS = {
        mp_4200_th: {
          name: "Bematech MP-4200 TH / HS / ADV",
          columns: 48,
          max_dots: 576,
          modes: %i[esc_pos esc_bema],
          default_mode: :esc_pos,
          switchable: true,
          features: { qr: true, raster_image: true }
        },
        mp_4000_th: {
          name: "Bematech MP-4000 TH",
          columns: 48,
          max_dots: 576,
          modes: %i[esc_pos esc_bema],
          default_mode: :esc_pos,
          switchable: true,
          features: { qr: false, raster_image: true }
        },
        elgin_esc_pos: {
          name: "Elgin/Bematech ESC/POS 80 mm (i7 Plus, i8, i9, ix, Fitpos, BK-T681, MP-4200, MP-5100 TH, MP-100S)",
          columns: 48,
          max_dots: 576,
          modes: %i[esc_pos],
          default_mode: :esc_pos,
          switchable: false,
          features: { qr: true, raster_image: true }
        },
        esc_pos_58mm: {
          name: "Genérica 58 mm (ESC/POS)",
          columns: 32,
          max_dots: 384,
          modes: %i[esc_pos],
          default_mode: :esc_pos,
          switchable: false,
          features: { qr: true, raster_image: true }
        },
        esc_bema_generic: {
          name: "Genérica ESC/Bema (MP-2000, MP-3000, MP-4000, MP-5100 TH, MP-100S...)",
          columns: 48,
          max_dots: 576,
          modes: %i[esc_bema],
          default_mode: :esc_bema,
          switchable: false,
          features: { qr: false, raster_image: false }
        }
      }.freeze

      ALIASES = {
        "mp4200th" => :mp_4200_th,
        "mp4200" => :mp_4200_th,
        "mp_4200" => :mp_4200_th,
        "mp_4200_hs" => :mp_4200_th,
        "mp_4200_adv" => :mp_4200_th,
        "mp4200hs" => :mp_4200_th,
        "mp4200adv" => :mp_4200_th,
        "mp4000th" => :mp_4000_th,
        "mp4000" => :mp_4000_th,
        "mp_4000" => :mp_4000_th,
        "i7" => :elgin_esc_pos,
        "i7_plus" => :elgin_esc_pos,
        "i7plus" => :elgin_esc_pos,
        "i8" => :elgin_esc_pos,
        "i9" => :elgin_esc_pos,
        "ix" => :elgin_esc_pos,
        "fitpos" => :elgin_esc_pos,
        "bk_t681" => :elgin_esc_pos,
        "bkt681" => :elgin_esc_pos,
        "mp_2800" => :elgin_esc_pos,
        "mp_5100_th" => :elgin_esc_pos,
        "mp_5100" => :elgin_esc_pos,
        "mp_100s" => :elgin_esc_pos,
        "mp_100s_th" => :elgin_esc_pos,
        "elgin" => :elgin_esc_pos,
        "elgin_generic" => :elgin_esc_pos,
        "58mm" => :esc_pos_58mm,
        "58_mm" => :esc_pos_58mm,
        "generic_58mm" => :esc_pos_58mm,
        "esc_bema" => :esc_bema_generic,
        "generic" => :esc_bema_generic,
        "generic_esc_bema" => :esc_bema_generic
      }.freeze

      module_function

      def normalize(model)
        key = model.to_s.strip.downcase.gsub(/[\s\-]+/, "_")
        ALIASES.fetch(key, key.to_sym)
      end

      def resolve(model)
        key = normalize(model)
        spec = SPECS[key]
        unless spec
          raise ValidationError,
                "Modelo desconhecido: #{model.inspect}. Modelos disponíveis: #{SPECS.keys.join(', ')}"
        end
        [key, spec]
      end

      def names
        SPECS.keys
      end
    end
  end
end
