# Lastro — decisões técnicas explicadas

## Como ler este doc

Cada seção explica uma decisão que tomamos (ou vamos tomar) no Lastro, no formato: o problema, a decisão, por que ela funciona, e o erro comum que ela evita. As seções 1 a 9 estão no código; a 10 e a 11 são ideias para quando o Lastro crescer.

A referência de cada decisão é o `ARCHITECTURE.md` e o ticket indicado no título da seção. Quando uma escolha tinha alternativa razoável, ela aparece com o motivo de não ter sido a escolhida.

## 1. IP real atrás de proxy (T-107)

A API só confia no cabeçalho `X-Forwarded-For` quando ele vem de um proxy que nós configuramos; sem configuração, ela usa o IP da conexão e ignora o cabeçalho.

**O problema.** No compose, o navegador fala com o nginx do `lastro-web`, e o nginx repassa `/api/*` para a API. Para a API, toda requisição parece vir do IP do nginx. Um limite "por IP" viraria um balde único: 10 cadastros por minuto para o mundo inteiro.

**Como proxies resolvem.** O proxy acrescenta o IP original num cabeçalho, por convenção `X-Forwarded-For: <ip do cliente>`. O middleware `UseForwardedHeaders` do ASP.NET lê esse cabeçalho e troca o `RemoteIpAddress` pelo IP original.

**A armadilha: spoofing.** O cabeçalho é texto livre. Qualquer cliente pode mandar `X-Forwarded-For: 1.2.3.4` direto para a API. Se a API acreditar em qualquer um, um atacante troca de "IP" a cada requisição e o rate limit nunca dispara.

**A decisão.** A API só aceita o cabeçalho quando a conexão chega de uma rede da lista `ForwardedHeaders:KnownNetworks`. Limpamos até os padrões do .NET, que confiam em loopback (127.0.0.1), porque eles deixariam qualquer processo local forjar o IP. No compose, a lista tem só o IP fixo do nginx (WEB_IP, como /32): confiar na sub-rede inteira deixaria forjar o IP quem chamasse direto a porta publicada da API.

O mesmo cabeçalho tem dois destinos: vindo do nginx (rede listada), vale; vindo de qualquer outro lugar, é ignorado.

**A pegadinha do próprio .NET (achada no teste real).** O `ForwardedHeadersMiddleware` trata as duas listas vazias (`KnownProxies` e `KnownIPNetworks`) como "confiar em todos". Limpar os padrões sem adicionar nenhuma rede abriu exatamente o buraco que queríamos fechar: depois de um 429, mandar outro `X-Forwarded-For` dava um balde novo. A correção: sem rede configurada, o middleware não aplica o cabeçalho (`ForwardedHeaders.None`). Lição: configuração de segurança se valida com o ataque, não lendo o código. Outro detalhe: `localhost` pode resolver para IPv6 (`::1`), que não está em `127.0.0.0/8`.

**Regra para levar:** um cabeçalho que o cliente consegue escrever só vale como prova quando quem o escreveu é alguém em quem você confia. Isso vale também para `X-Forwarded-Proto`, `X-Real-IP` e `Forwarded`.

## 2. Rate limiting (T-107)

O cadastro aceita 10 requisições por minuto por IP, numa janela deslizante de 6 segmentos de 10 s; a 11ª recebe `429 Too Many Requests` com `Retry-After`.

**Os três algoritmos comuns** (todos nativos no .NET, em `System.Threading.RateLimiting`):

| Algoritmo         | Como conta                                                                | Ponto fraco                                                         |
| ----------------- | ------------------------------------------------------------------------- | ------------------------------------------------------------------- |
| Janela fixa       | Zera o contador a cada minuto cheio (12:00, 12:01…)                       | Rajada na virada: 10 às 12:00:59 + 10 às 12:01:00 = 20 em 2 s       |
| Janela deslizante | Divide a janela em segmentos; ao andar 10 s, sai só o segmento mais velho | Um pouco mais de memória por cliente                                |
| Token bucket      | Um balde enche N fichas por período; cada requisição gasta uma            | Bom para tráfego com rajadas legítimas; menos intuitivo de explicar |

**Por que deslizante.** O `ARCHITECTURE.md` §10 pede, e ela fecha a brecha da virada de minuto sem complicar. Com 6 segmentos, o limite real nunca passa de 10 em qualquer janela de 60 s, com erro de no máximo 10 s.

**`QueueLimit = 0`.** Quem passa do limite é rejeitado na hora, em vez de esperar numa fila. Fila em cadastro só segura conexões abertas de quem está abusando.

