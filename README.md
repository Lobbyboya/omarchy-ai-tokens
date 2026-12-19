# AI Tokens — Omarchy Bar Plugin

A local-only Omarchy shell bar widget that tracks your AI token usage across **Claude Code**, **OpenAI Codex**, **Gemini / Antigravity (AGY)**, and any other provider discovered by Omarchy's agent usage cache or custom JSON sources.

![AI Tokens preview](preview.png)

## Features

- **12-Month Activity Heatmap:** 52-week GitHub/Codex-style grid with hover inspection for daily token totals.
- **KPI Strip:** Lifetime tokens, peak day, today's total, current streak, and longest streak.
- **Multi-Provider Tabs:** Switch between an aggregated **All** overview and individual providers (Claude, Codex, Gemini/AGY, Copilot, Cursor, OpenCode, Ollama, etc.).
- **Activity Insights & Rate Limits:** Total chats, prompts, active days, cache hit rate, output tokens, and active rate-limit meters when available.
- **Live Theme & Locale Support:** Automatically adapts to your Omarchy theme and language (`en`, `pt-BR`, with fallback to `en`).
- **100% Local & Read-Only:** Reads local caches/logs only; makes zero network requests.

## Installation

### Via Omarchy CLI / Plugin Manager

```bash
git clone https://github.com/Lobbyboya/omarchy-ai-tokens ~/.config/omarchy/plugins/io.github.lobbyboya.ai-tokens
omarchy bar put io.github.lobbyboya.ai-tokens --section right
```

Left-click the bar widget to open the dashboard; right-click to refresh immediately.

## Custom Providers (`sources.d`)

You can track any custom API or local LLM tool by dropping a `.json` file into `~/.config/omarchy/ai-tokens/sources.d/` (or `<plugin-dir>/sources.d/`):

```json
{
  "id": "my-api",
  "name": "My Custom AI",
  "daily": {
    "2026-12-19": 125000
  },
  "models": {
    "my-model": {
      "input": 100000,
      "output": 25000,
      "cacheRead": 0,
      "cacheCreate": 0
    }
  },
  "totalSessions": 5,
  "totalPrompts": 42
}
```

## Development & Validation

```bash
python3 -m unittest discover -s tests
omarchy plugin validate .
omarchy agent look plugin .
```

## License

MIT — see [LICENSE](LICENSE).
