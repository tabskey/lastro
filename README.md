# Lastro

> **Crédito com chão firme.** Você se cadastra, o bureau dá o score, a política decide e o cartão aparece no painel, tudo conversando por mensageria, sem perder um evento pelo caminho.

[![customers CI](https://github.com/tabskey/lastro-customers/actions/workflows/ci.yml/badge.svg)](https://github.com/tabskey/lastro-customers/actions/workflows/ci.yml)
[![proposals CI](https://github.com/tabskey/lastro-proposals/actions/workflows/ci.yml/badge.svg)](https://github.com/tabskey/lastro-proposals/actions/workflows/ci.yml)
[![cards CI](https://github.com/tabskey/lastro-cards/actions/workflows/ci.yml/badge.svg)](https://github.com/tabskey/lastro-cards/actions/workflows/ci.yml)
[![web CI](https://github.com/tabskey/lastro-web/actions/workflows/ci.yml/badge.svg)](https://github.com/tabskey/lastro-web/actions/workflows/ci.yml)

![.NET 10](https://img.shields.io/badge/.NET-10-512BD4?logo=dotnet&logoColor=white)
![React](https://img.shields.io/badge/React-Vite%20%2B%20TS-61DAFB?logo=react&logoColor=black)
![RabbitMQ](https://img.shields.io/badge/RabbitMQ-MassTransit-FF6600?logo=rabbitmq&logoColor=white)
![SQL Server](https://img.shields.io/badge/SQL%20Server-EF%20Core-CC2927?logo=microsoftsqlserver&logoColor=white)
![MongoDB](https://img.shields.io/badge/MongoDB-8.0-47A248?logo=mongodb&logoColor=white)
![Docker Compose](https://img.shields.io/badge/Docker%20Compose-Podman%20ok-2496ED?logo=docker&logoColor=white)
![Coverage](https://img.shields.io/badge/cobertura-%E2%89%A5%2080%25-brightgreen)

Fluxo de concessão de crédito em microsserviços: cadastro, proposta por score e cartões, ligados por mensageria assíncrona.

## 🧭 O que é

Simulação de um fluxo de concessão de crédito: o cliente se cadastra, recebe uma proposta baseada em score e, se aprovado, recebe o 1º cartão e, na faixa mais alta, pode pedir um 2º. Os serviços se comunicam por mensageria assíncrona (RabbitMQ), com outbox para não perder eventos.

Princípio guia: simples, explicável e realista. Este repo é a porta de entrada do projeto: visão geral, documentação e ambiente local.

> Não é da área de tecnologia? Comece por [Entenda o Lastro em 2 minutos](docs/entenda-o-projeto.md).

## 📦 Escopo do case

Entregue na `main` de cada repo:

- Cadastro de clientes com validação (CPF, idade, renda), rate limit por IP e publicação de `ClienteCadastrado` via outbox.
- Proposta por score: bureau fake (fórmula renda/idade e CPFs de demonstração), política de faixas e publicação de `PropostaGerada` via outbox, com inbox contra duplicatas.
- Emissão do 1º cartão na aprovação, de forma idempotente, e do 2º sob demanda por `POST`, com update atômico no MongoDB.
  O case diz "até 2 cartões" na faixa 501–1000: o 1º é emitido na aprovação e o 2º sob demanda (`POST /api/v1/cartoes/{clienteId}`). A proposta já carrega `MaxCards = 2`, então emitir os dois automaticamente seria uma mudança pontual no consumer.
- Resiliência em todos os consumidores: retry, redelivery com atraso, Kill Switch e filas `_error` (dead-letter queues do MassTransit), com reprocessamento pela UI do RabbitMQ.
- Autenticação: login com JWT RS256, refresh com rotação e logout, política de senha pelo NIST SP 800-63B rev. 4 (com checagem no Have I Been Pwned).
- Consulta de cliente, proposta e cartões por `GET`, com JWT e checagem de dono, e com CPF e número do cartão mascarados.
- Frontend `lastro-web` (cadastro, login e painel com proposta e cartões), servido por nginx.
- Um compose que sobe as dependências, os migrators, os 3 serviços e o frontend, com seed dos 3 perfis de demonstração.

Fora desta entrega: os itens de [Próximos passos](#-próximos-passos).

## 🧩 Repositórios

| Repo                                                            | Responsabilidade                                                                                                         |
| --------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| [lastro-customers](https://github.com/tabskey/lastro-customers) | Cadastro de clientes, autenticação (login, refresh e logout com JWT) e seed de demonstração; publica `ClienteCadastrado` |
| [lastro-proposals](https://github.com/tabskey/lastro-proposals) | Consome `ClienteCadastrado`, consulta o bureau (fake), gera a proposta e publica `PropostaGerada`                        |
| [lastro-cards](https://github.com/tabskey/lastro-cards)         | Consome `PropostaGerada`, emite o 1º cartão e o 2º sob demanda                                                           |
| [lastro-web](https://github.com/tabskey/lastro-web)             | Frontend: cadastro, login e painel (React + Vite + Tailwind, servido por nginx)                                          |

## 🔄 Fluxo

Diagrama completo em [ARCHITECTURE.md, seção 3](ARCHITECTURE.md#3-visão-geral). Resumo:

1. O usuário se cadastra (`POST /api/v1/clientes`) e o customers publica `ClienteCadastrado`.
2. O proposals consome o evento, consulta o score e aplica a política de crédito.
3. O proposals salva a proposta e publica `PropostaGerada`.
4. Se aprovada, o cards emite o 1º cartão. Na faixa 501–1000, o cliente pode pedir o 2º.
5. O usuário faz login (`POST /api/v1/auth/login`) e recebe um access token JWT.
6. Com o token, consulta proposta e cartões por `GET` com o id do cliente. Só o dono do id enxerga o recurso. Enquanto não existem, a resposta é `404` (o fluxo é assíncrono).

## 📊 Fluxograma

[docs/fluxograma.png](docs/fluxograma.png) (editável em [docs/fluxograma.drawio](docs/fluxograma.drawio)): serviços, RabbitMQ, bureau, DLQs, autenticação JWT e o frontend.

## 🚀 Como rodar

### Subir tudo

Os repositórios precisam estar clonados lado a lado (o compose usa `../lastro-*` como contexto de build):

```
lastro-workspace/
  lastro/              <- este repo (docker-compose.yml)
  lastro-customers/
  lastro-proposals/
  lastro-cards/
  lastro-web/
```

Antes de subir os serviços, gere as chaves JWT de desenvolvimento com `scripts/dev-keys.sh` (idempotente; as chaves ficam em `secrets/`, fora do git). O serviço `keys-init` do compose copia as chaves para volumes com o dono certo (as imagens .NET rodam como UID 1654 e as chaves do host são `0600`); os arquivos do host nunca são alterados.

```bash
cd lastro
cp .env.example .env
./scripts/dev-keys.sh
docker compose up -d --build   # ou: podman compose up -d --build
docker compose ps
```

| Serviço           | URL                    | Saúde                     |
| ----------------- | ---------------------- | ------------------------- |
| customers         | http://localhost:5171  | `/health`                 |
| proposals         | http://localhost:5172  | `/health`                 |
| cards             | http://localhost:5175  | `/health`                 |
| web (frontend)    | http://localhost:5180  | abre a tela de login      |
| RabbitMQ (painel) | http://localhost:15672 | usuário e senha do `.env` |

As portas mudam pelo `.env` (`CUSTOMERS_PORT`, `PROPOSALS_PORT`, `CARDS_PORT`, `WEB_PORT`).

As imagens dos migrators são geradas para linux-x64 (o bundle do EF é self-contained com `-r linux-x64`), então a stack é só x64 por enquanto.

**Migrations.** `customers-migrator` e `proposals-migrator` são jobs de execução única: aplicam um bundle de migrations do EF Core assim que o SQL Server fica saudável e terminam. Cada API só sobe depois do seu migrator concluir. O bundle aplica apenas migrations pendentes, então subir o compose de novo não recria nem apaga nada. Os dois migrators aparecem como `Exited (0)` em `docker compose ps -a`, o que é esperado.

Em produção o bundle rodaria como um job separado (etapa de CI/CD ou Job do Kubernetes) antes do deploy, não dentro da stack.

O nginx do `web` repassa o IP real no `X-Forwarded-For`, e o customers só confia nesse cabeçalho vindo do IP fixo do nginx (`WEB_IP`, em `ForwardedHeaders__KnownNetworks__0` como `/32`). Sem isso, todo usuário cairia no mesmo balde do rate limit. Confiar na sub-rede inteira não serve: quem chama a porta publicada da API (5171) chega pelo gateway da sub-rede e poderia forjar o IP.

Os serviços recebem toda a configuração por variáveis de ambiente do compose (nenhum segredo vai para a imagem). Para derrubar tudo e apagar os dados: `docker compose down -v`.

### Variáveis de ambiente (`.env`)

| Variável                                                     | Uso                                                                                                                     |
| ------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------- |
| `RABBITMQ_USER`, `RABBITMQ_PASSWORD`                         | Credenciais do RabbitMQ (painel e serviços)                                                                             |
| `RABBITMQ_PORT`, `RABBITMQ_MANAGEMENT_PORT`                  | Portas do AMQP e do painel no host                                                                                      |
| `MSSQL_SA_PASSWORD`                                          | Senha do `sa`. Precisa atender à complexidade do SQL Server e não pode conter `;`                                       |
| `SQLSERVER_PORT`                                             | Porta do SQL Server no host                                                                                             |
| `MONGO_USER`, `MONGO_PASSWORD`                               | Credenciais do MongoDB. A senha não pode conter `@`, `:` ou `/`                                                         |
| `MONGO_PORT`                                                 | Porta do MongoDB no host                                                                                                |
| `CUSTOMERS_PORT`, `PROPOSALS_PORT`, `CARDS_PORT`, `WEB_PORT` | Portas dos serviços e do frontend no host (no container, sempre `8080`)                                                 |
| `COMPOSE_SUBNET`                                             | Sub-rede fixa da rede do compose (padrão `172.28.0.0/24`). Não pode se sobrepor às redes do host                        |
| `WEB_IP`                                                     | IP fixo do nginx dentro da `COMPOSE_SUBNET` (padrão `172.28.0.254`); é o único proxy confiável para o `X-Forwarded-For` |

As variáveis de cada serviço (resiliência, rate limit, seed) estão no README do repo correspondente.

### Ver o fluxo funcionando

Para ver pela interface, abra http://localhost:5180 e entre com um usuário de demonstração. Para ver só o backend, use o Postman (ou outro cliente de API) ou o `curl`. Nos dois casos o caminho é o mesmo: login, pegar o id do cliente e consultar o cliente, a proposta e os cartões.

#### De onde vem o id do cliente

As consultas usam o id do cliente na rota (`/clientes/{id}`, `/propostas/{id}`, `/cartoes/{id}`), mas o login responde só `{accessToken, tokenType, expiresIn}`. O id está dentro do token: é o claim `sub` do JWT. O token tem três partes separadas por `.`; a do meio é um JSON em base64url, e o `sub` dele é o id. Com `jq`:

```bash
echo "$TOKEN" | jq -rR 'split(".")[1] | gsub("-";"+") | gsub("_";"/") | @base64d | fromjson.sub'
```

Outra fonte é o log do seed (`docker compose logs customers | grep "Seed: created"`), mas ele só aparece na subida que cria os clientes, ou seja, na primeira após um `docker compose down -v`.

#### Postman

Importe [docs/postman/lastro.postman_collection.json](docs/postman/lastro.postman_collection.json) (Import → arquivo) e rode **Login** primeiro. O script dele guarda o token e o id (o `sub` do token) nas variáveis da collection, e as requisições **Cliente**, **Proposta**, **Cartões** e **Pedir 2º cartão** já os usam. **Pedir 2º cartão** faz o `POST` do cartão adicional: com o `premium`, responde `201` na primeira vez e `409` na segunda (o `basico` já está no máximo e responde `409` direto). O perfil padrão é o `basico`; para trocar, mude `email` e `password` nas variáveis da collection (aba Variables) e rode **Login** de novo. As URLs das APIs também ficam nas variáveis (`customersUrl`, `proposalsUrl`, `cardsUrl`).

#### curl

```bash
TOKEN=$(curl -s -X POST http://localhost:5171/api/v1/auth/login -H 'Content-Type: application/json' \
  -d '{"email":"premium@lastro.dev","password":"demo-password-premium-123"}' | jq -r .accessToken)
ID=$(echo "$TOKEN" | jq -rR 'split(".")[1] | gsub("-";"+") | gsub("_";"/") | @base64d | fromjson.sub')

curl -H "Authorization: Bearer $TOKEN" http://localhost:5171/api/v1/clientes/$ID
curl -H "Authorization: Bearer $TOKEN" http://localhost:5172/api/v1/propostas/$ID
curl -H "Authorization: Bearer $TOKEN" http://localhost:5175/api/v1/cartoes/$ID
```

O login também grava o refresh token no cookie `lastro_refresh`. O token vale 15 minutos: depois disso, faça login de novo. Com o id de outra pessoa, o `GET` responde `404`; sem token ou com token vencido, `401`. Os endpoints de auth estão no README do `lastro-customers`.

### Reprocessar uma fila `_error`

Mensagens que esgotam as tentativas vão para `<Fila>_error` (`ClienteCadastrado_error`, `PropostaGerada_error`). Corrigida a causa, reprocesse pelo painel do RabbitMQ: Queues → `<Fila>_error` → **Move messages** para a fila original. Os plugins shovel que habilitam esse botão já vêm na imagem do RabbitMQ (`infra/rabbitmq`). Os consumidores são idempotentes, então reprocessar nunca duplica proposta nem cartão.

### Roteiro de demonstração

[docs/demo.md](docs/demo.md): o fluxo feliz com os 3 perfis, o Mongo fora do ar com retry até a `_error` e o reprocessamento pela UI. A demo usa o `docker-compose.demo.yml`, que só comprime os intervalos de retry.

## 🧠 Decisões técnicas

- **Um banco por serviço:** SQL Server no customers e no proposals; MongoDB no cards, com um documento por cliente.
- **MassTransit + RabbitMQ**, com outbox transacional (EF Core) para não perder eventos. A entrega é at-least-once, então os consumidores deduplicam (inbox no proposals, índices únicos no cards).
- **Vertical Slices + Minimal API**, sem MediatR. Porta e adapter só no bureau (`IScoreProvider`), a única dependência externa real.
- **Migrations** por bundle do EF Core, num job de execução única, nunca na subida da API.
- **LGPD:** CPF mascarado em logs e respostas, cartão só com os 4 últimos dígitos, score não exposto e logs com ids, nunca com entidades.
- **JWT RS256:** o customers assina com a chave privada, e proposals e cards só têm a pública (`Jwt__PublicKeyPath`), então um serviço comprometido não consegue emitir tokens. Access token de 15 min; refresh opaco, com hash no banco e rotação a cada uso.
- **Checagem de dono responde `404`:** `GET` de outro cliente não diz se o recurso existe (proteção contra IDOR).
- **Política de senha:** NIST SP 800-63B rev. 4 (mínimo de 15 caracteres, sem regras de composição), lista local de senhas vazadas e Have I Been Pwned com k-anonymity. Se o HIBP estiver fora do ar, o cadastro segue (fail-open). No compose local a checagem fica desligada (`PasswordBreachCheck__Enabled=false`); em produção ela é ligada.
- **Idioma:** código em inglês; rotas e eventos em português, porque são o contrato do case.

Os motivos de cada decisão estão no [ARCHITECTURE.md](ARCHITECTURE.md).

## 📚 Documentação

- [ARCHITECTURE.md](ARCHITECTURE.md): arquitetura e decisões técnicas
- [ROADMAP.md](ROADMAP.md): tickets e andamento
- [DESIGN.md](DESIGN.md): design system

## 🤝 Contribuição e commits

Commits seguem [Conventional Commits](https://www.conventionalcommits.org/pt-br/): `<tipo>(<escopo>): <resumo>`, em inglês, no imperativo. Exemplos deste projeto:

```
feat(customers): add CPF validator with check digits
build(infra): add dependencies compose with RabbitMQ, SQL Server and MongoDB
docs(roadmap): mark T-101 as done
```

| Tipo       | Uso                                         |
| ---------- | ------------------------------------------- |
| `feat`     | Funcionalidade nova                         |
| `fix`      | Correção de bug                             |
| `test`     | Testes sem mudança de código de produção    |
| `refactor` | Mudança de código sem alterar comportamento |
| `docs`     | Documentação e roadmap                      |
| `chore`    | Manutenção que não se encaixa nos demais    |
| `ci`       | Pipeline de CI                              |
| `build`    | Build, dependências e compose               |

Escopos: `customers`, `proposals`, `cards`, `web`, `auth`, `infra`, `roadmap`, `lastro`.

- Um commit por ticket em cada repo tocado; testes e implementação vão juntos.
- Ticket do próprio `lastro`: o `[x]` no `ROADMAP.md` vai no mesmo commit do ticket. Ticket de outro repo: o `[x]` vai num commit à parte no `lastro`, `docs(roadmap): mark T-XXX as done`.
- Mudanças de escopo do roadmap (adicionar, remover, dividir ou reordenar tickets) passam por PR usando o [template](.github/pull_request_template.md).

## 👥 Usuários de demonstração

Criados pelo seed do `lastro-customers` quando o compose sobe (`Seed__Enabled=true`), pelo mesmo fluxo do cadastro real. Os logins funcionam (veja "Ver o fluxo funcionando").

| E-mail               | Senha                       | Score no bureau | Resultado esperado                          |
| -------------------- | --------------------------- | --------------- | ------------------------------------------- |
| `negado@lastro.dev`  | `demo-password-negado-123`  | 80              | Proposta negada                             |
| `basico@lastro.dev`  | `demo-password-basico-123`  | 350             | 1 cartão de R$ 1.000                        |
| `premium@lastro.dev` | `demo-password-premium-123` | 820             | 1 cartão de R$ 5.000 e direito a pedir o 2º |

O seed só cria um perfil se nenhum outro registro usar o mesmo CPF ou e-mail. Para uma demo limpa, suba de um volume novo (`docker compose down -v`, que apaga todos os dados locais).

## 🚧 Limitações conhecidas desta entrega

- Não há JWKS: os serviços leem a chave pública de um arquivo, então a rotação de chaves é manual (o `kid` no header já prepara o caminho).
- **Banco como `sa`:** no compose, as APIs se conectam ao SQL Server como `sa`. Em produção, cada serviço teria um usuário com permissão só no próprio banco (o migrator pode ter mais privilégio), senão um bug em um serviço alcança o banco do outro.
- **Uma credencial do RabbitMQ para todos:** qualquer serviço poderia publicar uma `PropostaGerada`, e o cards confia no evento. Em produção, cada serviço teria um usuário com escrita só na exchange que publica.
- **O `409` do cadastro revela que o CPF ou o e-mail já existe.** O rate limit reduz o volume, mas não elimina a enumeração. Em produção, a resposta seria igual nos dois casos e o titular seria avisado por e-mail.
- **Rate limit em memória:** com N instâncias, o limite efetivo vira N vezes o configurado.
- **Sessão sem vida máxima:** cada rotação do refresh token renova as 24 h, então uma sessão em uso contínuo não expira (detalhe no README do `lastro-customers`).

## 🔭 Próximos passos

Detalhados no [ROADMAP.md](ROADMAP.md) (seção "Próximos passos") e no [ARCHITECTURE.md](ARCHITECTURE.md) (§17 e §18):

- **Modo caos do bureau** e perfil `chaos` no compose, para demonstrar a resiliência sob falhas aleatórias (T-304).
- **JWKS e rotação de chaves:** publicar a chave pública por um endpoint JWKS, em vez de arquivo, para rotacionar sem reiniciar os serviços.
- **Produção:** IdP dedicado (Keycloak, Entra ID), bureau real via HTTP com Polly, deploy em nuvem e imagens multi-arquitetura.
- **Índice do Mongo na subida:** hoje, se o Mongo não estiver pronto, a criação do `ux_proposalId` só loga um warning e não tenta de novo. O certo é retry com backoff ou um health check que confirme o índice.
- **Rate limit do login também por conta:** uma segunda partição por e-mail normalizado (contra credential stuffing vindo de muitos IPs) e agrupamento de IPv6 por /64.
- **`Ignore<ArgumentException>` mais estreito:** os consumidores ignoram qualquer `ArgumentException` no retry. O certo é ignorar só as exceções de domínio, para um bug de infraestrutura não ir direto para a `_error`.
- **Rate limit distribuído** (Redis) para escalar horizontalmente.
- **OpenTelemetry:** traces distribuídos. É preciso filtrar o `url.full` do cliente HTTP do HIBP, porque o prefixo do hash da senha vai na URL.