**`Retry-After`.** É um cabeçalho HTTP padrão: diz em quantos segundos tentar de novo. Clientes bem-comportados (e o nosso frontend) respeitam; arredondamos para cima e nunca mandamos 0.

**Por que por IP e não por usuário.** O cadastro é público: ainda não existe usuário. Login e refresh (fase 2) usam a mesma ideia. Limite por IP tem um custo conhecido: pessoas atrás do mesmo NAT (uma empresa, uma universidade) dividem o balde; 10 por minuto é folgado para isso.

## 3. Cadastro duplicado e race condition (T-103, T-104)

Quem garante que não existem dois clientes com o mesmo CPF ou e-mail é o índice único do banco; a checagem na aplicação é só o caminho rápido para responder 409.

**O problema (check-then-act).** O código ingênuo faz "existe esse CPF? não → insere". Duas requisições simultâneas fazem a pergunta ao mesmo tempo, as duas ouvem "não", e as duas inserem. No teste do T-104, 30 requisições paralelas com o mesmo CPF passaram 29 vezes pela checagem antes de alguém gravar.

**A decisão.**

1. Checagem prévia (`ExistsAsync`): resolve o caso comum com um 409 limpo e sem exceção.
2. Índice único em `Cpf` e em `Email`: o SQL Server recusa o segundo insert com o erro 2601/2627, mesmo com mil instâncias da API.
3. O repositório reconhece esses dois códigos e devolve "duplicado" → 409. Qualquer outro erro sobe normalmente.

**Por que não um lock na aplicação.** Um `lock` ou `SemaphoreSlim` só vale dentro de um processo; com duas réplicas da API, cada uma tem o seu. Transação `SERIALIZABLE` funcionaria, mas deixa o banco mais lento e dá deadlock sob carga. O índice único é a regra no único lugar que todos compartilham.

**O 409 é genérico de propósito.** "CPF ou e-mail já cadastrado", sem dizer qual. Se dissesse "este CPF já existe", o endpoint viraria uma consulta grátis para descobrir se um CPF é cliente (enumeração).

## 4. Transactional outbox e entrega "pelo menos uma vez" (T-105)

O evento `ClienteCadastrado` é gravado numa tabela (`OutboxMessage`) na mesma transação do cliente; um serviço em segundo plano do MassTransit lê essa tabela e envia ao RabbitMQ.

**O problema (dual write).** "Salvar no banco" e "publicar na fila" são dois sistemas, e não existe transação que abranja os dois:

- salva e o RabbitMQ está fora → cliente existe, proposta nunca é gerada;
- publica e o banco falha depois → a proposta é gerada para um cliente que não existe.

**A decisão.** Transformar dois writes em um: o evento vira uma linha no mesmo banco, no mesmo `SaveChanges`. Ou os dois ficam, ou nenhum. A entrega para a fila acontece depois, com retry, até dar certo. No teste com o RabbitMQ parado, o cadastro respondeu 201, a mensagem ficou na tabela e saiu sozinha quando o broker voltou.

**O custo: "pelo menos uma vez" (at-least-once).** Se o envio acontece e o processo cai antes de marcar a linha como enviada, ela é enviada de novo. Por isso o consumidor (o `lastro-proposals`) precisa ser idempotente: ele guarda os IDs já processados (inbox) e tem índice único em `CustomerId`. "Exatamente uma vez" entre sistemas distribuídos não existe na prática; existe "pelo menos uma vez" + dedup no destino.

**Um detalhe que só apareceu na corrida.** Quando o índice único recusa o cliente, a linha do outbox já estava pendente no mesmo contexto do EF. O repositório limpa o contexto (`ChangeTracker.Clear()`) para que o evento de um cadastro recusado nunca saia. Validado: 30 cadastros simultâneos, 1 mensagem.

## 5. Health checks: o que "saudável" quer dizer (T-103, T-105)

O `/health` responde 503 quando o SQL Server ou o RabbitMQ está inacessível, porque cada um tem um check que abre conexão de verdade.

**O que aprendemos no T-105.** O MassTransit registra um check próprio, mas ele mede "o bus subiu e as filas de consumo estão prontas". Esta API só publica, não tem filas de consumo; depois de subir, o check ficou "Ready" com o broker desligado há 30 s. Um health check que nunca falha é pior do que nenhum, porque dá confiança falsa.

