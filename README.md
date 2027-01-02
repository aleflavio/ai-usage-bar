<p align="center">
  <img src="Resources/AppIcon.png" width="112" alt="AI Usage Bar icon" />
</p>

# AI Usage Bar

App nativo de barra de menus para macOS que acompanha em tempo real o uso de **Claude Code** e **Antigravity / Gemini** em um só lugar — feito em Swift/SwiftUI puro (`SwiftPM + build.sh`, sem projeto Xcode e sem dependências externas).

É uma ideia simples, mas que saiu da necessidade de ter um comparativo e relação performance X custo entre os dois modelos que tenho utilizado frequentemente, principal em tarefas similares.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black) ![SwiftPM](https://img.shields.io/badge/SwiftPM-zero%20deps-orange) ![License: MIT](https://img.shields.io/badge/license-MIT-blue)

## O que ele mostra
- **Na barra de menus:** `C X% · G Y%` (ou só o ícone, configurável no rodapé) com indicador visual que muda de cor conforme o maior uso (verde `< 70%`, âmbar `70–89%`, vermelho `≥ 90%`). Quando ativados e com quota disponível, entram também os provedores opcionais:
  - `C` — Claude Code
  - `G` — Antigravity / Gemini
  - `X` — Codex CLI (quando houver `rate_limits`)
  - `CP` — GitHub Copilot (quando houver quota não-ilimitada)
  - Llama / Ollama não aparece na barra de menus por ser local (sem percentual de quota); fica apenas no popover.
- **Claude Code:**
  - **Quota oficial (OAuth):** barras de **5 horas** e **semanal**, contagem regressiva até o reset e breakdown por superfície (`Claude Code`, `Chats`, `Cowork`, etc.).
  - **Fallback local automático:** se o OAuth não estiver disponível, estima o uso da janela de 5h por custo equivalente em USD a partir dos logs locais (com seletor de plano `Pro`, `Max 5x`, `Max 20x` ou `Custom`).
  - **Promoção Holiday 2026:** aplica automaticamente o multiplicador `2x` no modo de fallback entre **21/12/2026 11:00 PT** e **03/01/2027 16:00 PT** (`21:00 BRT`).
  - **Detalhes locais:** totais de Hoje, 7 dias, mensagens na janela de 5h, mini gráfico de 7 dias e top modelos.
- **Antigravity / Gemini:**
  - **Quota oficial:** barras de **5 horas** e **semanal** do Gemini (e modelos de terceiros via Antigravity quando houver uso) com contagem regressiva até o reset.
  - **Tokens locais:** contagem de tokens em 5h, hoje, 7 dias e top modelos.
- **Provedores opcionais** (ativáveis pelo menu `+` no topo do popover):
  - **Codex CLI (OpenAI):** lê logs locais em `~/.codex/sessions/**/*.jsonl` (tokens 5h/hoje/7d, contexto do modelo e `rate_limits` quando presentes).
  - **Llama (Ollama local):** consulta `http://127.0.0.1:11434` (`/api/tags`, `/api/ps` e `/metrics` Prometheus) sem quota de nuvem.
  - **GitHub Copilot:** consulta quota mensal via `gh api copilot_internal/user` (plano, *premium requests* e data de reset).

## Como os dados são lidos
| Fonte | O que é usado | Cache / Frequência |
|---|---|---|
| **Claude OAuth** | `GET https://api.anthropic.com/api/oauth/usage` usando o `accessToken` já salvo pelo Claude Code no Keychain (`Claude Code-credentials`) | 5 min (ou imediato no botão Atualizar) |
| **Claude logs locais** | Apenas `timestamp`, `model` e `usage` de `~/.claude/projects/**/*.jsonl` (deduplicados por `requestId` + `message.id`) | 30s / 1m / 5m (configurável) |
| **Antigravity quota** | `agy -p "/usage" --output-format json` | 5 min (ou imediato no botão Atualizar) |
| **Antigravity logs locais** | Apenas `created_at`, `model` e contadores de tokens de `~/.gemini/{antigravity-cli,antigravity,antigravity-ide}/brain/*/.system_generated/logs/transcript.jsonl` | 30s / 1m / 5m (configurável) |
| **Codex CLI (opcional)** | Apenas eventos `token_count` (`total_token_usage`, `model_context_window` e `rate_limits`) de `~/.codex/sessions/**/*.jsonl` | 30s / 1m / 5m (configurável) |
| **Llama / Ollama (opcional)** | `GET http://127.0.0.1:11434/api/tags`, `/api/ps` e `/metrics` (Prometheus) | 30s / 1m / 5m (configurável) |
| **GitHub Copilot (opcional)** | `gh api copilot_internal/user` (plano, *premium requests* e data de reset) | 5 min (ou imediato no botão Atualizar) |

## Privacidade e segurança
- O token OAuth do Claude é lido do Keychain **apenas em memória** para consultar o endpoint de uso; nunca é gravado em disco, cacheado em arquivo ou impresso em log.
- O app não lê `.env`, `oauth_creds.json`, `google_accounts.json`, `~/.codex/auth.json` nem o texto de prompts ou respostas.
- No Copilot, a autenticação é delegada ao CLI `gh` já configurado pelo usuário — o app não lê nem grava tokens do GitHub.
- Não envia telemetria nem usa servidores de terceiros.

## Requisitos
- **macOS 14 (Sonoma) ou superior**
- **Swift 5.10+** (Command Line Tools do Xcode)
- Para **Claude OAuth:** ter feito login no Claude Code no macOS (entrada `Claude Code-credentials` no Keychain). Sem isso, o app ainda funciona usando o modo local.
- Para **Antigravity / Gemini:** ter o CLI `agy` instalado e autenticado (procurado em `~/.local/bin/agy`, `/opt/homebrew/bin/agy` ou `/usr/local/bin/agy`).
- **Opcionais:**
  - **Codex CLI:** ter sessões em `~/.codex/sessions/**/*.jsonl`.
  - **Llama (Ollama):** daemon rodando em `http://127.0.0.1:11434`.
  - **GitHub Copilot:** CLI `gh` instalado e autenticado com acesso ao endpoint `copilot_internal/user`.

## Compilar, testar e instalar
```bash
git clone https://github.com/aleflavio/ai-usage-bar.git
cd ai-usage-bar

# Compilar e rodar selftest offline (usa pasta temporária)
./build.sh
./build/AIUsageBar.app/Contents/MacOS/AIUsageBar --selftest

# Instalar em ~/Applications e abrir
./build.sh --install
open ~/Applications/AIUsageBar.app
```

> Na primeira execução, o macOS pode pedir permissão para ler `Claude Code-credentials` no Keychain — basta clicar em **Permitir Sempre**.
> Se você não tiver uma identidade `"Apple Development"` configurada, o `build.sh` faz assinatura ad-hoc automaticamente (nesse caso o macOS pode voltar a pedir permissão do Keychain a cada rebuild).

## Restrições e limitações conhecidas
- **Só macOS:** usa `SwiftUI MenuBarExtra`, `AppKit` e `Keychain` (`/usr/bin/security`). Não é um widget de área de trabalho (WidgetKit), e sim um app de barra de menus (`LSUIElement = true`).
- **Endpoint não documentado da Anthropic:** a consulta `api.anthropic.com/api/oauth/usage` é o mesmo endpoint interno usado por clientes do Claude Code; se a Anthropic alterar o formato ou o header `anthropic-beta`, o app cai automaticamente no modo de estimativa local até ser atualizado.
- **Estimativa local é aproximada:** quando o OAuth não está disponível, os limites de custo USD (`Pro $18`, `Max 5x $35`, `Max 20x $140` por janela de 5h) são referências comunitárias (inspiradas no [Claude-Code-Usage-Monitor](https://github.com/Maciek-roboblog/Claude-Code-Usage-Monitor)) e podem divergir do percentual oficial da conta.
- **Preços de referência estáticos:** o cálculo de custo equivalente em USD usa tabelas aproximadas por família de modelo (`Opus`, `Sonnet`, `Haiku`).
- **Janela de leitura local:** para manter o consumo de CPU baixo, os parsers ignoram arquivos JSONL modificados há mais de 8 dias.
- **Apenas em português (BR):** a interface atualmente está em pt-BR.
- **Provedores opcionais:**
  - **Codex CLI** e **Llama (Ollama)** foram validados em uso real e funcionam conforme descrito. No Codex, `rate_limits` pode vir `null` dependendo da versão/plano (nesse caso aparecem só os tokens locais). No Ollama, não há quota de nuvem — o card exibe status do servidor, modelos em memória e métricas Prometheus quando disponíveis.
  - **GitHub Copilot** usa o endpoint interno não documentado `copilot_internal/user` via `gh api` (sujeito a mudanças, como o OAuth da Anthropic) e ainda não foi validado ao vivo neste repositório. Para testar manualmente:
    ```bash
    gh auth status
    gh api copilot_internal/user \
      -H "Editor-Version: vscode/1.99.0" \
      -H "Editor-Plugin-Version: copilot/1.250.0" \
      -H "User-Agent: GithubCopilot/1.250.0"
    ```

## Créditos e inspiração
- Inspirado no [Claude-Code-Usage-Monitor](https://github.com/Maciek-roboblog/Claude-Code-Usage-Monitor) para a lógica de blocos de 5h, deduplicação de streaming e limites de referência.

## Licença
Distribuído sob a licença [MIT](LICENSE).
