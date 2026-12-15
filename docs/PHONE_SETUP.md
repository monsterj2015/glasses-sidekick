# Connecting the iPhone app to the backend

The phone talks to the backend on your PC over Tailscale only. The backend listens on
`127.0.0.1`; `tailscale serve` puts an HTTPS address in front of it that only devices on your
tailnet can open. Nothing is exposed to the internet (that would be `tailscale funnel`, which
this project never uses).

## One-time setup

1. Tailscale is installed and signed in to the same account on the PC and the iPhone.
2. In the Tailscale admin console (https://login.tailscale.com/admin/dns), turn on **MagicDNS**
   and **HTTPS Certificates**.
3. Check `.env` has a long random `SIDEKICK_BEARER_TOKEN`. To make one:

   ```powershell
   .venv\Scripts\python -c "import secrets; print(secrets.token_urlsafe(24))"
   ```

## Each time you use it

Two PowerShell windows on the PC, from the repo root:

```powershell
# Window 1: the backend
.venv\Scripts\python -m sidekick serve

# Window 2: HTTPS on the tailnet, forwarded to the backend
tailscale serve --bg 8787
tailscale serve status
```

`tailscale serve status` prints the address, which looks like
`https://<pc-name>.<tailnet-name>.ts.net`. If `tailscale` isn't recognized, open a new
PowerShell window or use `& "$env:ProgramFiles\Tailscale\tailscale.exe"`.

To stop sharing: `tailscale serve reset`.

## In the app

On first launch Sidekick asks for:

- **Backend address:** the `https://...ts.net` address from `tailscale serve status`.
- **Bearer token:** the `SIDEKICK_BEARER_TOKEN` value from `.env`.

Tap **Save and test**. "Connected." means the phone reached the backend and the token matched.
Both values are stored in the iPhone's Keychain and can be changed under **Settings**.

## Watching the app from the PC

```powershell
.venv\Scripts\python -m sidekick logs --follow
```

This prints what the app reports: every command, DAT state change and error.

## If it doesn't connect

- "Can't reach the backend": check Tailscale is connected on the phone, both PowerShell windows
  are still running, and the address starts with `https://`.
- "The backend rejected the token": the token in the app doesn't match `.env`. Restart
  `serve` after editing `.env`.
- Open the address plus `/v1/status` in Safari on the phone. A page saying
  `Bad or missing bearer token` means the network path works and only the token is wrong.