**A decisão.** Um check que abre uma conexão curta com o RabbitMQ, com timeout de 3 s (sem ele, uma rede que não responde trava o `/health` por 30 s) e uma linha de log em vez de stack trace a cada falha.

**Liveness vs readiness** (vocabulário do Kubernetes, útil em qualquer lugar):

- _liveness_ = "o processo está vivo?" Se falhar, reinicia o container. Não deve depender do banco, senão uma queda do banco reinicia todas as APIs à toa.
- _readiness_ = "consigo atender agora?" Se falhar, o balanceador para de mandar tráfego, sem reiniciar. Banco e broker entram aqui.

Hoje o Lastro tem um `/health` só, que se comporta como readiness. Quando houver orquestrador, vale separar em dois endpoints.

**O mesmo erro no compose.** O healthcheck do RabbitMQ usava `rabbitmq-diagnostics ping`, que responde ok assim que o processo Erlang sobe, mesmo com o RabbitMQ travado no boot. Trocamos por `check_running`, que só passa com a aplicação de pé.

## 6. Dados sensíveis: CPF, senha e o que vaza sem você ver (T-101, T-104, T-106, T-108)

O CPF completo só existe no banco e no evento para o bureau; em respostas e logs ele sai como `***.***.***-25`, e a senha só existe como hash.

**CPF como value object.** O tipo `Cpf` guarda os dígitos, mas o `ToString()` devolve a versão mascarada. Assim, um `logger.LogInformation("{Cpf}", cpf)` esquecido no futuro já sai seguro por padrão. Segurança que depende de todo mundo lembrar sempre falha uma vez.

**O vazamento que ninguém escreveu.** No T-104, o reviewer achou um caminho que nenhum código nosso logava: quando o índice único recusa um insert, a mensagem de erro do SQL Server traz o valor duplicado ("The duplicate key value is (52998224725)"), e o EF Core loga essa exceção como Error. Rebaixamos esses dois eventos do EF para Debug; o T-108 vai cobrir o caso de alguém ligar Debug em produção. Lição: mensagens de exceção de bibliotecas são dados, e podem conter dados pessoais.

**Duas camadas no T-108.** A regra principal é não logar dado pessoal: logar ids, nunca entidades (um `{@Customer}` levaria nome, e-mail e hash da senha). Como alguém vai esquecer um dia, existem redes de segurança: uma política de _destructuring_ que transforma `Cpf` na versão mascarada, e um formatador na saída do console que mascara qualquer CPF válido no texto final, inclusive dentro de exceções. Ele só mascara números que passam no dígito verificador, para não esconder telefones e ids. Um detalhe que o reviewer achou: no JSON do log, quebras de linha viram `\n` e caracteres de controle viram `\u000B`; um CPF logo depois deles parecia "colado numa letra" e escapava. Rede de segurança também precisa de teste de borda.

**Senha com `PasswordHasher<T>`.** Ele gera hash PBKDF2 com salt aleatório por senha e muitas iterações. _Salt_ faz duas senhas iguais terem hashes diferentes (mata tabelas pré-calculadas); _iterações_ deixam cada tentativa de força bruta cara. O formato também guarda a versão do algoritmo, então dá para endurecer depois sem quebrar senhas antigas. Nunca usar SHA-256 puro: ele é rápido de propósito, e rápido é ruim para senha.

**Política de senha pelo NIST SP 800-63B rev. 4 (T-201).** O guia atual (versão final de 2025) troca "maiúscula, número e símbolo" por tamanho e bloqueio de senhas conhecidas: regras de composição geram `Senha@123`, que todo atacante testa primeiro, e o NIST as proíbe (SHALL NOT). Como no Lastro a senha é o único fator de autenticação, o mínimo obrigatório é **15 caracteres** (8 só vale quando há MFA): por isso frases-senha como "girassol manso azul" viram o normal. Máximo de 128, contado em code points (um emoji vale 1). Recusa senha repetida, igual ao e-mail ou CPF, ou presente numa lista de 10.898 senhas vazadas com 15+ caracteres. Antes de tudo, a senha é normalizada em NFC, para que "é" digitado de dois jeitos gere o mesmo hash. Lição do caminho: começamos pela rev. 3 (mínimo 8, NFKC) e só ao conferir o texto normativo vimos que a rev. 4 mudou os dois pontos. "Seguir o padrão" exige ler a versão vigente, não a que a gente lembra.

