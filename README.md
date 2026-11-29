# EVE Online daily-gift claimer

Automatically claims the **Daily Login Campaigns** gift in EVE Online across one or
every account in your launcher — reliably, on any screen resolution or DPI scaling.

### ⬇️ Download

**[Download the latest release](https://github.com/pa0l0s/eve-daily-gift-claimer/releases/latest)**
— grab the `eve-daily-gift-claimer.zip` asset, unzip it anywhere, and follow
[Quick start](#quick-start).

---

## What it does

With **`-All`** it sweeps **every account in the launcher**; without it, just the
currently-selected one. For each account it:

1. launches the client (clicks **PLAY NOW**),
2. waits for character-select and the *Daily Login Campaigns* popup,
3. finds the `>> Claim <<` button by image match,
4. **TEST mode** (default): shows a "FOUND" box and does **not** click;
   **`-Real`**: claims the gift,
5. closes the client (title-bar X → *Quit Game* → *Yes*).

It is **portable**: accounts are detected by the generic per-account icon
(person-in-hexagon on every row), so adding/removing accounts or moving to another PC
needs no configuration. And it is **resolution-independent**: every click target is a
fraction of the live window rect, and templates are matched at a scale derived from the
window size — so it works at 1080p, 1440p, 4K, or under Windows display scaling.

> Not Auto Macro Recorder: AMR's built-in matcher won't match the small teal text
> buttons. This matches physical-resolution templates with **numpy** instead.

## Requirements

- **Windows** with the EVE launcher installed.
- Run in your **interactive desktop session, as Administrator** (so synthetic input
  reaches EVE).
- **Python** with **numpy** and **Pillow (PIL)**. Auto-detected from `PATH` or a per-user
  install; override with the `EVE_PYEXE` environment variable if needed.
- Edit `$LauncherExe` at the top of `src/Claim-DailyGifts.ps1` if your EVE launcher is
  not at `C:\EVE\eve-online.exe`.

## Quick start

1. Open the EVE launcher and select an account that still has today's gift **unclaimed**.
2. From the project folder, run a safe **TEST** (finds the button, clicks nothing):
   ```powershell
   .\src\Claim-DailyGifts.ps1
   ```
   You get a "Claim button FOUND" box — detection works. ✅
3. Claim for real:
   ```powershell
   .\src\Claim-DailyGifts.ps1 -Real
   ```
4. All accounts at once:
   ```powershell
   .\src\Claim-DailyGifts.ps1 -All          # TEST every account (no clicking)
   .\src\Claim-DailyGifts.ps1 -All -Real     # really claim every account
   ```

Full documentation: **[docs/CLAIM.md](docs/CLAIM.md)**.

## Safe real-claim

Clicking is done defensively. The Daily popup auto-closes after a few idle minutes, and a
stray click into character-select would log a character in — so the claim **never clicks a
stale position**: before every click it takes a fresh screenshot and re-finds the Claim
button (cursor moved off it first), clicking only if it is still there. If the button is
gone before any click, it clicks nothing. A single click doesn't always register
server-side, so it retries, verifying each time, up to 3 clicks.

## How it works

- DPI-aware **physical**-pixel screenshots (`SetThreadDpiAwarenessContext(-4)`).
- `tools/match.py` downsamples for speed, then does a row-vectorised sliding-window
  pixel-share match over several template scales, returning one or all matches.
- All click targets and search regions are fractions of the owning window's content rect
  (`GetClientRect` + `ClientToScreen`); templates are scaled by measured-size / reference-size.
- A small position cache (`state/positions.json`) remembers where each button was last
  found and looks there first on the next run.

## Safety

- Only ever closes a character-select window titled exactly `EVE` — never an in-game
  `EVE - <character>` window.
- TEST mode is the default; you must pass `-Real` to spend a claim.

## License

[MIT](LICENSE) © 2026 pa0l0s
