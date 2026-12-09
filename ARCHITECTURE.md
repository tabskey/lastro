# Lastro — Arquitetura

> v0.4 · Fluxo de concessão de crédito.

## 1. Contexto

Simulação de um fluxo de concessão de crédito: o cliente se cadastra, recebe uma proposta baseada em score e, se aprovado, recebe o 1º cartão e, na faixa 501–1000, pode pedir um 2º. Os serviços se comunicam por mensageria assíncrona.

Princípio guia: **simples, explicável e realista**. Cada peça precisa ter um motivo que caiba em uma frase.

## 2. Repositórios

| Repo | Tipo | Responsabilidade |
|---|---|---|
| `lastro-customers` | API .NET 10 | Cadastro de clientes, autenticação (JWT + refresh, §10), seed de demonstração, publica `ClienteCadastrado` |
| `lastro-proposals` | API .NET 10 | Consome `ClienteCadastrado`, consulta o bureau (fake), gera a proposta, publica `PropostaGerada` |
| `lastro-cards` | API .NET 10 | Consome `PropostaGerada`, emite o 1º cartão e o 2º sob demanda (§18.2) |
| `lastro-web` | React + Vite + Tailwind + nginx | Cadastro, login e painel com proposta e cartões; o nginx serve o front e faz proxy de `/api/*` |
| `lastro` | Repo guarda-chuva (porta de entrada) | README com visão geral e prints das telas, `ARCHITECTURE.md`, `ROADMAP.md`, fluxograma draw.io, docker-compose |

**Todos os repos têm README**, com: o que o repo faz, como rodar localmente, variáveis de ambiente, decisões técnicas e o que acontece em caso de falha (para os serviços). Cada README aponta para o `lastro`, que é a porta de entrada do projeto (portfólio e avaliação).

## 3. Visão geral

```mermaid
flowchart LR
    U[Usuário] --> W[lastro-web<br/>nginx]
    W -->|/api/v1/clientes, /auth| C[lastro-customers]
    W -->|/api/v1/propostas| P[lastro-proposals]
    W -->|/api/v1/cartoes| K[lastro-cards]

    C --- CDB[(SQL Server<br/>customers)]
    P --- PDB[(SQL Server<br/>proposals)]
    K --- KDB[(MongoDB<br/>cards)]
    P -->|IScoreProvider| B[Bureau fake<br/>in-process]

    C -->|ClienteCadastrado| MQ{{RabbitMQ}}
    MQ --> P
    P -->|PropostaGerada| MQ
    MQ --> K

    MQ -.falha após retries.-> DLQ[(filas _error)]
```

## 4. Fluxo principal

1. O usuário envia `POST /api/v1/clientes` com os dados e a senha (endpoint público, com rate limit).
2. O `lastro-customers` valida, salva o cliente e grava `ClienteCadastrado` no **outbox**, tudo na mesma transação. Responde `201`.
3. O outbox publica o evento no RabbitMQ.
4. O `lastro-proposals` consome o evento, pede o score ao bureau, aplica a política de crédito, salva a proposta e grava `PropostaGerada` no outbox.
5. Se a proposta foi aprovada, o `lastro-cards` consome `PropostaGerada` e:
   - guarda o **direito** do cliente (quantos cartões pode ter e com qual limite);
   - emite o **1º cartão** automaticamente, de forma idempotente. Na faixa 501–1000, o 2º fica sob demanda: o cliente pede por `POST /api/v1/cartoes/{clienteId}` (§18.2).
6. O frontend faz login e mostra a proposta e os cartões. Enquanto eles não existem, faz polling.

O sistema tem **consistência eventual**: logo após o cadastro, a proposta e os cartões podem ainda não existir. O GET responde `404` até lá, e o frontend trata isso como "em análise".

## 5. Estilo arquitetural

- **Vertical Slices + Minimal API.** Cada caso de uso fica numa pasta própria, com endpoint, request, validação e handler juntos.
- **Sem MediatR.** O endpoint chama o handler direto, porque menos indireção deixa o código mais fácil de seguir.
- **Hexagonal fica de fora:** os serviços são pequenos e as camadas extras não se pagam.
- **Portas e adapters só onde há dependência externa real:** o bureau de score (`IScoreProvider`).

