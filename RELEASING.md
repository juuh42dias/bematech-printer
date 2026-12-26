# Guia de release e publicação no RubyGems

Este documento descreve o caminho para validar a gem **antes** de publicá-la no
RubyGems e, quando a validação estiver concluída, fazer a primeira publicação
com segurança.

> **Status atual:** a `bematech-printer` **ainda não foi publicada no RubyGems**.
> Ela existe apenas no GitHub (`juuh42dias/bematech-printer`), com tags/releases
> contendo o `.gem` pronto para instalação e validação. O nome `bematech-printer`
> está livre no RubyGems (verificado em 26/12/2026).

## Princípios

- Nada é publicado automaticamente: o workflow **Release** só publica com
  `publish=true`, versão confirmada e tag apontando para o commit.
- Toda publicação passa antes por `rake release:check` + `rake verify`.
- `allowed_push_host` está fixado em `https://rubygems.org` no gemspec.
- `rubygems_mfa_required` está ativo: a conta RubyGems precisa ter MFA.
- Publicar é irreversível na prática (só dá para *yank*); por isso o roteiro
  abaixo separa **validar**, **preparar release** e **publicar**.

## 1. Validar localmente

```bash
bundle install
bundle exec rspec                 # suíte completa
bundle exec rake verify           # testes + build em pkg/ + instalação isolada + smoke tests
bundle exec rake release:check    # gemspec/changelog/árvore git (rode com a árvore limpa, após commit)
```

O `rake verify`:

1. roda todos os specs;
2. constrói `pkg/bematech-printer-<versão>.gem`;
3. confere nome, versão, arquivos obrigatórios, executáveis e metadados do gemspec;
4. instala a gem em um `GEM_HOME` temporário e testa `bematech-printer --version`,
   `bematech-print-agent --version`, `bematech-printer demo --out ...` e um
   smoke test da API pública (`require "bematech-printer"`, render em memória,
   agente e pacote fiscal).

Para inspecionar o pacote manualmente:

```bash
gem specification pkg/bematech-printer-0.1.0.gem
gem contents --show-install-dir # após instalar localmente
tar -xOf pkg/bematech-printer-0.1.0.gem data.tar.gz | tar -tzf -
```

## 2. Validar em impressora real (antes da primeira publicação)

A suíte automatizada cobre os bytes dos comandos e o protocolo, mas a validação
final é em hardware. Roteiro sugerido:

- [ ] **ESC/POS via TCP** (MP-4200 TH/HS/ADV, Elgin i9/i8 ou compatível):
      `bematech-printer status --host IP`, `bematech-printer text "Teste ção" --host IP --cut`
      e `bematech-printer demo --host IP`.
- [ ] **ESC/Bema**: `bematech-printer demo --mode esc_bema --host IP` (ou `--serial`).
      Conferir acentos, negrito, 2x, código de barras, QR Code e corte.
- [ ] **Serial/USB virtual**: `--serial /dev/ttyUSB0 --baud 115200` (ou `COM3` no Windows).
- [ ] **Gaveta**: `drawer_kick`/`r.drawer`; **status** com tampa aberta, sem papel e pouco papel.
- [ ] **Imagem**: `examples/print_image.rb --image logo.png` (ESC/POS; testar dithering).
- [ ] **Agente local**: `bematech-print-agent --printer caixa1=... --token ... --allow-origin ...`,
      testar `/health`, `/print`, CORS e token a partir do navegador do PDV.
- [ ] **Fiscal (ESC-ECF)** em impressora de homologação/treinamento (MP-4200 TH FI/FI II):
      `examples/fiscal_sale.rb --serial ... --dry-run` e depois sem `--dry-run`;
      testar `read_x`, venda com 2 itens, desconto, pagamento, `close_receipt`,
      `cancel_item`, `reduce_z` e `capture(4, 0)`.
      Confirmar que o firmware aceita os pacotes e que os limites de campos
      (ex.: CNPJ formatado, textos) se comportam como esperado.
- [ ] Registrar modelo, versão de firmware e eventuais diferenças no README/CHANGELOG.

Enquanto algo não estiver validado em hardware, mantenha a versão abaixo de
`1.0.0` e registre a limitação no CHANGELOG/README.

## 3. Preparar uma nova versão (quando for publicar)

1. Atualize a versão em `lib/bematech/printer/version.rb` (SemVer).
2. Adicione a seção correspondente no topo do `CHANGELOG.md`
   (`## [X.Y.Z] - AAAA-MM-DD`).
