# Entenda o Lastro em 2 minutos

Este guia é para quem não é da área de tecnologia: o que o projeto faz, por que isso importa e como ver funcionando no seu computador.

## O que é

O Lastro é a simulação de um app de banco que decide, em segundos, se uma pessoa pode ter cartão de crédito. A pessoa preenche um cadastro, o sistema calcula uma nota de crédito (o score) e, se a nota for boa, um cartão aparece na tela.

Por trás disso há três "balcões" independentes, como num banco de verdade:

1. **Cadastro**, que confere os dados e guarda o cliente.
2. **Análise de crédito**, que calcula a nota e decide quanto de limite liberar.
3. **Cartões**, que emite o cartão quando a análise aprova.

Os balcões não se falam diretamente. Cada um deixa um recado numa "caixa de correio" (o RabbitMQ), e o próximo pega o recado quando estiver pronto.

## Por que isso importa

- **Nada se perde:** se um balcão cair no meio do caminho, o recado espera na caixa e é processado quando ele voltar. Ninguém fica com o cadastro feito e sem resposta.
- **Nada se repete:** se um recado chegar duas vezes, o sistema percebe, e ninguém ganha dois cartões por engano.
- **Erro não some:** um recado que não deu para processar vai para uma "caixa de pendências" (a dead-letter queue), onde alguém pode olhar e reenviar com um clique.
- **Dados protegidos:** CPF e número do cartão aparecem mascarados (`***.***.***-12`, `•••• 1234`), e cada pessoa só vê os próprios dados.
- **Dinheiro sem arredondamento a favor:** a nota é sempre arredondada para baixo, então ninguém ganha crédito por causa de centavos.

## Como rodar no seu computador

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

## Se algo der errado

- **"docker: command not found"**: o Docker Desktop não está instalado ou não está aberto.
- **A página não abre**: rode `docker compose ps` e confira se os serviços aparecem como `running` ou `healthy`. Os dois "migrators" aparecem como `Exited (0)`, e isso é normal: eles só preparam o banco e terminam.
- **"Chaves JWT não encontradas"**: faltou o passo `./scripts/dev-keys.sh`.

## Quer ir mais fundo?

- [README](../README.md): visão técnica e como usar a API.
- [ARCHITECTURE.md](../ARCHITECTURE.md): como as peças se encaixam.
- [Fluxograma](fluxograma.png): o caminho de um cadastro até o cartão, num desenho.