Estrutura base de um serviço:

```
src/
  Customers.Api/
    Features/
      RegisterCustomer/
        RegisterCustomerEndpoint.cs
        RegisterCustomerRequest.cs
        RegisterCustomerValidator.cs
        RegisterCustomerHandler.cs
      GetCustomerById/
      Auth/
        Login/
        Refresh/
    Domain/            # entidades e regras puras (testáveis sem infra)
    Infrastructure/    # DbContext, MassTransit, seed, configs
    Program.cs
tests/
  Customers.UnitTests/
```

**Idioma:** o código é todo em inglês. As **rotas e os nomes de eventos seguem o case** (`/api/v1/clientes`, `ClienteCadastrado`, `PropostaGerada`) porque são o contrato público que o avaliador vai procurar, e porque o domínio é de uma empresa brasileira.

## 6. Serviços

### 6.1 lastro-customers

- **Endpoints**
  - `POST /api/v1/clientes`: público, com rate limit.
  - `GET /api/v1/clientes/{id}`: exige JWT e dono (§18.1).
  - Autenticação:
    - `POST /api/v1/auth/login`: público, com rate limit.
    - `POST /api/v1/auth/refresh`: público, com rate limit.
    - `POST /api/v1/auth/logout`: revoga o refresh token e limpa o cookie.
- **Dados do cadastro:** nome, CPF, e-mail, data de nascimento, renda mensal e senha.
- **Validações:**
  - CPF com dígito verificador.
  - E-mail em formato válido.
  - Campos obrigatórios.
  - Idade mínima de 18 anos.
  - Renda maior ou igual a 0.
  - Política mínima de senha, conforme o NIST SP 800-63B rev. 4 (ver §10).
- **Persistência:** SQL Server + EF Core (migrations). Índices únicos em CPF e e-mail.
- **Publica:** `ClienteCadastrado`, via outbox transacional do MassTransit (EF Core).

### 6.2 lastro-proposals

- **Consome:** `ClienteCadastrado`.
- **Endpoint:** `GET /api/v1/propostas/{clienteId}`, exige JWT e dono (§18.1).
- **Score:** vem de um `IScoreProvider` (ver seção 8).
- **Persistência:** SQL Server + EF Core. Índice único em `CustomerId`, garantindo uma proposta por cliente.
- **Publica:** `PropostaGerada`, via outbox.
- **Idempotência:** o inbox do MassTransit, somado ao índice único, impede proposta duplicada.

### 6.3 lastro-cards

- **Consome:** `PropostaGerada`.
- **Endpoint:** `GET /api/v1/cartoes/{clienteId}`, exige JWT e dono (§18.1). Devolve `customerId`, `maxCards`, `limitPerCard`, `remainingCards` (quantos ainda pode pedir) e os cartões com o número mascarado (`**** **** **** 1234`), validade, limite e status. O nome do titular não sai na resposta.
- **Endpoint:** `POST /api/v1/cartoes/{clienteId}`, exige JWT e dono. Pede o 2º cartão: `201` quando emite, `409` no máximo, `404` sem proposta aprovada (§18.2).
- **Persistência:** MongoDB. Um documento por cliente, com o `customerId` como `_id`:

  ```json
  {
    "_id": "…",
    "proposalId": "…",
    "maxCards": 2,
    "limitPerCard": 5000,
    "cards": [ { "last4": "1234", "holderName": "…", "expiry": "12/31", "limit": 5000, "status": "Active" } ]
  }
  ```

- **Idempotência do consumer:** o `_id` (= `customerId`) garante um documento por cliente, e o índice único `ux_proposalId` impede cartões repetidos. Um evento repetido não gera cartões novos.
- **Dados do cartão:**
  - Número gerado com Luhn válido e BIN de teste. Só os últimos 4 dígitos são guardados e expostos.
  - CVV não é gerado nem armazenado.

## 7. Contratos de eventos

Os contratos ficam **copiados** numa pasta `Contracts/` em cada serviço que publica ou consome o evento. Não usamos pacote NuGet compartilhado: com 5 repos, um feed privado e o versionamento do pacote custariam mais do que resolvem, e cada serviço continua com deploy independente.

