# AGENTS.md — ai-usage-bar

Siga primeiro as regras globais em `~/Documents/aiOS/AGENTS.md`.

## Notas do projeto
- App nativo macOS de barra de menus (`SwiftPM + build.sh`, sem projeto Xcode).
- Somente leitura local: lê metadados numéricos de `~/.claude/projects/**/*.jsonl`, `~/.gemini/*/brain/*/.system_generated/logs/transcript.jsonl` e a saída JSON de `agy -p "/usage" --output-format json`.
- Nunca leia nem grave `.env`, `oauth_creds.json`, `google_accounts.json` ou conteúdo de prompts/respostas.
- Verificação: `./build.sh` e `build/AIUsageBar.app/Contents/MacOS/AIUsageBar --selftest`.
