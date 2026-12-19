# The Brain MCP server

Lets Claude Code and the Claude desktop app **on this PC** read what Sidekick has saved: notes, reminders and promises, recent captures, receipts and where things are.

- **Stdio only.** The program that wants it starts `python -m sidekick mcp` as its own child process and talks to it over stdin and stdout. It opens no port and no socket, so nothing on the network, and nothing on the internet, can reach it.
- **Read-only.** It opens the database file read-only, as it is, and switches the connection to query-only as well. No tool can add, change or delete anything, and starting it makes no file or folder and runs no migration. If there is no database yet, it refuses to start: run the backend once (`python -m sidekick serve`) first. A database from an older version is read as it stands; a tool that needs something newer says it failed until the backend has run.
- **Words only.** No photo and no photo path is ever returned, only whether a capture has one. Audio is never stored anywhere, so there is none to return.
- **Off by default**, and it needs the token.

## The two environment variables

| Variable | What it does |
| --- | --- |
| `SIDEKICK_MCP=1` | The switch. Without it the server refuses to start. It may be in `.env` or come from the program that starts the server. |
| `SIDEKICK_MCP_TOKEN` | Must equal `SIDEKICK_BEARER_TOKEN` from `.env`. It has to come from the program that starts the server: a copy in `.env` does not count. |

If either is missing, the token is wrong or there is no database yet, the server exits with code 2 and one line saying why. The token is never printed or logged.

## Claude Code

In PowerShell (use your own repo path and token):

```powershell
claude mcp add sidekick-brain --env SIDEKICK_MCP=1 --env SIDEKICK_MCP_TOKEN=<your token> -- C:\path\to\glasses-sidekick\.venv\Scripts\python -m sidekick mcp
```

Check it with `claude mcp list`. Remove it with `claude mcp remove sidekick-brain`.

Two things to know, because this repo is public:

- **Keep the default (local) scope. Never add `--scope project`.** Project scope writes the server, token included, to `.mcp.json` in the repo folder. That file is in `.gitignore` as a backstop, but the token does not belong there at all.
- **The command, token included, lands in PowerShell's history** (`(Get-PSReadLineOption).HistorySavePath`). Delete that line from the history file afterwards, or start the line with a space if your PSReadLine is set to skip such lines.

## The Claude desktop app

In `claude_desktop_config.json` (Settings, Developer, Edit Config), then restart the app:

```json
{
  "mcpServers": {
    "sidekick-brain": {
      "command": "C:\\path\\to\\glasses-sidekick\\.venv\\Scripts\\python.exe",
      "args": ["-m", "sidekick", "mcp"],
      "env": {
        "SIDEKICK_MCP": "1",
        "SIDEKICK_MCP_TOKEN": "<your token>"
      }
    }
  }
}
```

Both configuration files hold the token in plain text, so keep them on this PC and out of any repo.

## Tools

| Tool | Arguments | Returns |
| --- | --- | --- |
| `search_notes` | `query`, `limit` (10, at most 50) | Saved things whose words match, newest first: time, mode, what was said, the text. |
| `list_reminders` | `include_done` (false), `limit` (50, at most 200) | Open reminders, soonest due first: asked for, found by the nightly review, and promises (with who). |
| `recent_captures` | `days` (7, at most 90), `limit` (20, at most 100) | What was saved or asked lately, newest first. |
| `spending_summary` | `days` (30, at most 366) | Receipts in the period: the total, and totals by category and by merchant. |
| `where_is` | `item` | The last place you told Sidekick a thing is ("remember my keys are here"), and when. Not things the camera only saw in passing. |

Numbers outside their range are brought into it, and a search query is cut at 200 characters. Anything else that does not fit comes back as an error the model can read.