**Regra crítica:** o MassTransit roteia pelo **nome completo do tipo** (`urn:message:Lastro.Contracts:ClienteCadastrado`). Por isso o namespace precisa ser **idêntico** em todos os repos: `Lastro.Contracts`. Se um repo usar outro namespace, a mensagem é publicada e ninguém consome.

**Evolução:** os contratos só mudam de forma aditiva (campos novos são opcionais). Uma mudança que quebre o contrato vira um evento novo (`ClienteCadastradoV2`).

```csharp
public record ClienteCadastrado(
    Guid CustomerId,
    string Name,
    string Cpf,                 // necessário para consultar o bureau; ver nota
    DateOnly BirthDate,
    decimal MonthlyIncome,
    DateTimeOffset OccurredAt);

public record PropostaGerada(
    Guid ProposalId,
    Guid CustomerId,
    string CustomerName,
    int Score,
    ProposalStatus Status,      // Approved | Denied
    int MaxCards,
    decimal LimitPerCard,
    DateTimeOffset OccurredAt);
```

**Nota LGPD:** o CPF trafega **só** em `ClienteCadastrado`, porque o bureau de verdade consulta por CPF. Ele nunca aparece em `PropostaGerada` nem em logs (mascarado).

## 8. Score: bureau fake + política

### 8.1 IScoreProvider (porta) e adapters

Num banco de verdade, o score vem de um **bureau de crédito** (Serasa, Boa Vista, Quod) via API externa. A proposta depende só da porta:

```csharp
public interface IScoreProvider
{
    Task<int> GetScoreAsync(ScoreRequest request, CancellationToken ct);
}
```

A implementação usada aqui é o **`FakeBureauScoreProvider`**, um fake in-process:

1. **CPFs de demonstração** (os mesmos do seed) devolvem um score fixo:

   | Perfil | Score | Resultado |
   |---|---|---|
   | Negado | 80 | 0 cartões |
   | Básico | 350 | 1 cartão de R$ 1.000 |
   | Premium | 820 | 1 cartão de R$ 5.000 e direito a pedir o 2º |

2. **Qualquer outro CPF** cai na fórmula determinística de renda + idade:

   ```
   incomeScore = clamp(monthlyIncome / 20, 0, 700)
   ageScore    = 18–24 → 50 · 25–34 → 150 · 35–59 → 300 · 60+ → 200
   score       = min(incomeScore + ageScore, 1000)
   ```

   A idade é calculada na data UTC de `ClienteCadastrado.OccurredAt`, não na hora do consumo. Assim a decisão é reproduzível: reprocessar a mesma mensagem dias depois (por exemplo, da `_error`) dá o mesmo score.

Trocar o fake por um bureau real é só uma linha de DI.

### 8.2 Política (tabela, `CreditPolicy`)

| Score | Status | Limite por cartão | Cartões |
|---|---|---|---|
| 0–100 | Negado | — | 0 |
| 101–500 | Aprovado | R$ 1.000 | 1 (emitido na aprovação) |
| 501–1000 | Aprovado | R$ 5.000 | 2 (o 1º emitido na aprovação, o 2º sob demanda) |

A política é uma tabela de faixas, não uma cadeia de `if`. Os testes `[Theory]` cobrem todas as bordas: 0, 100, 101, 500, 501 e 1000.

## 9. Mensageria e resiliência

**MassTransit + RabbitMQ.** A vaga pede MassTransit, e trocar o transporte para Azure Service Bus é só configuração.

| Mecanismo | Onde | Para quê |
|---|---|---|
| **Transactional Outbox** (EF Core) | customers, proposals | Evitar "salvou e não publicou" |
| **Inbox / idempotência** | proposals (inbox), cards (índice único) | Evitar processamento duplicado em redelivery |
| **Retry imediato com intervalos** | todos os consumidores | Falhas transitórias (ex.: 3 tentativas: 1s, 5s, 15s) |
| **Delayed redelivery** | todos os consumidores | Falhas mais longas (ex.: 1min, 5min, 15min); exige o plugin de delayed exchange no RabbitMQ |
| **Kill Switch** (circuit breaker do MassTransit) | proposals (bureau), cards (Mongo) | Parar de consumir quando a taxa de falha passar do limite, protegendo a dependência |
| **Filas `_error`** (DLQ) | todos | Mensagens que esgotaram as tentativas ficam guardadas para análise e reprocessamento |

