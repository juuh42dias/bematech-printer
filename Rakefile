# frozen_string_literal: true

require "fileutils"
require "open3"
require "rake"
require "rspec/core/rake_task"
require "rubygems/package"
require "tmpdir"

require_relative "lib/bematech/printer/version"

GEM_NAME = "bematech-printer"
VERSION = Bematech::Printer::VERSION
GEMSPEC_FILE = "#{GEM_NAME}.gemspec"
PKG_DIR = "pkg"
GEM_FILE = File.join(PKG_DIR, "#{GEM_NAME}-#{VERSION}.gem")

RSpec::Core::RakeTask.new(:spec)

# Ambiente limpo para rodar a gem instalada fora do Bundler.
def isolated_env(env = {})
  {
    "RUBYOPT" => nil,
    "RUBYLIB" => nil,
    "BUNDLE_GEMFILE" => nil,
    "BUNDLE_BIN_PATH" => nil,
    "BUNDLER_SETUP" => nil,
    "BUNDLER_VERSION" => nil
  }.merge(env)
end

def run_isolated(env, *command)
  ok = system(isolated_env(env), *command)
  raise "Comando falhou: #{command.join(' ')}" unless ok
end

def capture_isolated(env, *command)
  Open3.capture2(isolated_env(env), *command)
end

desc "Constrói a gem em #{GEM_FILE}"
task :build do
  FileUtils.mkdir_p(PKG_DIR)
  sh "gem", "build", GEMSPEC_FILE, "--output", GEM_FILE
end

desc "Roda os testes, constrói a gem e valida a instalação em ambiente isolado (sem publicar)"
task verify: :spec do
  Rake::Task[:build].invoke
  spec = Gem::Package.new(GEM_FILE).spec

  problems = []
  problems << "nome inesperado: #{spec.name}" unless spec.name == GEM_NAME
  problems << "versão inesperada: #{spec.version}" unless spec.version.to_s == VERSION
  problems << "versão do gemspec difere da constante VERSION" unless spec.version.to_s == VERSION
  %w[README.md CHANGELOG.md LICENSE.txt].each do |file|
    problems << "arquivo ausente no pacote: #{file}" unless spec.files.include?(file)
  end
  spec.executables.each do |exe|
    problems << "executável ausente no pacote: exe/#{exe}" unless spec.files.include?("exe/#{exe}")
  end
  if spec.files.any? { |file| file.start_with?("pkg/", ".bundle/", "tmp/") }
    problems << "pacote contém arquivos indevidos: #{spec.files.grep(%r{\A(pkg|\.bundle|tmp)/}).inspect}"
  end
  %w[homepage_uri source_code_uri changelog_uri bug_tracker_uri documentation_uri allowed_push_host rubygems_mfa_required].each do |key|
    problems << "metadata ausente no gemspec: #{key}" if spec.metadata[key].to_s.empty?
  end
  unless problems.empty?
    problems.each { |problem| warn "ERRO: #{problem}" }
    abort "verify falhou na validação do pacote."
  end

  Dir.mktmpdir("bematech-gem-verify") do |dir|
    gem_home = File.join(dir, "gems")
    env = { "GEM_HOME" => gem_home, "GEM_PATH" => gem_home }
    run_isolated(env, "gem", "install", "--local", "--no-document", "--install-dir", gem_home, GEM_FILE)

    bin_dir = File.join(gem_home, "bin")

    out, status = capture_isolated(env, File.join(bin_dir, "bematech-printer"), "--version")
    unless status.success? && out.strip == "bematech-printer #{VERSION}"
      abort "bematech-printer --version falhou: #{out.inspect}"
    end

    out, status = capture_isolated(env, File.join(bin_dir, "bematech-print-agent"), "--version")
    unless status.success? && out.strip == "bematech-print-agent #{VERSION}"
      abort "bematech-print-agent --version falhou: #{out.inspect}"
    end

    demo_path = File.join(dir, "demo.bin")
    run_isolated(env, File.join(bin_dir, "bematech-printer"), "demo", "--out", demo_path)
    unless File.size?(demo_path) && File.binread(demo_path).include?("PADARIA DA JU".b)
      abort "recibo de demonstração não foi gerado corretamente em #{demo_path}"
    end

    smoke = <<~RUBY
      require "bematech-printer"
      raise "versão" unless Bematech::Printer::VERSION == #{VERSION.inspect}

      printer = Bematech::Printer.new(model: :mp_4200_th, transport: :memory)
      bytes = printer.render { |b| b.reset.line("ok") }
      raise "render" unless bytes.include?("ok".b)
      raise "agent" unless Bematech::Printer::Agent.new(printers: { "a" => :memory }).printer_names == ["a"]
      raise "fiscal" unless Bematech::Printer::Fiscal.new(transport: :memory).build_packet(:read_x, "0|", sequence: 0).bytesize == 9

      image = Bematech::Printer::Image.parse("P4\\n8 1\\n\\xFF".b)
      raise "imagem" unless image.to_raster.width == 8
    RUBY
    run_isolated(env, RbConfig.ruby, "-e", smoke)
  end

  puts "Pacote validado: #{GEM_FILE} (#{spec.files.size} arquivos, #{File.size(GEM_FILE)} bytes)"