**Have I Been Pwned, com fail-open.** A API Pwned Passwords confere a senha contra centenas de milhões de senhas vazadas sem receber a senha: o servidor manda só os 5 primeiros caracteres do hash SHA-1 (_k-anonymity_) e compara o resto localmente. O custo é uma chamada externa em todo cadastro, então ela tem timeout curto e, se o serviço cair, o cadastro segue (fail-open): a lista local e o tamanho mínimo continuam valendo. No compose local a checagem fica desligada (`PasswordBreachCheck__Enabled=false`) para a demo não depender de internet.

**404 em vez de 403.** No T-207, se um cliente pedir os dados de outro, a API responde 404, igual a um id que não existe. Um 403 confirmaria "esse id existe, só não é seu". O GET do T-106 já responde um 404 vazio, então os dois casos vão ficar idênticos.

**LGPD em uma frase.** Coletar o mínimo, mostrar o mínimo, e saber onde cada dado pessoal mora. O CPF trafega só no `ClienteCadastrado` porque o bureau precisa dele; o `PropostaGerada` já não leva.

## 7. Dinheiro: rejeitar em vez de arredondar (T-104)

A renda mensal com mais de 2 casas decimais é recusada com 400; o valor que o cliente mandou é exatamente o que fica no banco, ou ele recebe um erro.

**`decimal`, nunca `double`.** `double` é binário: `0.1 + 0.2` dá `0.30000000000000004`. `decimal` guarda base 10 exata, que é como dinheiro funciona. No banco, `decimal(18,2)`: 18 dígitos no total, 2 depois da vírgula, máximo de 9.999.999.999.999.999,99.

**O problema que o reviewer achou.** Com `5000.555`, o SQL Server arredonda sozinho ao gravar numa coluna de 2 casas, e não sabemos qual regra ele usa sem ler a documentação do driver. Pior: `9999999999999999.995` passava na validação de limite e, arredondado para cima, estourava a coluna (500).

**Por que rejeitar.** Arredondar dinheiro em silêncio muda o que alguém declarou. Se arredondar for preciso, a regra tem que ser explícita: _half away from zero_ (5000,555 → 5000,56, o "arredondamento comercial") ou _half to even_ (bancário, padrão do .NET, que alterna para não acumular viés em somas grandes). Aqui não há motivo para escolher um: ninguém ganha uma renda com fração de centavo.

**Detalhe de implementação.** A regra compara o valor, não o formato: `5000.550` tem 3 casas escritas, mas vale `5000.55` e passa. O teste usa `decimal.Round(v, 2) != v`.

## 8. Infraestrutura local (T-002, T-103, fix de RabbitMQ)

Três decisões de infra que parecem detalhe e evitam horas de depuração.

**Hostname fixo no RabbitMQ.** O RabbitMQ guarda os dados numa pasta com o nome do nó, `rabbit@<hostname>`. Sem `hostname:` no compose, cada container novo ganha um hostname aleatório, então o volume "persistente" começava vazio a cada `down`/`up` e filas e mensagens sumiam. Descobrimos porque um exchange durável desapareceu entre dois testes. Com `hostname: rabbitmq`, fila e mensagem persistente sobreviveram ao ciclo.

**Migrations fora do startup.** A API não roda `Database.Migrate()` ao subir. Com duas réplicas subindo juntas, as duas tentam migrar ao mesmo tempo; e uma migration que falha derruba a API em vez de falhar num passo de deploy visível. No compose, cada banco tem um migrator: um job de execução única que aplica um bundle de migrations do EF Core assim que o SQL Server fica saudável e termina em `Exited (0)`. A API só sobe depois que ele conclui (`service_completed_successfully`). Em produção, o mesmo bundle rodaria como etapa de CI/CD ou Job do Kubernetes.

**`dotnet-ef` como ferramenta local.** O `.config/dotnet-tools.json` fixa a versão (10.0.15). Quem clona roda `dotnet tool restore` e usa a mesma versão do EF que o projeto, sem depender do que está instalado globalmente.

**Licença como critério técnico.** O MassTransit v9 passou a ter licença comercial; a v8.5.12 é Apache-2.0. Para um portfólio que qualquer um deve conseguir clonar e rodar, uma dependência que exige chave de licença é um bloqueio, mesmo sendo a versão mais nova.

## 9. Autenticação da fase 2: JWT, refresh token e cookies (T-201 a T-207)

O login devolve dois tokens com papéis diferentes: um access token JWT curto (15 min), guardado só na memória do frontend, e um refresh token opaco e longo, guardado num cookie que o JavaScript não consegue ler.