3. Atualize a documentação (README/RELEASING) se necessário.
4. Rode `bundle exec rspec` e `bundle exec rake verify`.
5. Faça commit, crie a tag e envie:

   ```bash
   git add -A
   git commit -m "release: vX.Y.Z"
   git tag -a vX.Y.Z -m "bematech-printer X.Y.Z"
   git push origin main
   git push origin vX.Y.Z
   ```

6. Crie/atualize a GitHub Release com o `.gem` validado:

   ```bash
   bundle exec rake build
   gh release create vX.Y.Z pkg/bematech-printer-X.Y.Z.gem \
     --title "bematech-printer X.Y.Z" --notes-file CHANGELOG.md
   ```

A tag `vX.Y.Z` **precisa** apontar para o commit que será publicado; o workflow
de publicação e o `rake release:rubygems` conferem isso.

## 4. Validar no GitHub Actions

- **CI** (push/PR): roda os specs em Ruby 3.1–4.0 e o job `package`
  (`release:check` + `verify`, com artefato `.gem`).
- **Release** (manual): aba **Actions → Release → Run workflow**.
  - `publish=false` (padrão): só valida e empacota; baixe o artefato
    `gem-package` e teste-o à vontade.
  - `publish=true`: habilita o job de publicação (veja abaixo).

## 5. Configurar credenciais no RubyGems

1. Crie/verifique sua conta em <https://rubygems.org> com MFA habilitado.
2. Gere uma **API key** em <https://rubygems.org/profile/api_keys> com escopo
   para publicar gems (`push_rubygem`; `index_rubygems` é opcional).
3. Guarde a chave **fora do repositório**:
   - No GitHub: crie o environment `rubygems` em
     **Settings → Environments** (recomendado: exigir revisores/aprovação) e
     cadastre o secret `RUBYGEMS_API_KEY` nele (ou nos secrets do repositório).
   - Localmente: `export GEM_HOST_API_KEY="..."` na sessão, ou configure
     `~/.gem/credentials` com `gem signin`.

> **Trusted publishing (opcional, depois da primeira publicação):** o RubyGems
> suporta OIDC via `rubygems/release-gem@v1`. Como a gem ainda não existe no
> RubyGems, o primeiro envio precisa ser por API key; depois você pode trocar o
> passo `gem push` pelo `rubygems/release-gem@v1` e remover o secret.

## 6. Publicar

### Opção A — GitHub Actions (recomendado)

1. Aba **Actions → Release → Run workflow**.
2. Selecione a tag `vX.Y.Z` como ref (não `main`).
3. Marque `publish=true` e preencha `confirm_version=X.Y.Z`.
4. Aguarde o job `verify` e aprove o environment `rubygems`, se houver revisores.
5. O job `publish` confere versão + tag + secret e executa `gem push`.

### Opção B — localmente

```bash
bundle exec rake release:rubygems
```

O task exige:

- árvore git limpa (`release:check`);
- tag `vX.Y.Z` no `HEAD` (`release:tag_check`);
- specs + `verify` passando;
- `CONFIRM_PUBLISH=yes`;
- `GEM_HOST_API_KEY` ou `~/.gem/credentials`.

Exemplo:

```bash
CONFIRM_PUBLISH=yes GEM_HOST_API_KEY="..." bundle exec rake release:rubygems
```

Se a chave exigir OTP, informe `GEM_HOST_OTP_CODE=123456`.

## 7. Depois de publicar

```bash
gem install bematech-printer -v X.Y.Z
bematech-printer --version
bundle exec rake verify   # garante que a versão local está consistente
```

- Confira a página da gem em `https://rubygems.org/gems/bematech-printer`.
- Verifique a documentação gerada e os links de metadados.
- Em caso de problema grave, remova a versão (ela deixa de poder ser instalada,
  mas continua listada): `gem yank bematech-printer -v X.Y.Z` e publique
  `X.Y.(Z+1)` corrigida.

## Solução de problemas

| Sintoma | Causa provável / solução |
|---|---|
| `release:check` reclama de árvore suja | Faça commit (ou `git stash`) antes de rodar |
| `Tag vX.Y.Z aponta para ...` | A tag foi criada em outro commit; faça bump de versão e crie a nova tag, ou publique a partir do commit da tag |
| `confirm_version difere da versão` | O input precisa ser exatamente a versão de `lib/bematech/printer/version.rb` |
| `Configure o secret RUBYGEMS_API_KEY` | Cadastre o secret no environment `rubygems` ou no repositório |
| `Gem already exists` / versão já publicada | Bump de versão; não é possível reenviar a mesma versão |
| `allowed_push_host` | O gemspec só permite `https://rubygems.org`; remova `--host` alternativo |
