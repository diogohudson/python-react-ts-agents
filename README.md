# python-react-ts-agents

Two Claude Code subagents, each with a deep knowledge base:

- **Marcus Oliveira** (`djg-30yr`) — Python / Django / PostgreSQL backend
- **José Bezerra** (`jbe-30yr`) — React / TypeScript / Vite frontend

Once installed, Claude Code routes all Python work to Marcus and all React/TypeScript work to José automatically.

## Install

```sh
git clone https://github.com/diogohudson/python-react-ts-agents
cd python-react-ts-agents && ./install.sh
```

Restart your Claude Code session. That's it.

## What `install.sh` does

- Copies both agents and their knowledge bases into `~/.claude/agents/`.
- Adds global routing rules to `~/.claude/CLAUDE.md` (idempotent, between managed markers; the file is backed up to `CLAUDE.md.bak` first).

Re-run it any time to update.

## Other CLIs

Built for Claude Code. Codex, ChatGPT, and other CLIs have no subagent mechanism — paste `agents/djg-30yr.md` or `agents/jbe-30yr.md` in as context manually. No automatic routing.

## Uninstall

Delete the block between the `python-react-ts-agents` markers in `~/.claude/CLAUDE.md`, then remove the four `*-30yr*` paths from `~/.claude/agents/`.

## License

MIT
