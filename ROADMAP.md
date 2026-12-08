# Lastro — Roadmap

> v0.4. Detalhes técnicos estão em [ARCHITECTURE.md](./ARCHITECTURE.md).
> Cada ticket é pequeno, cabe em uma tarefa e vira um commit semântico.
> Formato: `ID · repo · título`, com os critérios de aceite logo abaixo.
> **Critério padrão:** todo ticket que toca infraestrutura (banco, fila, Mongo) só fecha **validado contra o serviço real do compose**. Isso pega erro de connection string, tipo de coluna ou collation, que só aparece no serviço de verdade.

**Legenda de status:** `[ ]` a fazer · `[~]` em andamento · `[x]` feito

---

## Fase 0 — Fundação

- [x] **T-001 · lastro · Estrutura do repo guarda-chuva**
  - README com visão geral, links para os 4 repos e espaço para prints/GIF das telas no topo.
  - `ARCHITECTURE.md` e `ROADMAP.md` versionados.
  - `.gitignore` com os arquivos de IA (`.claude/`, `CLAUDE.md`, skills).
- [x] **T-002 · lastro · docker-compose de dependências**
  - Sobe RabbitMQ (com management e delayed exchange), SQL Server e MongoDB.
  - Healthchecks configurados; `docker compose up` sobe tudo sem erro.
  - Arquivo `.env.example` com todas as variáveis.
- [x] **T-003 · lastro · Template de PR e convenção de commits**
  - `.github/pull_request_template.md` (contexto, mudança, como testar, impacto no roadmap).
  - Seção sobre commits semânticos no README.
- [x] **T-004 · todos os serviços · Esqueleto .NET 10**
  - Solution com `Api` (Minimal API) e `UnitTests` (xUnit).
  - Serilog, `/health` e `.editorconfig`.
  - `TreatWarningsAsErrors` ligado.
  - README inicial (o que o serviço faz e como rodar).
  - `.gitignore` com os arquivos de IA.
- [x] **T-005 · todos os serviços · Pipeline de CI**
  - Format check, build e test com coverlet.
  - O pipeline falha com cobertura abaixo de 80% (Domain + Features).

## Fase 1 — Cadastro de clientes (`lastro-customers`)

- [x] **T-101 · Validador de CPF**
  - Valida dígitos verificadores e rejeita sequências repetidas (`111.111.111-11`).
  - Testes `[Theory]` com CPFs válidos e inválidos.
- [x] **T-102 · Entidade `Customer` e regras de domínio**
  - Idade mínima de 18 anos, renda maior ou igual a 0, e-mail normalizado.
  - Testes unitários das regras.
- [x] **T-103 · Persistência com EF Core**
  - `DbContext`, mapeamento e migration inicial.
  - Índices únicos em CPF e e-mail.
- [x] **T-104 · `POST /api/v1/clientes`**
  - Valida o request.
  - Cadastra e responde `201` com `Location`.
  - Responde `409` para CPF ou e-mail duplicado e `400` com ProblemDetails.
- [x] **T-105 · Outbox + publicação de `ClienteCadastrado`**
  - MassTransit com o outbox do EF Core: o evento só sai depois do commit.
  - Teste com o harness verificando a publicação.
- [x] **T-106 · `GET /api/v1/clientes/{id}`**
  - Responde `200` ou `404`.
  - O CPF sai mascarado na resposta.
- [x] **T-107 · Rate limiting no cadastro**
  - Janela deslizante por IP; acima do limite, `429` com `Retry-After`.
- [x] **T-108 · Mascaramento de CPF nos logs**
  - Enricher/destructuring do Serilog.
  - Teste garantindo que o CPF nunca sai completo.
  - Inclui mensagens de exceção do SQL Server (violação de índice único traz o valor da chave), mesmo com o log do EF Core em `Debug`.

## Fase 2 — Autenticação (`lastro-customers`)

