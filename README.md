# Sidekick

A personal AI assistant for Ray-Ban Meta (Gen 2) glasses: an iPhone app (Swift) that uses Meta's Wearables Device Access Toolkit, plus a Python backend that calls the Claude API. Claude Code builds it phase by phase from [SPEC.md](SPEC.md).

## Setup on a Windows PC (no Mac)

1. Put this folder at `C:\Users\<you>\glasses-sidekick`, open PowerShell in it, and run `powershell -ExecutionPolicy Bypass -File .\setup-windows.ps1`. It installs Python 3.12, Git, GitHub CLI, Tailscale, Apple's iTunes and iCloud, and Sideloadly; connects the folder to the GitHub repo; creates `.env` and `PRIVATE.md`; and adds Meta's Claude Code plugin.
2. Add your Anthropic API key to `.env`.
3. Fill in `PRIVATE.md`.
4. Start Claude Code here, run `/model fable`, press Shift+Tab until plan mode shows, then send: `Read SPEC.md and run Phase 0. Show me the plan first.`

iPhone builds run on GitHub Actions. Install each one with Sideloadly and a free Apple ID; free signing lasts 7 days.

Never commit `.env`, `PRIVATE.md`, `data/`, `logs/` or `builds/`.

## Credits

Several features were inspired by two open-source projects for the same glasses, both MIT licensed: [VisionClaude](https://github.com/mrdulasolutions/visionclaude) and its fork [RayBanClaude](https://github.com/diegohosilver/RayBanClaude). The ideas borrowed are cost-ordered routing, quick-mode chips, QR and barcode reading on the phone, phone actions by keyword rule, interrupt, a translator, a copy of key facts on the phone, and an optional direct mode. Only the ideas were used; no code was copied from either project.
