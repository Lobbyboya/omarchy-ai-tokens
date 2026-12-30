# AI Tokens — Omarchy Bar Plugin

A local-only Omarchy shell bar widget that tracks your AI token usage across **Claude Code**, **OpenAI Codex**, **Gemini / Antigravity (AGY)**, and any other provider discovered by Omarchy's agent usage cache or custom JSON sources.

![AI Tokens preview](preview.png)

## Features

- **12-Month Activity Heatmap:** 52-week GitHub/Codex-style grid with hover inspection for daily token totals.
- **KPI Strip:** Lifetime tokens, peak day, today's total, current streak, and longest streak.
- **Multi-Provider Tabs:** Switch between an aggregated **All** overview and individual providers (Claude, Codex, Gemini/AGY, Copilot, Cursor, OpenCode, Ollama, etc.).
- **Activity Insights & Rate Limits:** Total chats, prompts, active days, cache hit rate, output tokens, and active rate-limit meters when available.
- **Live Theme & Locale Support:** Automatically adapts to your Omarchy theme and language (`en`, `pt-BR`, with fallback to `en`).
- **Auto-Unification with Agent Priority:** If [`omarchy-agent-priority`](https://github.com/Lobbyboya/omarchy-agent-priority) (`io.github.lobbyboya.agent-priority`) is also installed and active on your bar, AI Tokens automatically hides its duplicate bar button and embeds its collapsible **Token Heatmap** directly inside the Agent Priority panel (shortcut `h`).
- **100% Local & Read-Only:** Reads local caches/logs only; makes zero network requests.

## Dependencies

- `python3` (standard library only, no third-party packages)
- Bash and GNU coreutils (`timeout`, `head`), included in Omarchy

## Refresh limits

Each refresh has a 5-second Python deadline and a 384 MiB address-space
ceiling. The collector checks at most 20,000 directory entries across scans,
reads up to 256 MiB of JSON/JSONL in total, and limits transcript lines to
2 MiB and SQLite results to 50,000 matching rows per query. Individual
JSON files over 32 MiB are skipped.

Both views keep the previous snapshot if the refresh exceeds its budget.
On a first failure there is no snapshot to display. The shared launcher
stops the pipeline after 7 seconds (1 second grace) and passes at most
2 MiB plus one overflow byte to Quickshell. Both views reject oversized data.

## Installation

### Via Omarchy CLI / Plugin Marketplace

```bash
omarchy plugin add https://github.com/Lobbyboya/omarchy-ai-tokens --enable
```

Left-click the bar widget to open the dashboard; right-click to refresh immediately.

### Removal

```bash
omarchy plugin remove io.github.lobbyboya.ai-tokens
```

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
