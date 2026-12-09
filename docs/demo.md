# Roteiro de demonstração

Cerca de 10 minutos: o fluxo feliz com os 3 perfis de seed, uma falha no MongoDB com retry até a fila `_error`, o reprocessamento pela UI do RabbitMQ e o pedido do 2º cartão pela UI.

## 0. Preparar (antes da apresentação)

Na raiz do repositório `lastro`:

```bash
./scripts/dev-keys.sh    # chaves JWT de dev (idempotente)
docker compose down -v   # apaga todos os dados locais: a demo começa de um banco limpo
docker compose -f docker-compose.yml -f docker-compose.demo.yml up -d --build
docker compose ps -a     # migrators em Exited (0); os demais up e healthy
```

O `docker-compose.demo.yml` só comprime os intervalos de retry e redelivery, para a falha chegar à `_error` ao vivo. Sem ele, valem os padrões de produção.

Deixe abertos:

- um terminal para os comandos abaixo;
- o painel do RabbitMQ em http://localhost:15672 (usuário e senha do `.env`).

## 1. Fluxo feliz (3 perfis)

O seed criou os 3 clientes pelo mesmo fluxo do cadastro real. Pegue os ids no log:

```bash
docker compose logs customers | grep "Seed: created"
```

Os GETs exigem token. Para cada perfil, faça login (e-mails e senhas no [README](../README.md#-usuários-de-demonstração)) e consulte a proposta e os cartões com o id dele:

```bash
TOKEN=$(curl -s -X POST http://localhost:5171/api/v1/auth/login -H 'Content-Type: application/json' \
  -d '{"email":"basico@lastro.dev","password":"demo-password-basico-123"}' | jq -r .accessToken)
curl -s -H "Authorization: Bearer $TOKEN" http://localhost:5172/api/v1/propostas/<id>
curl -s -H "Authorization: Bearer $TOKEN" http://localhost:5175/api/v1/cartoes/<id>
```

| Perfil | Proposta | Cartões |
|---|---|---|
| `negado` (score 80) | `Denied` | `404`: nenhum cartão |
| `basico` (score 350) | `Approved`, 1 × R$ 1.000 | 1 cartão `**** **** **** NNNN` |
| `premium` (score 820) | `Approved`, 2 × R$ 5.000 | 1 cartão; o 2º sai pelo `POST /api/v1/cartoes/<id>` |

Pontos para comentar:

- O cadastro só grava o cliente e o evento (outbox). A proposta e os cartões chegam pela mensageria, de forma assíncrona.
- O cartão expõe só os 4 últimos dígitos, e a proposta não expõe o score (LGPD).

### Segurança em 30 s

```bash
TOKEN_BASICO=$(curl -s -X POST http://localhost:5171/api/v1/auth/login -H 'Content-Type: application/json' \
  -d '{"email":"basico@lastro.dev","password":"demo-password-basico-123"}' | jq -r .accessToken)
curl -s -o /dev/null -w "%{http_code}\n" http://localhost:5172/api/v1/propostas/<idPremium>   # 401: sem token
curl -s -o /dev/null -w "%{http_code}\n" -H "Authorization: Bearer $TOKEN_BASICO" http://localhost:5172/api/v1/propostas/<idPremium>   # 404: token do basico no id do premium
```

Sem token, `401`. Com o token de outro cliente, `404`, sem revelar que o recurso existe (proteção contra IDOR).

## 2. Falha: MongoDB fora do ar

Em um terminal, acompanhe o cards:

```bash
docker compose logs -f cards | grep -E "R-RETRY|R-FAULT|Issued|already processed"
```

Em outro, derrube o Mongo e cadastre um cliente novo da faixa premium (renda 20.000, 40 anos). Use um CPF válido que ainda não esteja cadastrado:

```bash
docker compose stop mongodb
curl -s -X POST http://localhost:5171/api/v1/clientes -H 'Content-Type: application/json' \
  -d '{"name":"Cliente Falha","cpf":"<cpf válido>","email":"falha@lastro.dev","birthDate":"1986-01-01","monthlyIncome":20000,"password":"demo-password-falha-123"}'
```

Anote o `id` devolvido no `201`: ele serve para consultar os cartões depois do reprocessamento. Já faça o login desse cliente (só precisa do SQL Server, então funciona com o Mongo fora):

```bash
TOKEN_FALHA=$(curl -s -X POST http://localhost:5171/api/v1/auth/login -H 'Content-Type: application/json' \
  -d '{"email":"falha@lastro.dev","password":"demo-password-falha-123"}' | jq -r .accessToken)
```

O que aparece:

1. O cadastro responde `201`, e o proposals gera a proposta normalmente: a falha fica isolada no cards.
2. O log do cards mostra `R-RETRY` a cada tentativa: retry imediato e, depois, redelivery com atraso.
3. Esgotadas as tentativas (cerca de 1 a 2 minutos na demo; cada tentativa espera uns 3 s pelo timeout do Mongo), aparece um `R-FAULT`, e a mensagem vai para a fila `PropostaGerada_error`. Ela aparece no painel do RabbitMQ, em Queues.
4. Enquanto o Mongo está fora, `GET /api/v1/cartoes/<id>` (com `TOKEN_FALHA`) responde `500`, o que é esperado.

Frase para dizer ao vivo:

> Em produção, os intervalos são 1/5/15s de retry e 1/5/15min de redelivery, cerca de 21 minutos até a `_error`; na demo eles estão comprimidos.

## 3. Reprocessar pela UI do RabbitMQ

1. Religue o Mongo: `docker compose start mongodb`.
2. No painel: **Queues** → `PropostaGerada_error` → seção **Move messages** → destino `PropostaGerada` → **Move messages**.
3. O log do cards mostra `Issued first card for customer <id>`, e `GET /api/v1/cartoes/<id>` devolve o 1º cartão. Use o `TOKEN_FALHA` nessa consulta.

Pontos para comentar:

- O botão usa os plugins shovel, habilitados na imagem do RabbitMQ (`infra/rabbitmq`).
- O reprocessamento é idempotente: se a mensagem for movida duas vezes, o cards loga `already processed; ignoring` e não emite cartão de novo.

## 4. Pedido do 2º cartão pela UI

O `premium` tem direito a 2 cartões, mas a aprovação emite só o 1º. O 2º é pedido pelo cliente.

1. Abra http://localhost:5180 e entre com `premium@lastro.dev` (senha no [README](../README.md#-usuários-de-demonstração)).
2. O painel mostra o 1º cartão e, abaixo dele, um espaço tracejado com **+** e "Pedir outro cartão".
3. Clique nele: o texto muda para "Pedindo cartão…", o 2º cartão aparece e o espaço tracejado some, porque o cliente chegou ao máximo.
4. Entre com `basico@lastro.dev`: ele tem direito a 1 cartão, então o espaço tracejado não aparece.

Pela API, o mesmo pedido responde `201` na primeira vez e `409` quando o cliente já está no máximo:

```bash
TOKEN=$(curl -s -X POST http://localhost:5171/api/v1/auth/login -H 'Content-Type: application/json' \
  -d '{"email":"premium@lastro.dev","password":"demo-password-premium-123"}' | jq -r .accessToken)
ID=$(echo "$TOKEN" | jq -rR 'split(".")[1] | gsub("-";"+") | gsub("_";"/") | @base64d | fromjson.sub')
curl -s -H "Authorization: Bearer $TOKEN" http://localhost:5175/api/v1/cartoes/$ID | jq .remainingCards   # 1
curl -s -o /dev/null -w "%{http_code}\n" -X POST -H "Authorization: Bearer $TOKEN" http://localhost:5175/api/v1/cartoes/$ID   # 201
curl -s -o /dev/null -w "%{http_code}\n" -X POST -H "Authorization: Bearer $TOKEN" http://localhost:5175/api/v1/cartoes/$ID   # 409
```

O pedido só funciona uma vez por perfil. Para repetir a demo, suba de um volume novo (passo 0).

Pontos para comentar:

- Dois cliques ao mesmo tempo não geram 3 cartões: o Mongo só adiciona o cartão se `cards.length < maxCards`, numa única operação atômica (`$expr` + `$push`). Um teste com MongoDB real (Testcontainers) dispara 10 pedidos simultâneos e só 1 passa.
- O `POST` exige o token do dono, como os GETs: com o token de outro cliente, responde `404`.

## Pelo navegador (opcional)

Abra http://localhost:5180 e entre com `premium@lastro.dev`, `basico@lastro.dev` ou `negado@lastro.dev` (senhas no [README](../README.md#-usuários-de-demonstração)). O painel mostra os estados da proposta (em análise, aprovada, negada) e os cartões, e o botão de tema alterna entre claro e escuro.

## Depois da demo

Para voltar aos intervalos padrão sem apagar os dados: `docker compose up -d` (só com o `docker-compose.yml`).
