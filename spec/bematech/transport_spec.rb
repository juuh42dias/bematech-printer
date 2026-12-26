# frozen_string_literal: true

require "pty"

RSpec.describe "Transportes" do
  describe Bematech::Printer::Transport::Memory do
    subject(:transport) { described_class.new }

    it "acumula a saída e devolve os bytes enfileirados em #read" do
      expect(transport.write("abc")).to eq(3)
      expect(transport.write("def")).to eq(3)
      expect(transport.output).to eq("abcdef".b)
      expect(transport.chunks).to eq(["abc".b, "def".b])

      transport.stub_read("12345")
      expect(transport.read(2)).to eq("12".b)
      expect(transport.read(10)).to eq("345".b)
      expect(transport.read(10)).to eq("".b)

      transport.clear!
      expect(transport.output).to eq("".b)
      expect(transport.read(1)).to eq("".b)

      expect(transport.connected?).to be(true)
      transport.close
      expect(transport.connected?).to be(false)
    end
  end

  describe Bematech::Printer::Transport::Spool do
    it "grava/sobrescreve o arquivo e suporta append" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "saida.bin")
        transport = described_class.new(path: path)
        expect(transport.write("primeiro")).to eq(8)
        expect(File.binread(path)).to eq("primeiro")

        transport.write("segundo")
        expect(File.binread(path)).to eq("segundo")

        appender = described_class.new(path: path, append: true)
        appender.write("+mais")
        expect(File.binread(path)).to eq("segundo+mais")
      end
    end

    it "levanta ConnectionError ao falhar a gravação e não suporta leitura" do
      transport = described_class.new(path: "/nao/existe/diretorio/saida.bin")
      expect { transport.write("x") }.to raise_error(Bematech::Printer::ConnectionError, /Falha ao gravar/)
      expect { described_class.new(path: "/tmp/x").read }.to raise_error(Bematech::Printer::UnsupportedError)
    end
  end

  describe Bematech::Printer::Transport do
    it "constrói e converte transportes" do
      expect(described_class.build(:memory)).to be_a(Bematech::Printer::Transport::Memory)
      expect(described_class.build(type: :spool, path: "/tmp/a.bin")).to be_a(Bematech::Printer::Transport::Spool)
      expect(described_class.build({ type: :spool, path: "/tmp/a.bin" })).to be_a(Bematech::Printer::Transport::Spool)
      expect(described_class.coerce({ type: :tcp, host: "127.0.0.1", port: 9100 })).to be_a(Bematech::Printer::Transport::Tcp)
      memory = Bematech::Printer::Transport::Memory.new
      expect(described_class.coerce(memory)).to equal(memory)
      expect(described_class.coerce("memory")).to be_a(Bematech::Printer::Transport::Memory)
      expect { described_class.coerce(123) }.to raise_error(Bematech::Printer::ValidationError)
      expect { described_class.build(:foo) }.to raise_error(Bematech::Printer::ValidationError, /desconhecido/)
    end
  end

  describe Bematech::Printer::Transport::Tcp do
    it "envia os bytes para um servidor TCP local" do
      server = TCPServer.new("127.0.0.1", 0)
      port = server.addr[1]
      received = +"".b

      thread = Thread.new do
        client = server.accept
        client.binmode
        received << client.read(5)
        client.write("OK")
        client.close
      end

      transport = described_class.new(host: "127.0.0.1", port: port, connect_timeout: 1, write_timeout: 1)
      expect(transport.write("hello")).to eq(5)
      thread.join(2)
      expect(received).to eq("hello".b)
      expect(transport.connected?).to be(true)
      transport.close
      expect(transport.connected?).to be(false)
    ensure
      server&.close
    end

    it "consulta status via TCP (escrita + leitura na mesma conexão)" do
      server = TCPServer.new("127.0.0.1", 0)
      port = server.addr[1]
      status_bytes = bytes("10 91 00 40 12")
      received = +"".b

      thread = Thread.new do
        client = server.accept
        client.binmode
        received << client.read(3)
        client.write(status_bytes)
        client.flush
        sleep 0.2
        client.close
      end

      printer = Bematech::Printer.new(model: :mp_4200_th, host: "127.0.0.1", port: port)
      status = printer.status(timeout: 1)
      expect(hex(received)).to eq("1DF831")
      expect(status.online?).to be(true)
      expect(status.firmware).to eq("1.2")
      printer.close
    ensure
      thread&.join(2)
      server&.close
    end

    it "levanta ConnectionError quando a porta está fechada" do
      probe = TCPServer.new("127.0.0.1", 0)
      port = probe.addr[1]
      probe.close

      transport = described_class.new(host: "127.0.0.1", port: port, connect_timeout: 0.5)
      expect { transport.write("x") }.to raise_error(Bematech::Printer::ConnectionError, /conectar/)
      expect(transport.connected?).to be(false)
    end

    it "valida o host" do
      expect { described_class.new(host: "") }.to raise_error(Bematech::Printer::ValidationError, /host/)
    end
  end

  describe Bematech::Printer::Transport::Serial do
    it "monta os argumentos do stty" do
      transport = described_class.new(path: "/dev/ttyUSB0", baud: 9600)
      expect(transport.stty_arguments).to eq(["9600", "cs8", "-cstopb", "-parenb", "-crtscts -ixon -ixoff", "raw", "-echo"])

      custom = described_class.new(path: "/dev/ttyUSB0", baud: 115_200, data_bits: 7, stop_bits: 2,
                                   parity: :even, flow_control: :rts_cts)
      expect(custom.stty_arguments).to eq(["115200", "cs7", "cstopb", "parenb -parodd", "crtscts -ixon -ixoff", "raw", "-echo"])

      odd = described_class.new(path: "/dev/ttyUSB0", parity: :odd, flow_control: :xon_xoff)
      expect(odd.stty_arguments).to include("parenb parodd", "-crtscts ixon ixoff")

      expect { described_class.new(path: "/dev/ttyUSB0", parity: :mark).stty_arguments }
        .to raise_error(Bematech::Printer::ValidationError, /Paridade/)
      expect { described_class.new(path: "/dev/ttyUSB0", flow_control: :dsr).stty_arguments }
        .to raise_error(Bematech::Printer::ValidationError, /fluxo/)
      expect { described_class.new(path: "/dev/ttyUSB0", data_bits: 9).stty_arguments }
        .to raise_error(Bematech::Printer::ValidationError, /data_bits/)
    end

    it "escreve e lê em uma pseudo-terminal (POSIX)" do
      skip "PTY não disponível no Windows" if RbConfig::CONFIG["host_os"] =~ /mswin|mingw/

      master, slave = PTY.open
      path = slave.path
      slave.close

      transport = described_class.new(path: path, baud: 115_200, read_timeout: 0.5)
      begin
        expect(transport.write("hello")).to eq(5)
        expect(read_with_timeout(master, 5)).to eq("hello".b)

        master.write("world")
        expect(transport.read(5, timeout: 1)).to eq("world".b)
        expect(transport.connected?).to be(true)
      ensure
        transport.close
        master.close
      end
    end

    it "levanta ConnectionError para porta inexistente" do
      transport = described_class.new(path: "/dev/nao-existe-bematech", configure: false)
      expect { transport.write("x") }.to raise_error(Bematech::Printer::ConnectionError, /porta serial/)
    end

    def read_with_timeout(io, count)
      buffer = +"".b
      deadline = Time.now + 2
      while buffer.bytesize < count && Time.now < deadline
        ready = IO.select([io], nil, nil, 0.2)
        next unless ready

        begin
          buffer << io.read_nonblock(count - buffer.bytesize).b
        rescue IO::WaitReadable, EOFError
          next
        end
      end
      buffer
    end
  end

  describe Bematech::Printer::Transport::Http do
    it "valida a URL" do
      expect { described_class.new(url: "ftp://exemplo.com/x") }
        .to raise_error(Bematech::Printer::ValidationError, /URL inválida/)
    end
  end
end