**JWT em 30 segundos.** Três partes em base64 separadas por ponto: cabeçalho, _claims_ (dados como `sub` = id do cliente, `exp` = expiração) e assinatura. Qualquer um lê o conteúdo; só quem tem a chave consegue assinar. O servidor confia no token porque a assinatura confere, sem consultar o banco.

**RS256 em vez de HS256.** HS256 usa uma chave secreta só, que assina e verifica: todo serviço que valida o token também conseguiria emitir um. RS256 usa um par: o `lastro-customers` assina com a chave privada; `lastro-proposals` e `lastro-cards` recebem só a pública e conseguem verificar, nunca emitir. Se um deles for comprometido, o atacante não fabrica tokens.

**Chaves em arquivo, nunca no git (T-202).** Em dev, o `scripts/dev-keys.sh` do repo `lastro` gera `secrets/jwt-private.pem` e `secrets/jwt-public.pem` numa pasta ignorada pelo git. Ele não sobrescreve chaves existentes, para não invalidar tokens já emitidos. Os serviços leem os caminhos por `Jwt__PrivateKeyPath` e `Jwt__PublicKeyPath`.

**Menor privilégio no compose.** O `lastro-customers` monta só a chave privada; `lastro-proposals` e `lastro-cards` montam só a pública, em modo somente leitura. Entregar segredo como arquivo montado é o mesmo modelo do Kubernetes e do Docker Swarm em produção.

**JWKS: como a chave pública seria distribuída.** Hoje a pública chega por arquivo, então trocar o par exige redistribuir e reiniciar tudo ao mesmo tempo. Com JWKS (_JSON Web Key Set_), o emissor publica suas chaves públicas em `/.well-known/jwks.json`, e cada token leva no cabeçalho o `kid`, o id da chave que o assinou. Na rotação, o JWKS publica a chave nova e a antiga juntas: tokens antigos valem até expirar e os novos já usam a nova, sem apagão.

**Por que o SSO parece não ter nada disso.** Com Entra ID ou Keycloak, o serviço só recebe a URL do provedor. A biblioteca lê o documento de discovery (`/.well-known/openid-configuration`), acha o `jwks_uri`, guarda as chaves em cache e rebusca quando aparece um `kid` desconhecido. No Lastro, o endpoint JWKS fica no README como próximo passo.

**Por que dois tokens.** Um JWT não dá para revogar antes do `exp` (ninguém consulta o banco). Então ele vive pouco: um token roubado vale 15 min. O refresh token é o oposto: opaco (só um número aleatório), guardado no banco _com hash_ (igual senha) e revogável a qualquer momento.

**Rotação e família.** A cada uso, o refresh token é trocado por um novo e o antigo morre. Se um token já usado aparecer de novo, alguém o copiou: a API revoga a família inteira (todos os tokens daquela sessão), derrubando o ladrão e o usuário legítimo, que faz login de novo.

**Os atributos do cookie, um por um:**

| Atributo            | O que faz                                                          | Contra o quê                                                  |
| ------------------- | ------------------------------------------------------------------ | ------------------------------------------------------------- |
| `HttpOnly`          | JavaScript não lê o cookie                                         | XSS roubar o refresh token                                    |
| `Secure`            | Só trafega em HTTPS                                                | Captura na rede                                               |
| `SameSite=Strict`   | O navegador não envia o cookie em requisições vindas de outro site | CSRF (um site malicioso disparar `/auth/refresh` em seu nome) |
| `Path=/api/v1/auth` | O cookie só vai para as rotas de auth                              | Reduz onde o token aparece (logs, outras rotas)               |

**Por que o access token fica só em memória.** Em `localStorage`, qualquer script injetado na página (XSS) o lê e manda embora. Em memória, ele some ao recarregar a página, e o frontend pede outro pelo refresh (que está no cookie que o script não alcança).

**Mesma origem.** O nginx serve o frontend e faz proxy de `/api/*`, então navegador e API estão na mesma origem. Sem isso, cookie entre domínios exigiria CORS com credenciais e `SameSite=None`, que é mais frágil.

**IDOR.** _Insecure Direct Object Reference_: trocar o id na URL (`/clientes/123` → `/clientes/124`) e ver dados de outra pessoa. O T-207 compara o id da rota com a claim `sub` e responde 404 quando não bate (seção 6).

## 10. PKCE e OAuth: o que são e por que o Lastro ainda não usa

O Lastro não usa PKCE porque o próprio `lastro-customers` recebe a senha e emite os tokens; PKCE entra quando o login passa para um provedor de identidade externo (Keycloak, Entra ID), como o `ARCHITECTURE.md` §10 prevê para produção.

