# frozen_string_literal: true

RSpec.describe Bematech::Printer::Status do
  describe ".parse" do
    it "interpreta impressora online, com papel, tampa fechada e ESC/POS ativo" do
      # byte0: Wait=1 (0x10) | byte1: Cover=1 (0x80) + Drawer ok (0x10) + fixo (0x01)
      # byte2: 0 | byte3: CMD=1 (0x40) | byte4: firmware 1.2 (0x12)
      status = described_class.parse(bytes("10 91 00 40 12"))

      expect(status.online?).to be(true)
      expect(status.offline?).to be(false)
      expect(status.buffer_empty?).to be(true)
      expect(status.busy?).to be(false)
      expect(status.ok?).to be(true)
      expect(status.paper_low?).to be(false)
      expect(status.paper_out?).to be(false)
      expect(status.drawer_open?).to be(false)
      expect(status.cover_open?).to be(false)
      expect(status.error?).to be(false)
      expect(status.command_set).to eq(:esc_pos)
      expect(status.firmware).to eq("1.2")
      expect(status.firmware_version).to eq(1)
      expect(status.firmware_revision).to eq(2)
      expect(status.raw.bytesize).to eq(5)
    end

    it "interpreta problemas: offline, sem papel, tampa aberta, erros e ESC/Bema" do
      # byte0: offline (0x08), sem Wait (0x00) => ocupada
      # byte1: PNES 0x02 | PS 0x04 | NoPaper 0x20 | Error 0x40, Cover=0 (aberta), Drawer=0 (aberta)
      # byte2: CA 0x04 | CE 0x08 | NRE 0x20 | RE 0x40
      # byte3: HOH 0x04, CMD=0 (ESC/Bema)
      # byte4: 0xAB => firmware 10.11
      status = described_class.parse(bytes("08 66 6C 04 AB"))

      expect(status.online?).to be(false)
      expect(status.offline?).to be(true)
      expect(status.busy?).to be(true)
      expect(status.buffer_empty?).to be(false)
      expect(status.paper_low?).to be(true)
      expect(status.paper_out?).to be(true)
      expect(status.cover_open?).to be(true)
      expect(status.drawer_open?).to be(true)
      expect(status.error?).to be(true)
      expect(status.cutter_absent?).to be(true)
      expect(status.cutter_error?).to be(true)
      expect(status.non_recoverable_error?).to be(true)
      expect(status.recoverable_error?).to be(true)
      expect(status.head_overheated?).to be(true)
      expect(status.command_set).to eq(:esc_bema)
      expect(status.firmware).to eq("10.11")
      expect(status.ok?).to be(false)
    end

    it "expõe to_h" do
      hash = described_class.parse(bytes("10 91 00 40 12")).to_h
      expect(hash).to include(online: true, ok: true, command_set: :esc_pos, firmware: "1.2")
    end

    it "rejeita respostas curtas" do
      expect { described_class.parse(bytes("10 91")) }
        .to raise_error(Bematech::Printer::ValidationError, /5 bytes/)
    end
  end
end
