# Lastro — design system

Lastro é o app de concessão de crédito do case Paraná Banco: o cliente se cadastra, recebe uma proposta e, se aprovado, vê seus cartões. Em finanças, lastro é o que garante o valor. A marca quer passar isso: **sólida, clara e sem enrolação**. É um banco que explica o que está acontecendo com o seu pedido.

> Primeira versão, pequena: só tokens e regras, sem componentes nem logo. O nome é escrito em texto (Manrope 700) até existir uma marca desenhada.

## Voz e conteúdo

- **Português do Brasil**, tratando por **você**. Frases curtas, verbo primeiro nos botões: "Criar conta", "Pedir outro cartão".
- **Diga o estado e o próximo passo.** "Sua proposta está em análise. Isso leva alguns segundos." é melhor que "Processando...".
- **Negativa com respeito.** "Não conseguimos aprovar seu crédito agora." Nunca "Reprovado".
- **Valores sempre formatados:** `R$ 5.000,00` (`Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' })`). CPF mascarado como `***.***.***-12` e cartão como `•••• 1234`.
- **Não use:** emoji, exclamação, jargão ("score" aparece só no detalhe, nunca como título), caixa alta em frases.

## Fundamentos visuais

- **Cor:** a interface é neutra (`surface`, `surface-raised`, `ink`). A cor serve para dizer alguma coisa:
  - **`brand`** marca a ação principal e a identidade (o cartão).
  - **`gold`** é o ouro do lastro: chip do cartão, destaques e o estado "em análise".
  - **`success`** e **`danger`** só aparecem em estados (aprovado, negado, erro), e sempre com um rótulo junto.
- **Um primário por tela:** um botão `brand` por vista, para a ação que a tela existe para fazer.
- **Bordas, não sombras:** cards usam `surface-raised` + contorno `line` de 1px. A única sombra do sistema é a do cartão de crédito, que é um "objeto".
- **Tipografia:** Manrope em tudo. IBM Plex Mono **só** para números que se leem dígito a dígito (cartão, CPF). Os valores em reais ficam em Manrope, com `font-variant-numeric: tabular-nums`.
- **Espaço:** escala de 8 (`space-2` a `space-8`). Cards usam `space-6` de padding, e as seções ficam separadas por `space-8`.
- **Cantos:**
  - `radius-md` em controles e cards;
  - `radius-lg` só no cartão e em modais;
  - `radius-sm` em badges.

## Temas: claro e escuro

- Todo token de cor tem valor nos dois temas. **Nunca use cor fixa** (`#fff`, `text-white`, `bg-black`), sempre o token.
- O tema segue `prefers-color-scheme` por padrão. O toggle grava a escolha e aplica a classe `dark` no `<html>`.
- `on-brand` **inverte** no escuro (texto escuro sobre o petróleo claro). Por isso o texto sobre `brand` é sempre `on-brand`.

## Estados da proposta

| Estado | Cor | Texto |
|---|---|---|
| Em análise | `gold` (ícone/indicador) + texto `ink` | "Estamos analisando seu pedido." |
| Aprovada | `success` | "Crédito aprovado" + limite e quantidade de cartões |
| Negada | `danger` | "Não conseguimos aprovar seu crédito agora." |

## O cartão (HUD)

- **Proporção** de cartão real, 85,6 × 54 mm (≈ 1.586:1). Largura máxima de 360px, e 100% no mobile.
- **Face** em `brand`, com o texto em `on-brand`.
- **Chip** em `gold`, com `radius-sm`.
- **Cantos e respiro:** `radius-lg`, padding `space-6`.
- **Conteúdo:**
  - número `•••• 1234` em `card-number` (mono);
  - nome impresso em `caption`, em caixa alta, que é a única exceção à regra;
  - validade;
  - limite em `subtitle`.
- **Sem gradiente.** Uma sombra suave (`0 8px 24px rgb(0 0 0 / .18)`) é o único relevo.

## Acessibilidade

- O contraste de texto é de 4.5:1 ou mais em todos os pares documentados nos tokens. `gold` sobre o fundo claro passa só 3:1: use em texto de 24px ou mais, em ícones ou em formas.
- `line` é decorativo. **Bordas de input usam `ink-muted`** (3:1 ou mais).
- **Foco visível:** anel de 2px em `brand` com 2px de offset, em todo elemento interativo.
- Estados nunca dependem só de cor: sempre há um rótulo ou ícone.
- Área de toque mínima de 44px no mobile.

## Usando com Tailwind (lastro-web)

Os tokens viram variáveis CSS, e o Tailwind referencia essas variáveis. Assim o tema escuro só troca as variáveis.

```css
/* src/styles/tokens.css */
:root {
  --surface:#F6F4EF; --surface-raised:#FFFFFF; --line:#DDD8CD;
  --ink:#16201F; --ink-muted:#56625F;
  --brand:#0E4A47; --on-brand:#FFFFFF; --gold:#B07F24;
  --success:#1E7347; --danger:#B3261E;
}
.dark {
  --surface:#0D1413; --surface-raised:#16201E; --line:#2B3734;
  --ink:#EDF1EF; --ink-muted:#A2ADAA;
  --brand:#5DB0A6; --on-brand:#0D1413; --gold:#D8AC57;
  --success:#5BC08C; --danger:#F2857D;
}
```

```js
// tailwind.config: darkMode: 'class'
colors: {
  surface: 'var(--surface)', 'surface-raised': 'var(--surface-raised)', line: 'var(--line)',
  ink: 'var(--ink)', 'ink-muted': 'var(--ink-muted)',
  brand: 'var(--brand)', 'on-brand': 'var(--on-brand)', gold: 'var(--gold)',
  success: 'var(--success)', danger: 'var(--danger)',
},
borderRadius: { sm: '6px', md: '10px', lg: '16px' },
fontFamily: { sans: ['Manrope', 'system-ui', 'sans-serif'], mono: ['IBM Plex Mono', 'ui-monospace', 'monospace'] },
```

As fontes vêm do Google Fonts: Manrope 400/500/600/700 e IBM Plex Mono 500.

**Regra para agentes:** use só as classes geradas desses tokens (`bg-surface-raised`, `text-ink-muted`, `rounded-lg`). Nada de cores da paleta padrão do Tailwind (`blue-500`, `gray-100`) nem de valores arbitrários (`bg-[#123]`).