**OAuth 2.0 / OpenID Connect.** Em vez de o app pedir a senha, ele redireciona o usuário para o provedor de identidade (IdP). O usuário faz login lá, e o IdP devolve ao app um _authorization code_, que o app troca por tokens. O app nunca vê a senha. É o "Entrar com Google".

**O problema que o PKCE resolve.** Um app que roda no navegador ou no celular é um _cliente público_: não consegue guardar segredo, porque qualquer um lê o código dele. Se um atacante interceptar o _authorization code_ no redirecionamento (uma extensão maliciosa, outro app registrado no mesmo esquema de URL no celular), ele troca o código pelos tokens antes do app legítimo.

**Como o PKCE funciona** (_Proof Key for Code Exchange_, RFC 7636):

1. O app gera um segredo aleatório só para esta tentativa de login, o `code_verifier`.
2. Calcula `code_challenge = SHA-256(code_verifier)` e manda só o _challenge_ junto do redirecionamento ao IdP.
3. O usuário faz login; o IdP devolve o _authorization code_.
4. Para trocar o code por tokens, o app envia o code **e o `code_verifier` original**.
5. O IdP calcula o SHA-256 do verifier e compara com o challenge que guardou. Bateu → entrega os tokens.

Quem interceptou o code não tem o verifier (ele nunca saiu do app, só o hash saiu), então o code roubado não serve para nada. Hash é de mão única: do challenge não se chega ao verifier.

**Quando usar.** Hoje o OAuth 2.1 recomenda PKCE em _todo_ fluxo de authorization code, inclusive em clientes que têm segredo. O fluxo antigo _implicit_ (token direto na URL) está descontinuado.

**Como seria no Lastro.** Com Keycloak: o `lastro-web` redireciona para o Keycloak com PKCE; o Keycloak emite os JWTs RS256; os três serviços só validam com a chave pública do Keycloak. O `lastro-customers` deixaria de guardar senha e de emitir token, e o T-201 a T-206 virariam configuração. Fica registrado no README como próximo passo.

## 11. Para crescer: escala num banco de verdade (ideias, fora do escopo)

O Lastro é dimensionado para uma demo; esta seção lista o que mudaria se ele virasse produto, com milhões de clientes. Nada aqui será implementado nem testado no case.

**O ponto de partida que já ajuda.** As APIs não guardam estado em memória entre requisições (sessão fica no JWT e no banco), então dá para rodar várias réplicas atrás de um balanceador. A mensageria com outbox e consumidores idempotentes também já tolera várias cópias de cada serviço.

| Tema                    | Como está hoje                                                               | O que mudaria em escala                                                                                                     |
| ----------------------- | ---------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| Rate limit distribuído  | Contador em memória, por instância: com 5 réplicas o limite real vira 50/min | Contador compartilhado (Redis) ou limite no gateway (Azure API Management, Envoy, `limit_req` do nginx)                     |
| Chave do limite         | IP (IPv6 por endereço inteiro)                                               | Combinar IP, prefixo IPv6 /64, dispositivo e, no login, a conta; limites adaptativos e CAPTCHA após falhas                  |
| Proteção de borda       | Nenhuma além do rate limit                                                   | WAF e detecção de bots antes de chegar à API                                                                                |
| Escala das APIs         | Uma instância por serviço                                                    | Autoscaling horizontal (Kubernetes HPA por CPU ou requisições por segundo)                                                  |
| Escala dos consumidores | Um consumidor por fila                                                       | Vários consumidores competindo na mesma fila, escalados pelo tamanho da fila (KEDA)                                         |
| Broker                  | Um RabbitMQ                                                                  | Cluster com quorum queues, ou Azure Service Bus (no MassTransit é troca de configuração)                                    |
| Banco                   | Um SQL Server por serviço                                                    | Réplicas de leitura para os GETs, pool de conexões dimensionado, limpeza periódica da tabela de outbox                      |
| Requisições repetidas   | 409 por índice único                                                         | Cabeçalho `Idempotency-Key` em POSTs, padrão em APIs financeiras: o cliente pode repetir com segurança depois de um timeout |
| Observabilidade         | Logs estruturados e `/health`                                                | OpenTelemetry com traces entre serviços, métricas e SLOs (ex.: 99,9% dos cadastros em menos de 500 ms)                      |
| Capacidade              | Validado com 30 requisições paralelas                                        | Teste de carga (k6, NBomber) antes de cada mudança grande, para achar o gargalo antes do cliente                            |