end

namespace :release do
  desc "Verificações estáticas de prontidão para publicação (gemspec, changelog, árvore git)"
  task :check do
    errors = []
    spec = Gem::Specification.load(GEMSPEC_FILE)
    if spec.nil?
      errors << "não foi possível carregar #{GEMSPEC_FILE}"
    else
      errors << "nome do gemspec deve ser #{GEM_NAME}" unless spec.name == GEM_NAME
      errors << "versão do gemspec (#{spec.version}) difere de VERSION (#{VERSION})" unless spec.version.to_s == VERSION
      errors << "summary ausente" if spec.summary.to_s.strip.empty?
      errors << "description ausente" if spec.description.to_s.strip.empty?
      errors << "authors ausente" if spec.authors.empty?
      errors << "email ausente" if spec.email.empty?
      errors << "licença ausente" unless spec.licenses.any?
      errors << "homepage ausente" if spec.homepage.to_s.empty?
      errors << "required_ruby_version ausente" unless spec.required_ruby_version
      errors << "executables vazio" if spec.executables.empty?
      %w[homepage_uri source_code_uri changelog_uri bug_tracker_uri documentation_uri rubygems_mfa_required allowed_push_host].each do |key|
        errors << "metadata #{key} ausente" if spec.metadata[key].to_s.empty?
      end
      unless spec.metadata["allowed_push_host"] == "https://rubygems.org"
        errors << "metadata allowed_push_host deve ser https://rubygems.org"
      end
      unless spec.metadata["rubygems_mfa_required"] == "true"
        errors << "metadata rubygems_mfa_required deve ser \"true\""
      end
      %w[README.md CHANGELOG.md LICENSE.txt].each do |file|
        errors << "arquivo obrigatório ausente: #{file}" unless spec.files.include?(file)
      end
    end

    changelog = File.read("CHANGELOG.md")
    unless changelog.match?(/^## \[#{Regexp.escape(VERSION)}\]/)
      errors << "CHANGELOG.md sem seção \"## [#{VERSION}]\""
    end
    errors << "RELEASING.md ausente" unless File.exist?("RELEASING.md")
    errors << "README.md ausente" unless File.exist?("README.md")
    errors << "workflow de release ausente" unless File.exist?(".github/workflows/release.yml")

    if system("git", "rev-parse", "--is-inside-work-tree", out: File::NULL, err: File::NULL)
      dirty = `git status --porcelain`.lines.map(&:chomp)
      unless dirty.empty?
        errors << "árvore git suja (faça commit antes de publicar): #{dirty.first(5).join('; ')}"
      end
    end

    if errors.empty?
      puts "Versão #{VERSION}: verificações estáticas OK."
      puts "Próximos passos: `bundle exec rake verify` e depois siga RELEASING.md."
    else
      errors.each { |error| warn "ERRO: #{error}" }
      abort "release:check falhou (#{errors.size} problema(s))."
    end
  end

  desc "Garante que a tag v#{VERSION} existe e aponta para o commit atual (HEAD)"
  task :tag_check do
    tag = "v#{VERSION}"
    tag_commit = `git rev-list -n 1 #{tag} 2>/dev/null`.strip
    head = `git rev-parse HEAD`.strip
    if tag_commit.empty?
      abort "Tag #{tag} não encontrada. Crie a tag no commit validado: git tag -a #{tag} -m \"#{GEM_NAME} #{VERSION}\" && git push origin #{tag}"
    end
    unless tag_commit == head
      abort "Tag #{tag} aponta para #{tag_commit[0, 7]}, mas HEAD é #{head[0, 7]}. " \
            "Faça bump de versão ou publique a partir do commit da tag."
    end
    puts "Tag #{tag} confere com HEAD (#{head[0, 7]})."
  end

  desc "Publica no RubyGems (irreversível; exige CONFIRM_PUBLISH=yes, credencial e tag no HEAD)"
  task rubygems: ["release:check", "release:tag_check", "verify"] do
    unless ENV["CONFIRM_PUBLISH"] == "yes"
      abort "Publicação cancelada. Rode novamente com CONFIRM_PUBLISH=yes somente depois de validar a gem " \
            "(veja RELEASING.md)."
    end
    credentials = File.expand_path("~/.gem/credentials")
    if ENV["GEM_HOST_API_KEY"].to_s.empty? && !File.exist?(credentials)
      abort "Credencial ausente: defina GEM_HOST_API_KEY (API key do RubyGems) ou configure ~/.gem/credentials."
    end

    puts "Publicando #{GEM_FILE} no RubyGems..."
    sh "gem", "push", GEM_FILE
  end
end

task default: :spec