O README de cada serviço explica **o que acontece em cada falha**, não só qual biblioteca foi usada.

## 10. Segurança

- **Autenticação**
  - JWT **RS256**: o `lastro-customers` assina com a chave privada, e os outros serviços só têm a pública.
  - **Chaves fora do git:** o par RSA é lido de arquivos PEM indicados por `Jwt__PrivateKeyPath` (só no `lastro-customers`) e `Jwt__PublicKeyPath` (nos serviços que validam). Nenhuma chave privada, nem de dev, é commitada. O header do token leva o `kid` (thumbprint da chave, RFC 7638), preparando a rotação.
  - **Access token** de vida curta (ex.: 15 min), guardado **só em memória** no frontend.
  - **Refresh token** opaco, enviado num cookie `httpOnly` + `Secure` + `SameSite=Strict`, com `Path=/api/v1/auth`. No banco ele fica **com hash**.
  - **Rotação** a cada uso: um refresh reutilizado revoga toda a família de tokens.
  - Senha guardada com hash pelo `PasswordHasher<T>` (PBKDF2 com salt por senha).
  - **Política de senha pelo NIST SP 800-63B rev. 4** (§3.1.1.2, versão final de 2025): como a senha é o único fator de autenticação, o mínimo é **15 caracteres** (SHALL; 8 só seria permitido com MFA); máximo de 128, contados em code points (emoji e espaços valem); **sem regras de composição** (maiúscula, número, símbolo), que levam a padrões previsíveis como `Senha@123`. Recusa senha de um único caractere repetido, senha igual ao e-mail (igualdade com o CPF já é impossível pelo mínimo de 15) e senha de uma lista embutida de senhas vazadas com 15+ caracteres (SecLists, MIT), informando o motivo, como o NIST exige. Normaliza a senha em NFC antes de validar e de gerar o hash. **Espaços fazem parte da senha**, inclusive nas pontas: não há trim antes do hash, e o login aplica exatamente a mesma normalização. O trim só é usado para comparar com a lista de bloqueio e com o e-mail. PBKDF2 com 210.000 iterações (recomendação da OWASP). A senha nunca aparece em log nem em resposta, nem nas mensagens de validação.
  - **Have I Been Pwned (Pwned Passwords)**, implementado: a senha é conferida contra centenas de milhões de senhas vazadas por *k-anonymity*, e só os 5 primeiros caracteres do hash SHA-1 saem do servidor (a senha nunca). A requisição usa `Add-Padding`, para esconder o tamanho da resposta. É *fail-open*: com timeout de 2 s, se o serviço estiver fora do ar ou lento, o cadastro segue (a lista embutida continua valendo). O logging do `HttpClient` fica desligado para esse client, porque o prefixo do hash iria na URL. Em `PasswordBreachCheck__Enabled`, o padrão é ligado fora de Development, e o compose local o desliga (sem depender da internet e sem rejeitar senhas simples em testes).
- **Mesma origem:** o nginx do `lastro-web` serve o front e faz proxy de `/api/*`. Em dev, quem faz esse papel é o proxy do Vite. Assim não precisamos de CORS com credenciais.
- **Rate limiting:** `RateLimiter` nativo, janela deslizante por IP, em cadastro, login e refresh (o logout compartilha o limite do refresh). Quem passar do limite recebe `429` com `Retry-After`.
- **LGPD:** CPF mascarado nos logs e nas respostas (`***.***.***-12`), cartão só com os 4 últimos dígitos.
- **Em produção:** usaríamos um IdP dedicado (Keycloak, Entra ID). Aqui a autenticação fica no `lastro-customers` pelo escopo do case, e o README registra essa decisão.

## 11. Dados de seed