Movida para [Próximos passos](#próximos-passos).

## Fase 3 — Proposta de crédito (`lastro-proposals`)

- [x] **T-301 · `CreditPolicy` (tabela de faixas)**
  - Devolve status, `MaxCards` e `LimitPerCard`.
  - Testes nas bordas: 0, 100, 101, 500, 501 e 1000.
  - Score fora do intervalo 0–1000 lança exceção.
- [x] **T-302 · `IScoreProvider` + fórmula renda/idade**
  - Fórmula do ARCHITECTURE §8.1.
  - Testes com exemplos e com as bordas de idade e renda.
- [x] **T-303 · `FakeBureauScoreProvider`**
  - Responde os CPFs de demonstração com score fixo.
  - Qualquer outro CPF cai na fórmula.
  - Registrado no DI por configuração.
- [x] **T-305 · Entidade `Proposal` e persistência**
  - EF Core + migration.
  - Índice único em `CustomerId`.
- [x] **T-306 · Consumer de `ClienteCadastrado`**
  - Consulta o bureau, aplica a política, salva e publica `PropostaGerada` via outbox.
  - Idempotente: um evento repetido não gera nova proposta.
- [x] **T-307 · Resiliência do consumer**
  - Retry com intervalos, delayed redelivery, Kill Switch e fila `_error`.
  - Teste com o harness simulando falha do bureau.
- [x] **T-308 · `GET /api/v1/propostas/{clienteId}`**
  - Aberto, sem JWT nesta entrega (a checagem de dono está em Próximos passos). (protegido depois pelo owner check, Próximos passos › Autenticação)
  - Responde `404` enquanto a proposta não existe.

## Fase 4 — Emissão de cartões (`lastro-cards`)

- [x] **T-401 · Gerador de número de cartão**
  - Luhn válido, com BIN de teste.
  - Expõe apenas os últimos 4 dígitos.
  - Testes do Luhn.
- [x] **T-402 · Regra de direito e emissão**
  - A partir de `PropostaGerada`, monta o direito do cliente (`MaxCards`, `LimitPerCard`) e emite todos os cartões da faixa de uma vez: score 101–500 → 1 cartão; 501–1000 → 2 cartões.
  - Testes por faixa.
- [x] **T-403 · Persistência no MongoDB**
  - Um documento por cliente.
  - Índice único em `proposalId`.
- [x] **T-404 · Consumer de `PropostaGerada`**
  - Na aprovação, grava o direito e emite os cartões da faixa direto no consumer (2 cartões para score 501–1000).
  - Idempotente: um evento repetido não gera cartões novos.
- [x] **T-405 · Resiliência do consumer**
  - Retry, redelivery, Kill Switch e fila `_error`.
- [x] **T-406 · `GET /api/v1/cartoes/{clienteId}`**
  - Aberto, sem JWT nesta entrega (a checagem de dono está em Próximos passos). (protegido depois pelo owner check, Próximos passos › Autenticação)
  - Devolve os cartões mascarados e o limite por cartão.

## Fase 5 — Frontend (`lastro-web`)

Movida para [Próximos passos](#próximos-passos).

## Fase 6 — Integração, seed e entrega

- [x] **T-601 · lastro-customers · Seed de demonstração**
  - Três usuários (negado, básico, premium), criados pelo handler de cadastro, para que os eventos fluam.
  - Idempotente e ligado só quando `Seed:Enabled=true`.
  - Os CPFs batem com o bureau fake.
- [x] **T-602 · lastro · Compose completo**
  - Sobe as dependências e os 3 serviços.
  - Um comando sobe tudo.
- [x] **T-603 · lastro · Fluxograma draw.io**
  - Cobre os 3 serviços, o hub de mensageria, o bureau, as DLQs e a autenticação (como próximo passo).
  - Exportado em `.drawio` e `.png`.
- [x] **T-604 · todos os repos · README final**
  - Como rodar, variáveis de ambiente e decisões técnicas.
  - O que acontece em cada falha (serviços).
  - Usuários de demonstração (`lastro`).
- [x] **T-605 · Roteiro de demonstração**
  - Fluxo feliz com os 3 usuários de seed (negado, 1 cartão, 2 cartões).
  - Falha: parar o Mongo, mostrar o retry nos logs e a mensagem indo para a `_error`.
  - Reprocessamento da mensagem pela UI do RabbitMQ.

## Próximos passos

Fora do escopo da entrega do case. Ficam registrados aqui, na ordem sugerida.

O bloco Autenticação foi feito depois da entrega, nas branches `feat/phase-2-auth`.

### Autenticação (antiga fase 2, `lastro-customers`)

Integrada ao compose; entra na `main` junto com as branches `feat/phase-2-auth` de customers, proposals e cards.
As chaves de dev são `0600` e pertencem ao usuário do host, mas as imagens .NET rodam como UID 1654: o serviço `keys-init` do compose resolve, copiando as chaves para volumes com o dono certo.

- [x] **T-201 · Hash de senha e política mínima**
  - `PasswordHasher<T>`; a senha nunca aparece em log nem em resposta.
  - Regra: nunca logar entidades de domínio, só identificadores. Rede de segurança: política de destructuring que projeta `Customer` apenas como `Id` (e CPF mascarado, se fizer falta), sem hash, nome ou e-mail (LGPD); e-mail, quando precisar aparecer, mascarado (`t***@gmail.com`).
- [x] **T-202 · Emissão de JWT RS256**
  - Chave privada vinda da configuração.
  - Claims: `sub` (CustomerId) e `name`. Expira em 15 minutos.
- [x] **T-203 · `POST /api/v1/auth/login`**
  - Devolve o access token no corpo e o refresh token num cookie `httpOnly` + `Secure` + `SameSite=Strict`, com `Path=/api/v1/auth`.
  - Credencial inválida responde `401` genérico, sem dizer se o erro foi no e-mail ou na senha.
  - Rate limit aplicado.
- [x] **T-204 · `POST /api/v1/auth/refresh` com rotação**
  - Lê o refresh token do cookie (guardado com hash no banco).
  - Cada uso gera um par novo.
  - Reuso de um token já usado revoga toda a família.
- [x] **T-205 · `POST /api/v1/auth/logout`**
  - Revoga o refresh token e limpa o cookie.
- [x] **T-206 · Validação de JWT nas outras APIs**
  - Configuração `JwtBearer` com a chave pública.
  - Política "dono do recurso": o `{clienteId}` da rota precisa bater com o `sub`, senão `404`.
  - Documentado para reaproveitar em proposals e cards.
- [x] **T-207 · Proteger `GET /clientes/{id}`**
  - Exige JWT e aplica a política de dono.
- [x] **Owner check nos GETs de proposals e cards**
  - `GET /propostas/{clienteId}` e `GET /cartoes/{clienteId}` passam a exigir JWT e a política de dono (T-206).
- [x] **Política de senha NIST SP 800-63B rev. 4**
  - Mínimo de 15 caracteres (já vem com o T-201 da branch) e consulta ao Have I Been Pwned (k-anonymity).

### Resiliência e cartões

- [ ] **T-304 · Modo caos do bureau**
  - `Bureau:FailureRate` e `Bureau:LatencyMs`, desligados por padrão.
  - Testes com aleatoriedade injetável (sem flaky).
- [ ] **T-407 · `POST /api/v1/cartoes/{clienteId}` (cartão adicional)**
  - Responde `201` quando emite, `409` quando o cliente já atingiu o máximo e `404` quando não há proposta aprovada.
  - Update atômico: só adiciona o cartão se `cards.length < maxCards`.
  - Teste de concorrência: dois pedidos simultâneos não passam do máximo.
  - Requer voltar T-402/T-404 a emitir só o 1º cartão e o GET (T-406) a devolver quantos ainda podem ser pedidos (usado pelo T-508).
- [ ] **Compose: perfil `chaos`**
  - Liga o modo caos do bureau (T-304) para a demo de resiliência.

### Frontend (antiga fase 5, `lastro-web`)

- [ ] **T-501 · Setup**
  - Vite + React + TS + Tailwind.
  - ESLint, Vitest e CI, com cobertura mínima de 80%.
  - Proxy do Vite para `/api/*`.
  - README inicial.
- [ ] **T-502 · Tema claro e escuro + layout responsivo**
  - Segue o sistema por padrão e tem um toggle que fica salvo.
- [ ] **T-503 · Cliente HTTP com auth**
  - Access token só em memória.
  - Ao carregar a página, chama `/auth/refresh`.
  - Em `401`, tenta o refresh uma vez; se falhar, manda pro login.
- [ ] **T-504 · Tela de cadastro**
  - Validação no cliente (CPF, e-mail, senha).
  - Mostra os erros vindos do ProblemDetails.
  - Login automático ao concluir.
- [ ] **T-505 · Tela de login + logout**
- [ ] **T-506 · Painel: status da proposta**
  - Estados em análise, negada e aprovada.
  - Polling com backoff e limite de tentativas.
- [ ] **T-507 · Componente de cartão (HUD)**
  - Mostra nome, `•••• 1234`, validade e limite.
  - Responsivo e funcionando nos dois temas.
- [ ] **T-508 · Botão "Pedir outro cartão"**
  - Só aparece quando o cliente ainda tem direito a mais um.
  - Mostra estado de carregamento e trata o `409`.
- [ ] **T-509 · Imagem nginx**
  - Serve o build e faz proxy de `/api/*` para os serviços.
- [ ] **Compose: frontend + nginx**
  - O compose completo (T-602) passa a subir o frontend.
  - IP real atrás do nginx: o nginx envia `X-Forwarded-For $proxy_add_x_forwarded_for` e os serviços recebem `ForwardedHeaders__KnownNetworks__0` = rede do compose. Sem isso, todo usuário cai no mesmo balde do rate limit.
- [ ] **Demo: pedido do 2º cartão pela UI** (depende de T-407 e T-508).

---

## Decisões em aberto que afetam o roadmap

Nenhuma no momento (ver ARCHITECTURE §16).
