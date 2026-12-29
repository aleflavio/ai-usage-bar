# AI Usage Bar

App nativo de barra de menus para macOS (`SwiftPM + build.sh`, sem projeto Xcode) que mostra o uso do **Claude Code** e do **Antigravity / Gemini** usando somente leitura local.

## O que ele lê
- **Claude Code** *(quota oficial OAuth + detalhes locais)*:
  - Quota oficial de **5 horas** e **semanal** via `https://api.anthropic.com/api/oauth/usage`, lendo o `accessToken` existente do Keychain (`Claude Code-credentials`) **apenas em memória** (nunca salvo em disco nem logado), com cache de 5 minutos.
  - Se o OAuth estiver indisponível, faz fallback automático para estimativa local por custo USD usando `~/.claude/projects/**/*.jsonl` (com ajuste automático `2x` da promoção Holiday 2026 até 03/01/2027 21h BRT).
  - Detalhes locais: Hoje, 7 dias, mensagens 5h, gráfico 7d e top modelos (deduplicados por `requestId` + `message.id`).
- **Antigravity / Gemini** *(quota oficial + tokens locais)*:
  - Quota oficial de 5h e semanal via `agy -p "/usage" --output-format json` (com cache de 5 minutos entre consultas automáticas).
  - Contagem local de tokens em `~/.gemini/{antigravity-cli,antigravity,antigravity-ide}/brain/*/.system_generated/logs/transcript.jsonl`.

Nenhum arquivo de credencial (`.env`, `oauth_creds.json`, `google_accounts.json`) nem o texto de prompts/respostas é lido ou armazenado.

## Compilar e verificar
```bash
chmod +x build.sh
./build.sh
./build/AIUsageBar.app/Contents/MacOS/AIUsageBar --selftest
```

## Instalar e abrir
```bash
./build.sh --install
open ~/Applications/AIUsageBar.app
```

> Nota: o limite da janela de 5h do Claude Code é configurável no próprio popover (`Pro`, `Max 5x`, `Max 20x` ou `Custom`), pois o valor exato varia conforme o plano e não é exposto nos arquivos JSONL locais.
