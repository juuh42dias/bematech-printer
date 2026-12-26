# frozen_string_literal: true

RSpec.describe Bematech::Printer::Image do
  describe "PNG" do
    it "decodifica RGB 8 bits, converte em luminância e gera raster 1 bit" do
      rows = raw_png_rows([
                            ("\xFF\x00\x00".b * 8), # vermelho puro: lum 76 (escuro)
                            ("\xFF\xFF\xFF".b * 8)  # branco: lum 255
                          ])
      png = build_png(width: 8, height: 2, color_type: 2, rows: rows)

      image = described_class.parse(png)
      expect(image.width).to eq(8)
      expect(image.height).to eq(2)
      expect(image.rows[0]).to eq([76] * 8)
      expect(image.rows[1]).to eq([255] * 8)

      raster = image.to_raster
      expect(raster.width).to eq(8)
      expect(raster.height).to eq(2)
      expect(raster.width_bytes).to eq(1)
      expect(hex(raster.data)).to eq("FF00")
    end

    it "compõe transparência (RGBA) sobre branco" do
      rows = raw_png_rows(["\xFF\x00\x00\x00".b + "\x00\x00\xFF\xFF".b])
      png = build_png(width: 2, height: 1, color_type: 6, rows: rows)

      image = described_class.parse(png)
      expect(image.rows[0]).to eq([255, 29])
      expect(hex(image.to_raster.data)).to eq("40")
    end

    it "decodifica PNG com paleta, tRNS e diferentes filtros" do
      palette = [255, 0, 0, 0, 255, 0, 0, 0, 255]
      png = build_png(width: 4, height: 1, color_type: 3, bit_depth: 8,
                      palette: palette, trns: [0],
                      rows: raw_png_rows(["\x00\x01\x02\x02".b]))
      image = described_class.parse(png)
      expect(image.rows[0]).to eq([255, 150, 29, 29])
      expect(hex(image.to_raster.data)).to eq("30")
    end

    it "decodifica PNG de 1 bit (cinza)" do
      png = build_png(width: 8, height: 1, color_type: 0, bit_depth: 1,
                      rows: raw_png_rows(["\xA0".b]))
      image = described_class.parse(png)
      expect(image.rows[0]).to eq([255, 0, 255, 0, 0, 0, 0, 0])
      expect(hex(image.to_raster.data)).to eq("5F")
    end

    it "decodifica PNG de 16 bits (usando o byte mais significativo)" do
      rows = raw_png_rows(["\xFF\x00\xFF\x00\xFF\x00".b])
      png = build_png(width: 1, height: 1, color_type: 2, bit_depth: 16, rows: rows)
      image = described_class.parse(png)
      expect(image.rows[0]).to eq([255])
    end

    it "desfiltra corretamente linhas com filtro Paeth" do
      # 2x2 RGB: linha 0 = (10,20,30) (40,50,60); linha 1 = (70,80,90) (100,110,120)
      top = [10, 20, 30, 40, 50, 60]
      bottom = [70, 80, 90, 100, 110, 120]
      bpp = 3
      filtered_bottom = bottom.each_with_index.map do |byte, i|
        left = i >= bpp ? bottom[i - bpp] : 0
        up = top[i]
        up_left = i >= bpp ? top[i - bpp] : 0
        (byte - paeth(left, up, up_left)) & 0xFF
      end
      rows = [("\x00".b + top.pack("C*")), ("\x04".b + filtered_bottom.pack("C*"))]
      png = build_png(width: 2, height: 2, color_type: 2, rows: rows)

      image = described_class.parse(png)
      expected = [[10, 20, 30, 40, 50, 60], [70, 80, 90, 100, 110, 120]].map do |pixels|
        pixels.each_slice(3).map { |r, g, b| (0.299 * r + 0.587 * g + 0.114 * b).round }
      end
      expect(image.rows).to eq(expected)
    end

    it "desfiltra linhas com filtros Sub, Up e Average" do
      # 2x1 cinza: linha única com filtro Sub: [100, 150] -> [100, 50]
      png_sub = build_png(width: 2, height: 1, color_type: 0, rows: [("\x01".b + [100, 50].pack("C*"))])
      expect(described_class.parse(png_sub).rows).to eq([[100, 150]])

      # 1x2 cinza: linha 0 = [100]; linha 1 = [150] com filtro Up -> [50]
      png_up = build_png(width: 1, height: 2, color_type: 0,
                         rows: [("\x00".b + [100].pack("C")), ("\x02".b + [50].pack("C"))])
      expect(described_class.parse(png_up).rows).to eq([[100], [150]])

      # 1x2 cinza: linha 0 = [100]; linha 1 = [150] com filtro Average -> 150 - floor(100/2) = 100
      png_avg = build_png(width: 1, height: 2, color_type: 0,
                          rows: [("\x00".b + [100].pack("C")), ("\x03".b + [100].pack("C"))])
      expect(described_class.parse(png_avg).rows).to eq([[100], [150]])
    end

    it "rejeita PNG entrelaçado, truncado ou com assinatura inválida" do
      pixels = raw_png_rows(["\xFF\xFF\xFF".b])
      interlaced = build_png(width: 1, height: 1, color_type: 2, rows: pixels, interlace: 1)
      expect { described_class.parse(interlaced) }.to raise_error(Bematech::Printer::ValidationError, /entrelaçado/)

      valid = build_png(width: 1, height: 1, color_type: 2, rows: pixels)
      truncated = valid.byteslice(0, 20)
      expect { described_class.parse(truncated) }.to raise_error(Bematech::Printer::ValidationError)

      expect { described_class.parse("GIF89a....") }.to raise_error(Bematech::Printer::ValidationError, /não suportado/)
    end
  end

  describe "PBM" do
    it "decodifica P4 binário" do
      pbm = "P4\n8 2\n".b + "\xFF\x00".b
      raster = described_class.parse(pbm).to_raster
      expect(hex(raster.data)).to eq("FF00")
    end

    it "decodifica P1 ASCII com comentários" do
      pbm = "P1\n# comentário\n3 2\n1 0 1\n0 1 0\n"
      raster = described_class.parse(pbm).to_raster
      expect(raster.width).to eq(3)
      expect(raster.height).to eq(2)
      expect(hex(raster.data)).to eq("A040")
    end

    it "rejeita PBM truncado" do
      expect { described_class.parse("P4\n16 4\n\xFF".b) }
        .to raise_error(Bematech::Printer::ValidationError, /truncado/)
    end
  end

  describe "redimensionamento, limiar e dithering" do
    it "redimensiona proporcionalmente para caber em max_width (vizinho mais próximo)" do
      bits = ("\xFF" * 2) * 2 + ("\x00" * 2) * 2 # 16x4: 2 linhas pretas, 2 brancas
      image = described_class.parse("P4\n16 4\n".b + bits)
      raster = image.to_raster(max_width: 8)

      expect(raster.width).to eq(8)
      expect(raster.height).to eq(2)
      expect(hex(raster.data)).to eq("FF00")
    end

    it "aplica limiar simples" do
      png = build_png(width: 8, height: 8, color_type: 0,
                      rows: raw_png_rows(Array.new(8) { [120] * 8 }.map { |row| row.pack("C*") }))
      image = described_class.parse(png)
      raster = image.to_raster(threshold: 128)
      expect(hex(raster.data)).to eq("FF" * 8)
    end

    it "aplica dithering de Floyd-Steinberg em tons médios" do
      png = build_png(width: 8, height: 8, color_type: 0,
                      rows: raw_png_rows(Array.new(8) { [120] * 8 }.map { |row| row.pack("C*") }))
      image = described_class.parse(png)
      raster = image.to_raster(threshold: 128, dither: true)
      bytes = raster.data.bytes
      expect(bytes.size).to eq(8)
      expect(bytes.uniq.size).to be > 1
      expect(bytes).not_to eq([0xFF] * 8)
      expect(bytes).not_to eq([0x00] * 8)
    end

    it "valida max_width e threshold" do
      image = described_class.parse("P4\n8 1\n\xFF".b)
      expect { image.to_raster(max_width: 0) }.to raise_error(Bematech::Printer::ValidationError, /max_width/)
      expect { image.to_raster(threshold: 300) }.to raise_error(Bematech::Printer::ValidationError, /threshold/)
    end
  end

  describe ".load" do
    it "carrega de arquivo, IO, bytes e objeto Image" do
      pbm = "P4\n8 1\n\xFF".b
      Dir.mktmpdir do |dir|
        path = File.join(dir, "img.pbm")
        File.binwrite(path, pbm)

        expect(described_class.load(path).to_raster.width).to eq(8)
        expect(described_class.load(Pathname.new(path)).to_raster.width).to eq(8)
        expect(described_class.load(StringIO.new(pbm)).to_raster.width).to eq(8)
        expect(described_class.load(pbm).to_raster.width).to eq(8)
        image = described_class.load(pbm)
        expect(described_class.load(image)).to equal(image)
      end
      expect { described_class.load("/caminho/que/nao/existe.png") }
        .to raise_error(Bematech::Printer::ValidationError, /não encontrado/)
      expect { described_class.load("dados\x00binarios") }
        .to raise_error(Bematech::Printer::ValidationError, /não suportado/)
    end
  end
end
