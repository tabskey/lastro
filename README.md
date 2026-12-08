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

Simulação de um fluxo de concessão de crédito: o cliente se cadastra, recebe uma proposta baseada em score e, se aprovado, recebe os cartões da faixa (1 ou 2). Os serviços se comunicam por mensageria assíncrona (RabbitMQ), com outbox para não perder eventos.

Princípio guia: simples, explicável e realista. Este repo é a porta de entrada do projeto: visão geral, documentação e ambiente local.

## Repositórios

| Repo | Responsabilidade |
|---|---|
| [lastro-customers](https://github.com/tabskey/lastro-customers) | Cadastro de clientes, autenticação (JWT + refresh), seed de demonstração; publica `ClienteCadastrado` |
| [lastro-proposals](https://github.com/tabskey/lastro-proposals) | Consome `ClienteCadastrado`, consulta o bureau (fake), gera a proposta e publica `PropostaGerada` |
| [lastro-cards](https://github.com/tabskey/lastro-cards) | Consome `PropostaGerada` e emite os cartões da faixa (1 ou 2) |
| [lastro-web](https://github.com/tabskey/lastro-web) | Cadastro, login e painel com proposta e cartões (React + Vite + Tailwind, servido por nginx) |

## Fluxo

Diagrama completo em [ARCHITECTURE.md, seção 3](ARCHITECTURE.md#3-visão-geral). Resumo:

1. O usuário se cadastra (`POST /api/v1/clientes`) e o customers publica `ClienteCadastrado`.
2. O proposals consome o evento, consulta o score e aplica a política de crédito.
3. O proposals salva a proposta e publica `PropostaGerada`.
4. Se aprovada, o cards emite os cartões da faixa (1 ou 2).
5. O frontend faz login e mostra proposta e cartões; enquanto não existem, trata como "em análise".

## Fluxograma

[docs/fluxograma.png](docs/fluxograma.png) (editável em [docs/fluxograma.drawio](docs/fluxograma.drawio)): serviços, RabbitMQ, bureau, DLQs e, tracejados, o frontend e a autenticação (próximos passos).

## Como rodar

### Subir tudo

Os repositórios precisam estar clonados lado a lado (o compose usa `../lastro-*` como contexto de build):

```
lastro-workspace/
  lastro/              <- este repo (docker-compose.yml)
  lastro-customers/
  lastro-proposals/
  lastro-cards/
```

```bash
cd lastro
cp .env.example .env
docker compose up -d --build   # ou: podman compose up -d --build
docker compose ps
```

| Serviço | URL | Saúde |
|---|---|---|
| customers | http://localhost:5171 | `/health` |
| proposals | http://localhost:5172 | `/health` |
| cards | http://localhost:5175 | `/health` |
| RabbitMQ (painel) | http://localhost:15672 | usuário e senha do `.env` |

As portas mudam pelo `.env` (`CUSTOMERS_PORT`, `PROPOSALS_PORT`, `CARDS_PORT`). O `lastro-web` ainda não faz parte do compose.

As imagens dos migrators são geradas para linux-x64 (o bundle do EF é self-contained com `-r linux-x64`), então a stack é só x64 por enquanto.

**Migrations.** `customers-migrator` e `proposals-migrator` são jobs de execução única: aplicam um bundle de migrations do EF Core assim que o SQL Server fica saudável e terminam. Cada API só sobe depois do seu migrator concluir. O bundle aplica apenas migrations pendentes, então subir o compose de novo não recria nem apaga nada. Os dois migrators aparecem como `Exited (0)` em `docker compose ps -a`, o que é esperado.

Em produção o bundle rodaria como um job separado (etapa de CI/CD ou Job do Kubernetes) antes do deploy, não dentro da stack.

Os serviços recebem toda a configuração por variáveis de ambiente do compose (nenhum segredo vai para a imagem). Para derrubar tudo e apagar os dados: `docker compose down -v`.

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

Criados pelo seed do `lastro-customers` quando o compose sobe (`Seed__Enabled=true`), pelo mesmo fluxo do cadastro real.

| E-mail | Senha | Score no bureau | Resultado esperado |
|---|---|---|---|
| `negado@lastro.dev` | `demo-password-negado-123` | 80 | Proposta negada |
| `basico@lastro.dev` | `demo-password-basico-123` | 350 | 1 cartão de R$ 1.000 |
| `premium@lastro.dev` | `demo-password-premium-123` | 820 | 2 cartões de R$ 5.000, emitidos de uma vez |

Os logins só funcionam se nenhum outro registro usar esses CPFs ou e-mails. Para uma demo limpa, suba de um volume novo (`docker compose down -v`, que apaga todos os dados locais).
