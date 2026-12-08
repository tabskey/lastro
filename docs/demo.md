# Roteiro de demonstração

Cerca de 10 minutos: o fluxo feliz com os 3 perfis de seed, uma falha no MongoDB com retry até a fila `_error` e o reprocessamento pela UI do RabbitMQ.

## 0. Preparar (antes da apresentação)

Na raiz do repositório `lastro`:

```bash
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

Para cada id, consulte a proposta e os cartões:

```bash
curl -s http://localhost:5172/api/v1/propostas/<id>
curl -s http://localhost:5175/api/v1/cartoes/<id>
```

| Perfil | Proposta | Cartões |
|---|---|---|
| `negado` (score 80) | `Denied` | `404`: nenhum cartão |
| `basico` (score 350) | `Approved`, 1 × R$ 1.000 | 1 cartão `**** **** **** NNNN` |
| `premium` (score 820) | `Approved`, 2 × R$ 5.000 | 2 cartões, emitidos de uma vez |

Pontos para comentar:

- O cadastro só grava o cliente e o evento (outbox). A proposta e os cartões chegam pela mensageria, de forma assíncrona.
- O cartão expõe só os 4 últimos dígitos, e a proposta não expõe o score (LGPD).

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

O que aparece:

1. O cadastro responde `201`, e o proposals gera a proposta normalmente: a falha fica isolada no cards.
2. O log do cards mostra `R-RETRY` a cada tentativa: retry imediato e, depois, redelivery com atraso.
3. Esgotadas as tentativas (cerca de 1 a 2 minutos na demo; cada tentativa espera uns 3 s pelo timeout do Mongo), aparece um `R-FAULT`, e a mensagem vai para a fila `PropostaGerada_error`. Ela aparece no painel do RabbitMQ, em Queues.
4. Enquanto o Mongo está fora, `GET /api/v1/cartoes/<id>` responde `500`, o que é esperado.

Frase para dizer ao vivo:

> Em produção, os intervalos são 1/5/15s de retry e 1/5/15min de redelivery, cerca de 21 minutos até a `_error`; na demo eles estão comprimidos.

## 3. Reprocessar pela UI do RabbitMQ

1. Religue o Mongo: `docker compose start mongodb`.
2. No painel: **Queues** → `PropostaGerada_error` → seção **Move messages** → destino `PropostaGerada` → **Move messages**.
3. O log do cards mostra `Issued 2 cards for customer <id>`, e `GET /api/v1/cartoes/<id>` devolve os 2 cartões.

Pontos para comentar:

- O botão usa os plugins shovel, habilitados na imagem do RabbitMQ (`infra/rabbitmq`).
- O reprocessamento é idempotente: se a mensagem for movida duas vezes, o cards loga `already processed; ignoring` e não emite cartão de novo.

## Depois da demo

Para voltar aos intervalos padrão sem apagar os dados: `docker compose up -d` (só com o `docker-compose.yml`).