**A ordem que faria sentido.** Primeiro medir (observabilidade e teste de carga), depois tirar estado de memória (rate limit no Redis ou no gateway), e só então escalar réplicas. Escalar antes de medir costuma só multiplicar o gargalo.

## Glossário rápido

| Termo                   | Em uma frase                                                                                                                                                                                                                                                                                                                            |
| ----------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| At-least-once           | A mensagem chega uma ou mais vezes, nunca zero; o consumidor deduplica                                                                                                                                                                                                                                                                  |
| Check-then-act          | Ler um estado e agir em seguida, achando que ele não mudou no meio; a raiz das race conditions                                                                                                                                                                                                                                          |
| CPF mnemônico           | CPF de teste válido cujos 9 primeiros dígitos guardam o score da demo, e os 2 últimos são os dígitos verificadores calculados: 000.000.080-95 → 80 (negado), 000.000.350-68 → 350 (1 cartão), 000.000.820-66 → 820 (2 cartões). Quem lê o número já sabe o resultado esperado, e o CPF não pertence a uma pessoa real                   |
| Credential stuffing     | Testar em massa pares de e-mail e senha vazados de outros sites, espalhando as tentativas por muitos IPs para escapar de limites por IP                                                                                                                                                                                                 |
| CSRF                    | Um site malicioso faz o navegador enviar uma requisição autenticada para outro site                                                                                                                                                                                                                                                     |
| Dead-letter queue (DLQ) | Fila para onde vão as mensagens que não puderam ser processadas, para análise e reprocessamento. No Lastro são as filas \_error do MassTransit (ClienteCadastrado_error, PropostaGerada_error)                                                                                                                                          |
| Dígito verificador      | Os 2 últimos dígitos do CPF, calculados a partir dos 9 primeiros (soma com pesos, resto da divisão por 11). Por isso qualquer base de 9 dígitos vira um CPF válido; só as sequências repetidas, como 111.111.111-11, são recusadas                                                                                                      |
| Dual write              | Gravar em dois sistemas sem transação comum; resolvido pelo outbox                                                                                                                                                                                                                                                                      |
| Enumeração              | Usar respostas diferentes da API para descobrir quais CPFs, e-mails ou ids existem                                                                                                                                                                                                                                                      |
| HPA                     | Horizontal Pod Autoscaler: o autoscaling padrão do Kubernetes, que cria ou remove cópias de um serviço pela CPU ou memória, nunca abaixo de 1                                                                                                                                                                                           |
| IDOR                    | Acessar o recurso de outra pessoa trocando o id na URL                                                                                                                                                                                                                                                                                  |
| Idempotência            | Processar a mesma mensagem duas vezes tem o mesmo efeito que uma                                                                                                                                                                                                                                                                        |
| Inbox                   | Tabela de mensagens já processadas, usada pelo consumidor para ignorar repetidas                                                                                                                                                                                                                                                        |
| JWKS                    | Endpoint onde o emissor publica suas chaves públicas em JSON, para os serviços validarem tokens e acompanharem rotações sozinhos                                                                                                                                                                                                        |
| KEDA                    | Kubernetes Event-Driven Autoscaling: escala cópias de um serviço por eventos externos (ex.: mensagens esperando na fila), inclusive até zero                                                                                                                                                                                            |
| kid                     | Key ID: campo no cabeçalho do JWT que diz qual chave o assinou, para o validador escolher a certa no JWKS                                                                                                                                                                                                                               |
| Kill Switch             | O circuit breaker do MassTransit: quando a taxa de falhas passa do limite, o consumidor para de consumir por um tempo, protegendo a dependência que está com problema                                                                                                                                                                   |
| Menor privilégio        | Dar a cada parte só o acesso de que ela precisa (ex.: proposals só com a chave pública do JWT; cada serviço com usuário só no próprio banco)                                                                                                                                                                                            |
| NIST SP 800-63B         | Guia do instituto de padrões dos EUA para autenticação digital; para senhas, pede tamanho mínimo e bloqueio de senhas fracas, e desaconselha regras de composição e troca periódica forçada. O Lastro segue a rev. 4 (2025): 15 a 128 caracteres para senha como fator único, sem exigir maiúscula, número ou símbolo, normalização NFC |
| Outbox                  | Tabela onde o evento é gravado junto com o dado, enviado depois por um processo separado                                                                                                                                                                                                                                                |
| PKCE                    | Prova, com um segredo de uso único e seu hash, que quem troca o authorization code é quem iniciou o login                                                                                                                                                                                                                               |
| Race condition          | Resultado que depende da ordem de execução de operações simultâneas                                                                                                                                                                                                                                                                     |
| Rate limiting           | Limitar quantas requisições um cliente faz por período                                                                                                                                                                                                                                                                                  |
| Reprodutibilidade       | Processar o mesmo evento a qualquer momento dá sempre o mesmo resultado; exige que a decisão use só dados do evento, nunca o relógio de quem processa                                                                                                                                                                                   |
| Salt                    | Valor aleatório somado à senha antes do hash para que senhas iguais gerem hashes diferentes                                                                                                                                                                                                                                             |
| Shovel                  | Plugin do RabbitMQ que move mensagens de uma fila para outra; é ele que faz funcionar o botão Move messages, usado para devolver a DLQ à fila original                                                                                                                                                                                  |
| Spoofing                | Falsificar uma identidade, como o IP num cabeçalho                                                                                                                                                                                                                                                                                      |
| XSS                     | Script injetado na página que roda com as permissões do usuário                                                                                                                                                                                                                                                                         |