- **Onde:** só no `lastro-customers`, e só quando `Seed:Enabled=true` (ligado no compose de dev).
- **Como:** os clientes de demonstração são criados **pelo mesmo caminho do cadastro** (handler + outbox). Assim os eventos fluem e **a proposta e os cartões são gerados pelo fluxo real**, sem seed direto nos outros bancos.
- **Idempotente:** se o CPF já existe, o seed pula aquele cliente.
- **Usuários de demonstração** (senhas documentadas no README do `lastro`):

  | Usuário | Perfil no bureau | Resultado esperado |
  |---|---|---|
  | `negado@lastro.dev` | score 80 | Proposta negada |
  | `basico@lastro.dev` | score 350 | 1 cartão de R$ 1.000 |
  | `premium@lastro.dev` | score 820 | 1 cartão de R$ 5.000 e direito a pedir o 2º |

## 12. Observabilidade (mínimo)

- Logs estruturados com **Serilog**, em JSON no console.
- **CorrelationId** propagado do request HTTP para os eventos (MassTransit).
- Health checks em `/health` (banco + RabbitMQ) em cada serviço.
- **Próximos passos (README):** OpenTelemetry com traces distribuídos.

## 13. Testes e qualidade

- **xUnit**, padrão **AAA**, nomes no formato `Method_Scenario_ExpectedResult`.
- **NSubstitute** para mocks e o **test harness do MassTransit** para os consumidores.
- **Cobertura mínima de 80%** (coverlet) em Domain + Features. Infrastructure e `Program.cs` ficam fora da conta.
- **Frontend:** Vitest + Testing Library, também com **cobertura mínima de 80%** (componentes e lógica; `main.tsx` e configs ficam fora).

### CI (GitHub Actions, por repo)

1. `dotnet format --verify-no-changes`.
2. `dotnet build` com warnings tratados como erro.
3. `dotnet test` com coverlet. O pipeline falha se a cobertura ficar abaixo de 80%.

No frontend: `eslint`, `tsc --noEmit` e `vitest --coverage`.

### Git

- Commits semânticos (`feat:`, `fix:`, `test:`, `refactor:`, `docs:`, `chore:`, `ci:`), feitos manualmente.
- Mudanças grandes de roadmap entram por PR, seguindo o template.
- Arquivos de agentes e IA ficam no `.gitignore`.

## 14. Frontend (`lastro-web`)

- React + Vite + TypeScript + Tailwind, servido por nginx no compose.
- **Responsivo** e com **tema claro e escuro** (`dark:` do Tailwind; segue o sistema e tem um toggle que fica salvo).
- **Telas**
  1. **Cadastro.** Ao terminar, faz login automático com a senha recém-criada.
  2. **Login.**
  3. **Painel:**
     - status da proposta (em análise / negada / aprovada);
     - cartões em formato visual (nome, `•••• 1234`, validade, limite);
- **Polling** enquanto a proposta ou os cartões responderem `404`, com backoff de 1/2/4/8/10 s e no máximo 10 tentativas.
- **Roteamento:** react-router.
- **Auth:** o access token fica em memória. Ao recarregar a página, o app chama `/auth/refresh`, e o cookie é enviado automaticamente. Em `401`, tenta o refresh uma vez; se falhar, volta pro login. O refresh é single-flight entre abas com `navigator.locks`, para o refresh token rotativo não ser consumido duas vezes.
- **nginx:** roda sem root (porta 8080) e com CSP `script-src 'self'`; por isso o bootstrap do tema fica em `public/theme-init.js`, não inline.
- **Fontes:** Google Fonts.

## 15. Ambiente local (repo `lastro`)

