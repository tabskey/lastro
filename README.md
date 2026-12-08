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

## Escopo do case

Entregue na `main` de cada repo:

- Cadastro de clientes com validação (CPF, idade, renda), rate limit por IP e publicação de `ClienteCadastrado` via outbox.
- Proposta por score: bureau fake (fórmula renda/idade e CPFs de demonstração), política de faixas e publicação de `PropostaGerada` via outbox, com inbox contra duplicatas.
- Emissão dos cartões da faixa (1 ou 2) no MongoDB, de forma idempotente.
- Resiliência em todos os consumidores: retry, redelivery com atraso, Kill Switch e filas `_error`, com reprocessamento pela UI do RabbitMQ.
- Consulta de cliente, proposta e cartões por `GET`, com CPF e número do cartão mascarados.
- Um compose que sobe as dependências, os migrators e os 3 serviços, com seed dos 3 perfis de demonstração.

Fora desta entrega: frontend, autenticação e os demais itens de [Próximos passos](#próximos-passos).

## Repositórios

| Repo | Responsabilidade |
|---|---|
| [lastro-customers](https://github.com/tabskey/lastro-customers) | Cadastro de clientes e seed de demonstração; publica `ClienteCadastrado`. A autenticação está em andamento (veja [Limitações conhecidas](#limitações-conhecidas-desta-entrega)) |
| [lastro-proposals](https://github.com/tabskey/lastro-proposals) | Consome `ClienteCadastrado`, consulta o bureau (fake), gera a proposta e publica `PropostaGerada` |
| [lastro-cards](https://github.com/tabskey/lastro-cards) | Consome `PropostaGerada` e emite os cartões da faixa (1 ou 2) |
| [lastro-web](https://github.com/tabskey/lastro-web) | Frontend: cadastro, login e painel (React + Vite + Tailwind, servido por nginx). Em desenvolvimento, fora desta entrega |

## Fluxo

Diagrama completo em [ARCHITECTURE.md, seção 3](ARCHITECTURE.md#3-visão-geral). Resumo:

1. O usuário se cadastra (`POST /api/v1/clientes`) e o customers publica `ClienteCadastrado`.
2. O proposals consome o evento, consulta o score e aplica a política de crédito.
3. O proposals salva a proposta e publica `PropostaGerada`.
4. Se aprovada, o cards emite os cartões da faixa (1 ou 2).
5. Proposta e cartões são consultados por `GET` com o id do cliente. Enquanto não existem, a resposta é `404` (o fluxo é assíncrono).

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

Antes de subir os serviços, gere as chaves JWT de desenvolvimento com `scripts/dev-keys.sh` (idempotente; as chaves ficam em `secrets/`, fora do git).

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

### Variáveis de ambiente (`.env`)

| Variável | Uso |
|---|---|
| `RABBITMQ_USER`, `RABBITMQ_PASSWORD` | Credenciais do RabbitMQ (painel e serviços) |
| `RABBITMQ_PORT`, `RABBITMQ_MANAGEMENT_PORT` | Portas do AMQP e do painel no host |
| `MSSQL_SA_PASSWORD` | Senha do `sa`. Precisa atender à complexidade do SQL Server e não pode conter `;` |
| `SQLSERVER_PORT` | Porta do SQL Server no host |
| `MONGO_USER`, `MONGO_PASSWORD` | Credenciais do MongoDB. A senha não pode conter `@`, `:` ou `/` |
| `MONGO_PORT` | Porta do MongoDB no host |
| `CUSTOMERS_PORT`, `PROPOSALS_PORT`, `CARDS_PORT` | Portas dos serviços no host (no container, sempre `8080`) |

As variáveis de cada serviço (resiliência, rate limit, seed) estão no README do repo correspondente.

### Ver o fluxo funcionando

O seed loga o id de cada cliente criado. Com ele, consulte a proposta e os cartões:

```bash
docker compose logs customers | grep "Seed: created"
curl http://localhost:5172/api/v1/propostas/<clienteId>
curl http://localhost:5175/api/v1/cartoes/<clienteId>
```

O log `Seed: created` só aparece quando os clientes são criados, ou seja, na primeira subida após um `docker compose down -v`.

### Reprocessar uma fila `_error`

Mensagens que esgotam as tentativas vão para `<Fila>_error` (`ClienteCadastrado_error`, `PropostaGerada_error`). Corrigida a causa, reprocesse pelo painel do RabbitMQ: Queues → `<Fila>_error` → **Move messages** para a fila original. Os plugins shovel que habilitam esse botão já vêm na imagem do RabbitMQ (`infra/rabbitmq`). Os consumidores são idempotentes, então reprocessar nunca duplica proposta nem cartão.

### Roteiro de demonstração

[docs/demo.md](docs/demo.md): o fluxo feliz com os 3 perfis, o Mongo fora do ar com retry até a `_error` e o reprocessamento pela UI. A demo usa o `docker-compose.demo.yml`, que só comprime os intervalos de retry.

## Decisões técnicas

- **Um banco por serviço:** SQL Server no customers e no proposals; MongoDB no cards, com um documento por cliente.
- **MassTransit + RabbitMQ**, com outbox transacional (EF Core) para não perder eventos. A entrega é at-least-once, então os consumidores deduplicam (inbox no proposals, índices únicos no cards).
- **Vertical Slices + Minimal API**, sem MediatR. Porta e adapter só no bureau (`IScoreProvider`), a única dependência externa real.
- **Migrations** por bundle do EF Core, num job de execução única, nunca na subida da API.
- **LGPD:** CPF mascarado em logs e respostas, cartão só com os 4 últimos dígitos, score não exposto e logs com ids, nunca com entidades.
- **Idioma:** código em inglês; rotas e eventos em português, porque são o contrato do case.

Os motivos de cada decisão estão no [ARCHITECTURE.md](ARCHITECTURE.md).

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

Criados pelo seed do `lastro-customers` quando o compose sobe (`Seed__Enabled=true`), pelo mesmo fluxo do cadastro real. Nesta entrega não há login na `main`: as senhas servem para a autenticação em andamento. Na `main`, consulte os perfis pelo id (veja "Ver o fluxo funcionando").

| E-mail | Senha | Score no bureau | Resultado esperado |
|---|---|---|---|
| `negado@lastro.dev` | `demo-password-negado-123` | 80 | Proposta negada |
| `basico@lastro.dev` | `demo-password-basico-123` | 350 | 1 cartão de R$ 1.000 |
| `premium@lastro.dev` | `demo-password-premium-123` | 820 | 2 cartões de R$ 5.000, emitidos de uma vez |

O seed só cria um perfil se nenhum outro registro usar o mesmo CPF ou e-mail. Para uma demo limpa, suba de um volume novo (`docker compose down -v`, que apaga todos os dados locais).

## Limitações conhecidas desta entrega

As rotas GET não exigem autenticação: quem tiver o id de um cliente vê seus cartões mascarados e limites. Os ids são UUID v7 (74 bits aleatórios), então não são enumeráveis, mas o id não deve funcionar como credencial. A correção (JWT + checagem de dono, T-206) está desenhada no ARCHITECTURE §18.1. A autenticação está em andamento na branch `feat/phase-2-auth` (T-201 a T-204 prontos: política de senha, JWT RS256, login e refresh com rotação) e fica fora da `main` até a entrega.

## Próximos passos

Detalhados no [ROADMAP.md](ROADMAP.md) (seção "Próximos passos") e no [ARCHITECTURE.md](ARCHITECTURE.md) (§17 e §18):

- **Autenticação:** merge da `feat/phase-2-auth` (política de senha, JWT, login e refresh), logout, validação do JWT nas outras APIs e checagem de dono em todos os GETs (T-205 a T-207).
- **Frontend `lastro-web`:** cadastro, login e painel, servido por nginx e incluído no compose.
- **2º cartão sob demanda:** a faixa 501–1000 emite 1 cartão e o cliente pede o 2º (T-407, T-508).
- **Modo caos do bureau** e perfil `chaos` no compose, para demonstrar a resiliência sob falhas aleatórias (T-304).
- **Senhas vazadas:** checagem no Have I Been Pwned.
- **Produção:** IdP dedicado (Keycloak, Entra ID), bureau real via HTTP com Polly, OpenTelemetry, deploy em nuvem e imagens multi-arquitetura.