## Apêndice: o Lastro para quem não é da área

### O que é

O Lastro é a simulação de um app de banco que decide, em segundos, se uma pessoa pode ter cartão de crédito. A pessoa preenche um cadastro, o sistema calcula uma nota de crédito (o score) e, se a nota for boa, um cartão aparece na tela.

Por trás disso há três "balcões" independentes, como num banco de verdade:

1. **Cadastro**, que confere os dados e guarda o cliente.
2. **Análise de crédito**, que calcula a nota e decide quanto de limite liberar.
3. **Cartões**, que emite o cartão quando a análise aprova.

Os balcões não se falam diretamente. Cada um deixa um recado numa "caixa de correio" (o RabbitMQ), e o próximo pega o recado quando estiver pronto.

### Por que isso importa

- **Nada se perde:** se um balcão cair no meio do caminho, o recado espera na caixa e é processado quando ele voltar. Ninguém fica com o cadastro feito e sem resposta.
- **Nada se repete:** se um recado chegar duas vezes, o sistema percebe, e ninguém ganha dois cartões por engano.
- **Erro não some:** um recado que não deu para processar vai para uma "caixa de pendências" (a dead-letter queue), onde alguém pode olhar e reenviar com um clique.
- **Dados protegidos:** CPF e número do cartão aparecem mascarados (`***.***.***-12`, `•••• 1234`), e cada pessoa só vê os próprios dados.
- **Dinheiro sem arredondamento a favor:** a nota é sempre arredondada para baixo, então ninguém ganha crédito por causa de centavos.

### Como rodar no seu computador

Você precisa de duas coisas instaladas: o **Git** e o **Docker Desktop** (Windows ou Mac; no Linux, Docker e Docker Compose). No Windows, rode os comandos no **Git Bash** ou no **WSL**.

1. Crie uma pasta, por exemplo `lastro-workspace`, e abra o terminal dentro dela.
2. Baixe os cinco repositórios, lado a lado:

```bash
for r in lastro lastro-customers lastro-proposals lastro-cards lastro-web; do
  git clone https://github.com/tabskey/$r.git
done
```

3. Entre no repositório principal, prepare as configurações e suba tudo:

```bash
cd lastro
cp .env.example .env
./scripts/dev-keys.sh
docker compose up -d --build
```

4. Espere uns 2 minutos na primeira vez (ele monta tudo do zero) e abra **http://localhost:5180** no navegador.
5. Entre com um dos usuários de teste:

| E-mail               | Senha                       | O que você vai ver                           |
| -------------------- | --------------------------- | -------------------------------------------- |
| `negado@lastro.dev`  | `demo-password-negado-123`  | Crédito negado                               |
| `basico@lastro.dev`  | `demo-password-basico-123`  | 1 cartão de R$ 1.000                         |
| `premium@lastro.dev` | `demo-password-premium-123` | 1 cartão de R$ 5.000 e a opção de pedir o 2º |

Para desligar tudo: `docker compose down`. Para apagar também os dados de teste: `docker compose down -v`.

### Se algo der errado

- **"docker: command not found"**: o Docker Desktop não está instalado ou não está aberto.
- **A página não abre**: rode `docker compose ps` e confira se os serviços aparecem como `running` ou `healthy`. Os dois "migrators" aparecem como `Exited (0)`, e isso é normal: eles só preparam o banco e terminam.
- **"Chaves JWT não encontradas"**: faltou o passo `./scripts/dev-keys.sh`.