- O `docker-compose` sobe RabbitMQ (com management e delayed exchange), SQL Server, MongoDB, os 3 serviços e o `lastro-web` (nginx). A rede do compose tem sub-rede fixa (`COMPOSE_SUBNET`, padrão `172.28.0.0/24`) e o nginx um IP fixo (`WEB_IP`, padrão `172.28.0.254`). O customers confia no `X-Forwarded-For` só vindo desse IP (`ForwardedHeaders__KnownNetworks__0` = `WEB_IP/32`): o nginx envia `$proxy_add_x_forwarded_for`, então o rate limit por IP enxerga o usuário real. Confiar na sub-rede inteira permitiria forjar o IP pela porta publicada da API, que chega pelo gateway da sub-rede.
- O `.env.example` traz todas as variáveis, incluindo `Seed:Enabled`. Chaves não ficam nele: são arquivos gerados por `scripts/dev-keys.sh`.
- **Chaves JWT de dev:** `scripts/dev-keys.sh` gera `secrets/jwt-private.pem` e `secrets/jwt-public.pem` (pasta no `.gitignore`). O script é idempotente e nunca sobrescreve chaves existentes. No compose, o `lastro-customers` monta só a chave privada, e `lastro-proposals` e `lastro-cards` montam só a pública, ambas *read-only*.
- **`keys-init`:** serviço de execução única do compose (busybox) que copia as chaves de `./secrets` para volumes nomeados, com a privada em `0400` para o UID 1654 das imagens .NET. Os arquivos do host nunca são alterados, e sem as chaves ele falha avisando para rodar `scripts/dev-keys.sh`.

## 16. Decisões em aberto

Nenhuma no momento.

## 17. Fora do escopo (documentar como próximos passos)

- IdP dedicado (Keycloak, Entra ID).
- Bureau real via HTTP (com Polly: timeout + circuit breaker no `HttpClient`).
- OpenTelemetry, dashboards e alertas.
- Deploy em nuvem (Kubernetes, Azure).
- Reprocessamento de DLQ por interface (hoje é manual, pelo painel do RabbitMQ).

## 18. Evolução planejada

Desenho já decidido (ROADMAP v0.4, "Próximos passos"). A autenticação (§18.1) e o 2º cartão sob demanda (§18.2) estão implementados; o restante segue fora da entrega do case.

### 18.1 JWT e checagem de dono nos GETs (implementado)

- `GET /api/v1/clientes/{id}`, `GET /api/v1/propostas/{clienteId}` e `GET /api/v1/cartoes/{clienteId}` passam a exigir JWT (validado com a chave pública, §10).
- **Autorização:** proteção contra **IDOR**. O `{id}`/`{clienteId}` da rota precisa bater com a claim `sub`, caso contrário a API responde `404`, sem revelar que o recurso existe.
- Chaves RSA de dev geradas por `scripts/dev-keys.sh` e copiadas pelo `keys-init` (não vão no `.env.example`).
- No compose, as chaves precisam ser legíveis pelo usuário do container (UID 1654 nas imagens .NET): resolvido pelo `keys-init`.

### 18.2 2º cartão sob demanda (implementado)

- Na faixa 501–1000, a aprovação emite só o 1º cartão e o 2º fica sob demanda (ter 2 cartões é opcional).
- O `GET /api/v1/cartoes/{clienteId}` volta a devolver quantos cartões o cliente ainda pode pedir.
- `POST /api/v1/cartoes/{clienteId}`: exige JWT e checagem de dono. Pede um cartão adicional e responde:
  - `201` quando emite o cartão;
  - `409` quando o cliente já atingiu o máximo;
  - `404` quando não há proposta aprovada.
- **Concorrência no pedido do 2º cartão:** um update atômico só adiciona o cartão se `cards.length < maxCards` (filtro com `$expr` + `$push`). Dois cliques simultâneos não geram 3 cartões.
- Frontend: um espaço tracejado do tamanho de um cartão, com "+" e o texto **"Pedir outro cartão"**, aparece depois dos cartões quando o cliente ainda tem direito a mais um.

### 18.3 Modo caos do bureau e perfil `chaos`

- **Modo caos** do `FakeBureauScoreProvider` (desligado por padrão, configurável):
  - `Bureau:FailureRate` (ex.: `0.3`) lança uma exceção transitória;
  - `Bureau:LatencyMs` (ex.: `0–2000`) adiciona uma latência aleatória.

  Serve para **demonstrar a resiliência funcionando**: retry, redelivery e, se as tentativas se esgotarem, a mensagem indo para a fila `_error`.
- O `.env.example` passa a trazer as opções do modo caos, e um perfil `chaos` no compose liga as falhas do bureau para a demo de resiliência.
- Nesta entrega, a demo de falha para o Mongo e mostra o retry e a fila `_error`.
