# SLAPP - notes for Claude

Shepley lighting apps for TV, film and live music work. The owner is a lighting
tech with basic-to-mid web dev experience. Explain things briefly and keep it
conversational.

| Folder | What | Status |
| --- | --- | --- |
| `TitanDeck/` | Native SwiftUI iPad / iPhone app: works an Avolites Titan PC (deck keys, RDP view) and grandMA3 / grandMA2 consoles | **Active**. Read `TitanDeck/CLAUDE.md` before working on it. |
| `TitanDeckHost/` | Windows companion for the Titan PC (.NET 8 service + tray app): keeps Remote Desktop / RDP Wrapper working, pairs with TitanDeck, files both ways | **Active**. Read `TitanDeckHost/CLAUDE.md` before working on it. |
| `TitanDeckPi/` | TitanDeck's deck keys on the lighting cart's touchscreen: a Node service on a Raspberry Pi, no npm packages | **Active**. Read `TitanDeckPi/CLAUDE.md` before working on it. |
| `lighting-companion/` | Offline React/Vite PWA: fixture library, stops/photometry/power tools, showfile macro, plot tagging | **Sidelined**. Don't change it unless asked. It will be rebuilt into TitanDeck later. |

## Repo-wide rules

- Regular hyphens only, never em dashes.
- Work on a branch, never commit straight to `main`.
- `.github/workflows/titandeck.yml` builds/tests TitanDeck on macOS runners and
  uploads `main` builds to TestFlight. `.github/workflows/host.yml` tests
  TitanDeck Host and builds its Windows installer, released as `host-v<version>`
  from `main`. `.github/workflows/pi.yml` tests TitanDeckPi. `.github/workflows/deploy.yml` deploys the
  lighting companion to GitHub Pages from `main`.
- No secrets in git.
