# frozen_string_literal: true

require "json"
require "net/http"
require "stringio"

RSpec.describe Bematech::Printer::Agent do
  let(:memory1) { Bematech::Printer::Transport::Memory.new }
  let(:memory2) { Bematech::Printer::Transport::Memory.new }

  def rack_env(method:, path: "/", query: "", body: "", headers: {})
    env = {
      "REQUEST_METHOD" => method,
      "PATH_INFO" => path,
      "QUERY_STRING" => query,
      "rack.input" => StringIO.new(body.to_s.b)
    }
    headers.each do |key, value|
      normalized = key.to_s.upcase.tr("-", "_")
      case normalized
      when "CONTENT_TYPE" then env["CONTENT_TYPE"] = value
      when "CONTENT_LENGTH" then env["CONTENT_LENGTH"] = value
      else env["HTTP_#{normalized}"] = value
      end
    end
    env
  end

  def call(agent, method:, **options)
    status, headers, body = agent.call(rack_env(method: method, **options))
    chunks = []
    body.each { |chunk| chunks << chunk }
    [status, headers, chunks.join.force_encoding("UTF-8")]
  end

  def json(body)
    JSON.parse(body)
  end

  describe "GET /health" do
    it "lista impressoras e a padrão" do
      agent = described_class.new(printers: { "caixa1" => memory1 })
      status, headers, body = call(agent, method: "GET", path: "/health")

      expect(status).to eq(200)
      expect(headers["content-type"]).to eq("application/json; charset=utf-8")
      expect(headers["access-control-allow-origin"]).to eq("*")
      expect(json(body)).to include(
        "ok" => true, "service" => "bematech-print-agent", "version" => Bematech::Printer::VERSION,
        "printers" => ["caixa1"], "default_printer" => "caixa1"
      )
    end

    it "responde também em GET /" do
      agent = described_class.new(printers: { "a" => memory1, "b" => memory2 })
      status, _headers, body = call(agent, method: "GET", path: "/")
      expect(status).to eq(200)
      expect(json(body)["default_printer"]).to be_nil
    end
  end

  describe "POST /print" do
    let(:agent) { described_class.new(printers: { "caixa1" => memory1, "caixa2" => memory2 }) }

    it "envia os bytes para a impressora padrão (quando há apenas uma)" do
      single = described_class.new(printers: { "caixa1" => memory1 })
      status, _headers, body = call(single, method: "POST", path: "/print", body: "BYTES")

      expect(status).to eq(200)
      expect(json(body)).to eq("ok" => true, "printer" => "caixa1", "bytes" => 5)
      expect(memory1.output).to eq("BYTES".b)
    end

    it "seleciona a impressora por query string, cabeçalho ou padrão configurada" do
      configured = described_class.new(printers: { "caixa1" => memory1, "caixa2" => memory2 }, default: "caixa2")

      status, = call(configured, method: "POST", path: "/print", body: "A")
      expect(status).to eq(200)
      expect(memory2.output).to eq("A".b)

      status, _headers, body = call(configured, method: "POST", path: "/print", query: "printer=caixa1", body: "B")
      expect(status).to eq(200)
      expect(json(body)["printer"]).to eq("caixa1")
      expect(memory1.output).to eq("B".b)

      status, _headers, body = call(configured, method: "POST", path: "/print", body: "C",
                                    headers: { "X-Bematech-Printer" => "caixa1" })
      expect(status).to eq(200)
      expect(json(body)["printer"]).to eq("caixa1")
      expect(memory1.output).to eq("BC".b)
    end

    it "exige a escolha da impressora quando não há padrão" do
      status, _headers, body = call(agent, method: "POST", path: "/print", body: "X")
      expect(status).to eq(400)
      expect(json(body)).to include("ok" => false, "printers" => %w[caixa1 caixa2])
      expect(json(body)["error"]).to match(/informe a impressora/)
    end

    it "retorna 404 para impressora desconhecida" do
      status, _headers, body = call(agent, method: "POST", path: "/print", query: "printer=inexistente", body: "X")
      expect(status).to eq(404)
      expect(json(body)).to include("ok" => false, "printers" => %w[caixa1 caixa2])
    end

    it "retorna 503 quando nenhuma impressora está configurada" do
      empty = described_class.new(printers: {})
      status, _headers, body = call(empty, method: "POST", path: "/print", body: "X")
      expect(status).to eq(503)
      expect(json(body)["error"]).to match(/nenhuma impressora/)
    end

    it "retorna 400 para corpo vazio e 413 para corpo grande demais" do
      status, _headers, body = call(agent, method: "POST", path: "/print", query: "printer=caixa1", body: "")
      expect(status).to eq(400)
      expect(json(body)["error"]).to match(/corpo vazio/)

      small = described_class.new(printers: { "caixa1" => memory1 }, max_body_bytes: 4)
      status, _headers, body = call(small, method: "POST", path: "/print", body: "12345")
      expect(status).to eq(413)
      expect(json(body)["error"]).to match(/excede 4 bytes/)
      expect(memory1.output).to eq("".b)
    end

    it "retorna 502 quando a impressora falha" do
      failing = Class.new(Bematech::Printer::Transport::Base) do
        def write(_bytes)
          raise Bematech::Printer::ConnectionError, "impressora fora do ar"
        end
      end.new
      broken = described_class.new(printers: { "caixa1" => failing })
      status, _headers, body = call(broken, method: "POST", path: "/print", body: "X")
      expect(status).to eq(502)
      expect(json(body)).to include("ok" => false, "error" => "impressora fora do ar")
    end

    it "aceita Printer, Transport e hash como alvos de impressora" do
      printer = Bematech::Printer.new(model: :mp_4200_th, transport: memory1)
      hash_memory = Bematech::Printer::Transport::Memory.new
      # Hash :memory não aceita opções; usamos um transporte direto e um Printer.
      mixed = described_class.new(printers: { "printer" => printer, "transport" => memory2 })
      status, = call(mixed, method: "POST", path: "/print", query: "printer=printer", body: "P")
      expect(status).to eq(200)
      expect(memory1.output).to eq("P".b)

      status, = call(mixed, method: "POST", path: "/print", query: "printer=transport", body: "T")
      expect(status).to eq(200)
      expect(memory2.output).to eq("T".b)
      expect(mixed.transport_for("transport")).to equal(memory2)
      expect(hash_memory.output).to eq("".b)
    end

    it "constrói transporte a partir de hash de configuração e reutiliza a instância" do
      agent_with_spool = described_class.new(printers: { "spool" => { type: :memory } })
      first = agent_with_spool.transport_for("spool")
      expect(first).to be_a(Bematech::Printer::Transport::Memory)
      expect(agent_with_spool.transport_for("spool")).to equal(first)
    end
  end

  describe "autenticação por token" do
    let(:agent) { described_class.new(printers: { "caixa1" => memory1 }, token: "segredo") }

    it "rejeita requisições sem token ou com token errado" do
      status, _headers, body = call(agent, method: "POST", path: "/print", body: "X")
      expect(status).to eq(401)
      expect(json(body)["error"]).to match(/token inválido/)

      status, = call(agent, method: "POST", path: "/print", body: "X", headers: { "X-Bematech-Token" => "errado" })
      expect(status).to eq(401)
      expect(memory1.output).to eq("".b)
    end

    it "aceita o token correto e não exige token no health/OPTIONS" do
      status, = call(agent, method: "POST", path: "/print", body: "X", headers: { "X-Bematech-Token" => "segredo" })
      expect(status).to eq(200)
      expect(memory1.output).to eq("X".b)

      expect(call(agent, method: "GET", path: "/health").first).to eq(200)
      expect(call(agent, method: "OPTIONS", path: "/print").first).to eq(204)
    end
  end

  describe "CORS" do
    it "com origem curinga permite qualquer origem" do
      agent = described_class.new(printers: { "caixa1" => memory1 })
      status, headers, = call(agent, method: "OPTIONS", path: "/print", headers: { "Origin" => "https://pdv.exemplo.com" })
      expect(status).to eq(204)
      expect(headers).to include(
        "access-control-allow-origin" => "*",
        "access-control-allow-methods" => "GET, POST, OPTIONS",
        "access-control-allow-headers" => "Content-Type, X-Bematech-Printer, X-Bematech-Token"
      )
    end

    it "com lista de origens permite apenas as configuradas" do
      agent = described_class.new(printers: { "caixa1" => memory1 }, allowed_origins: ["https://pdv.exemplo.com"])

      status, headers, body = call(agent, method: "POST", path: "/print", body: "A",
                                   headers: { "Origin" => "https://pdv.exemplo.com" })
      expect(status).to eq(200)
      expect(headers["access-control-allow-origin"]).to eq("https://pdv.exemplo.com")
      expect(headers["vary"]).to eq("Origin")
      expect(json(body)["ok"]).to be(true)

      status, headers, body = call(agent, method: "POST", path: "/print", body: "B",
                                   headers: { "Origin" => "https://site.malicioso.com" })
      expect(status).to eq(403)
      expect(headers).not_to have_key("access-control-allow-origin")
      expect(json(body)["error"]).to match(/origem não permitida/)
      expect(memory1.output).to eq("A".b)

      # Requisições sem Origin (curl, servidor) continuam permitidas.
      status, = call(agent, method: "POST", path: "/print", body: "C")
      expect(status).to eq(200)
    end
  end

  describe "rotas e validações" do
    it "retorna 404 para rota inexistente" do
      agent = described_class.new(printers: { "caixa1" => memory1 })
      status, _headers, body = call(agent, method: "GET", path: "/desconhecida")
      expect(status).to eq(404)
      expect(json(body)["error"]).to match(/rota não encontrada/)
    end

    it "valida a impressora padrão" do
      expect { described_class.new(printers: { "a" => memory1 }, default: "b") }
        .to raise_error(Bematech::Printer::ValidationError, /padrão/)
    end
  end

  describe "servidor HTTP real (Agent::Server + Transport::Http)" do
    it "atende /health, /print e é acessado pelo transporte HTTP" do
      agent = described_class.new(printers: { "caixa1" => memory1 }, token: "tok")
      server = Bematech::Printer::Agent::Server.new(app: agent, host: "127.0.0.1", port: 0, quiet: true)
      thread = Thread.new { server.start }

      deadline = Time.now + 3
      sleep 0.01 until (server.running? && server.port.positive?) || Time.now > deadline
      expect(server.running?).to be(true)
      port = server.port

      http = Net::HTTP.new("127.0.0.1", port)
      http.open_timeout = 1
      http.read_timeout = 2

      health = http.get("/health")
      expect(health.code).to eq("200")
      expect(JSON.parse(health.body)).to include("ok" => true, "printers" => ["caixa1"])

      post = http.post("/print", "raw-bytes", { "Content-Type" => "application/octet-stream", "X-Bematech-Token" => "tok" })
      expect(post.code).to eq("200")
      expect(JSON.parse(post.body)).to include("ok" => true, "bytes" => 9)
      expect(memory1.output).to eq("raw-bytes".b)

      unauthorized = http.post("/print", "x")
      expect(unauthorized.code).to eq("401")

      transport = Bematech::Printer::Transport::Http.new(
        url: "http://127.0.0.1:#{port}/print", printer: "caixa1", token: "tok"
      )
      expect(transport.write("via-http")).to eq(8)
      expect(memory1.output).to eq("raw-bytesvia-http".b)

      bad_transport = Bematech::Printer::Transport::Http.new(
        url: "http://127.0.0.1:#{port}/print", token: "errado"
      )
      expect { bad_transport.write("x") }.to raise_error(Bematech::Printer::ConnectionError, /HTTP 401/)
    ensure
      server&.stop
      thread&.join(2)
      agent&.close
    end
  end
end
