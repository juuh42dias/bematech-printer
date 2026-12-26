# frozen_string_literal: true

require_relative "lib/bematech/printer/version"

Gem::Specification.new do |spec|
  spec.name = "bematech-printer"
  spec.version = Bematech::Printer::VERSION
  spec.authors = ["Juliana Dias"]
  spec.email = ["hello@juliana.dev"]

  spec.summary = "Impressão em impressoras térmicas e fiscais Bematech (ESC/POS, ESC/Bema e ESC-ECF)."
  spec.description = "Gem Ruby sem dependências externas para integrar sistemas web de PDV/ERP às " \
                     "impressoras térmicas e fiscais Bematech/Elgin: comandos ESC/POS e ESC/Bema, " \
                     "recibos de PDV, imagens em raster, protocolo fiscal ESC-ECF (MP-4200 TH FI), " \
                     "transportes TCP/serial/spool/HTTP e agente local de impressão."
  spec.homepage = "https://github.com/juuh42dias/bematech-printer"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.1"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "#{spec.homepage}/tree/main"
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["documentation_uri"] = "#{spec.homepage}#readme"
  spec.metadata["bug_tracker_uri"] = "#{spec.homepage}/issues"
  spec.metadata["rubygems_mfa_required"] = "true"
  spec.metadata["allowed_push_host"] = "https://rubygems.org"

  spec.files = Dir[
    "lib/**/*.rb",
    "exe/*",
    "examples/*.rb",
    "README.md",
    "CHANGELOG.md",
    "LICENSE.txt"
  ].sort
  spec.bindir = "exe"
  spec.executables = %w[bematech-printer bematech-print-agent]
  spec.require_paths = ["lib"]
end
