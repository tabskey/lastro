# Lastro

Fluxo de concessão de crédito em microsserviços: cadastro, proposta por score e cartões, ligados por mensageria assíncrona.

## Telas

<!-- Prints e GIF das telas entram aqui (sem arquivos ainda):
![Cadastro](docs/images/cadastro.png)
![Painel](docs/images/painel.png)
![Fluxo](docs/images/fluxo.gif)
-->

Em breve.

## O que é

Simulação de um fluxo de concessão de crédito: o cliente se cadastra, recebe uma proposta baseada em score e, se aprovado, recebe um cartão e pode pedir um segundo. Os serviços se comunicam por mensageria assíncrona (RabbitMQ), com outbox para não perder eventos.

Princípio guia: simples, explicável e realista. Este repo é a porta de entrada do projeto: visão geral, documentação e ambiente local.

## Repositórios

| Repo | Responsabilidade |
|---|---|
| [lastro-customers](https://github.com/tabskey/lastro-customers) | Cadastro de clientes, autenticação (JWT + refresh), seed de demonstração; publica `ClienteCadastrado` |
| [lastro-proposals](https://github.com/tabskey/lastro-proposals) | Consome `ClienteCadastrado`, consulta o bureau (fake), gera a proposta e publica `PropostaGerada` |
| [lastro-cards](https://github.com/tabskey/lastro-cards) | Consome `PropostaGerada`, emite o 1º cartão e permite pedir o 2º |
| [lastro-web](https://github.com/tabskey/lastro-web) | Cadastro, login e painel com proposta e cartões (React + Vite + Tailwind, servido por nginx) |

## Fluxo

Diagrama completo em [ARCHITECTURE.md, seção 3](ARCHITECTURE.md#3-visão-geral). Resumo:

1. O usuário se cadastra (`POST /api/v1/clientes`) e o customers publica `ClienteCadastrado`.
2. O proposals consome o evento, consulta o score e aplica a política de crédito.
3. O proposals salva a proposta e publica `PropostaGerada`.
4. Se aprovada, o cards emite o 1º cartão e, conforme a faixa, permite pedir o 2º.
5. O frontend faz login e mostra proposta e cartões; enquanto não existem, trata como "em análise".

## Como rodar

O T-002 traz o `docker-compose.yml` só com as dependências (RabbitMQ com management e delayed exchange, SQL Server e MongoDB). O T-602 (compose completo) adiciona os 3 serviços e o `lastro-web`, e aí um único comando sobe tudo.

```bash
cp .env.example .env
podman compose up -d --build   # ou: docker compose up -d --build
podman compose ps              # aguarde os 3 containers ficarem "healthy"
```

Antes de subir os serviços, gere as chaves JWT de desenvolvimento com `scripts/dev-keys.sh` (idempotente; as chaves ficam em `secrets/`, fora do git).

Painel do RabbitMQ: http://localhost:15672 (usuário e senha do `.env`). Para derrubar tudo e apagar os dados: `podman compose down -v`.

## Documentação

- [ARCHITECTURE.md](ARCHITECTURE.md): arquitetura e decisões técnicas
- [ROADMAP.md](ROADMAP.md): tickets e andamento
- [DESIGN.md](DESIGN.md): design system

## Contribuição e commits

Commits seguem [Conventional Commits](https://www.conventionalcommits.org/pt-br/): `<tipo>(<escopo>): <resumo>`, em inglês, no imperativo. Exemplos deste projeto:

```
feat(customers): add CPF validator with check digits
build(infra): add dependencies compose with RabbitMQ, SQL Server and MongoDB
docs(roadmap): mark T-101 as done
```

| Tipo | Uso |
|---|---|
| `feat` | Funcionalidade nova |
| `fix` | Correção de bug |
| `test` | Testes sem mudança de código de produção |
| `refactor` | Mudança de código sem alterar comportamento |
| `docs` | Documentação e roadmap |
| `chore` | Manutenção que não se encaixa nos demais |
| `ci` | Pipeline de CI |
| `build` | Build, dependências e compose |

Escopos: `customers`, `proposals`, `cards`, `web`, `auth`, `infra`, `roadmap`, `lastro`.

- Um commit por ticket em cada repo tocado; testes e implementação vão juntos.
- Ticket do próprio `lastro`: o `[x]` no `ROADMAP.md` vai no mesmo commit do ticket. Ticket de outro repo: o `[x]` vai num commit à parte no `lastro`, `docs(roadmap): mark T-XXX as done`.
- Mudanças de escopo do roadmap (adicionar, remover, dividir ou reordenar tickets) passam por PR usando o [template](.github/pull_request_template.md).

## Usuários de demonstração

Criados pelo seed do `lastro-customers` (`Seed:Enabled=true`), pelo mesmo caminho do cadastro. As senhas entram aqui com o seed (T-601).

| Usuário | Resultado esperado |
|---|---|
| `negado@lastro.dev` | Proposta negada |
| `basico@lastro.dev` | 1 cartão de R$ 1.000 |
| `premium@lastro.dev` | 1 cartão de R$ 5.000, pode pedir o 2º |
