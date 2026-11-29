# EVE Online daily-gift claimer

Automatically claims the **Daily Login Campaigns** gift in EVE Online across one or
every account in your launcher — reliably, on any screen resolution or DPI scaling.

### ⬇️ Download

**[Download the latest release](https://github.com/pa0l0s/eve-daily-gift-claimer/releases/latest)**
— grab the `eve-daily-gift-claimer.zip` asset and unzip it anywhere.

### ▶️ Easiest way to run

1. Open the EVE launcher (where your accounts are listed).
2. **Double-click `eve-daily-gift-claimer.exe`** in the unzipped folder and approve the
   Administrator (UAC) prompt.

That's it — it sweeps **every account** and **claims today's gift for real**, then you
press Enter to close. Want a dry run first? Open a terminal in the folder and run
`eve-daily-gift-claimer.exe -Test` (finds the button, clicks nothing).

> One-time prerequisite: **Python** with **numpy** and **Pillow** installed (the matching
> engine). See [Requirements](#requirements).

---

## What it does

By default it sweeps **every account in the launcher**. For each account it:

1. launches the client (clicks **PLAY NOW**),
2. waits for character-select and the *Daily Login Campaigns* popup,
3. finds the `>> Claim <<` button by image match,
4. **claims the gift** (default) — or, with **`-Test`**, just shows a "FOUND" box and
   clicks nothing,
5. closes the client (title-bar X → *Quit Game* → *Yes*).

It is **portable**: accounts are detected by the per-account subscription badge (the
Omega/Alpha hexagon on every row), which every launcher build shows, so adding/removing
accounts or moving to another PC needs no configuration. And it is **resolution-independent**: every click target is a
fraction of the live window rect, and templates are matched at a scale derived from the
window size — so it works at 1080p, 1440p, 4K, or under Windows display scaling.

> Not Auto Macro Recorder: AMR's built-in matcher won't match the small teal text
> buttons. This matches physical-resolution templates with **numpy** instead.

## Requirements

- **Windows** with the EVE launcher installed.
- Runs **as Administrator** (the `.exe` requests this automatically via UAC) so synthetic
  input reaches EVE.
- **Python** with **numpy** and **Pillow (PIL)**. Auto-detected from `PATH` or a per-user
  install; override with the `EVE_PYEXE` environment variable if needed.
  - Install Python from python.org, then: `pip install numpy pillow`
- Edit `$LauncherExe` at the top of `src\Claim-DailyGifts.ps1` if your EVE launcher is
  not at `C:\EVE\eve-online.exe` (only needed if you rebuild; the `.exe` reads it too).

## Usage

The `.exe` and the PowerShell script take the same switches. **Defaults = claim for real,
all accounts.**

| Command | What it does |
|---------|--------------|
| `eve-daily-gift-claimer.exe` | **Claim for real, every account** (default) |
| `eve-daily-gift-claimer.exe -Test` | Dry run — find the button, click nothing, every account |
| `eve-daily-gift-claimer.exe -SelectedOnly` | Claim only the currently-selected account |
| `eve-daily-gift-claimer.exe -Test -SelectedOnly` | Dry run on just the selected account |

Prefer PowerShell? Same flags:

```powershell
.\src\Claim-DailyGifts.ps1            # claim for real, every account (default)
.\src\Claim-DailyGifts.ps1 -Test      # dry run, every account
.\src\Claim-DailyGifts.ps1 -SelectedOnly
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
- Pass `-Test` for a dry run that spends no claim.

## Build the .exe yourself

```powershell
Install-Module ps2exe -Scope CurrentUser
Invoke-ps2exe -inputFile src\Claim-DailyGifts.ps1 -outputFile eve-daily-gift-claimer.exe `
  -title 'EVE daily-gift claimer' -version '1.1.0.0' -requireAdmin -STA
```

Keep the `.exe` next to the `templates\` and `tools\` folders (it finds them automatically).

## License

[MIT](LICENSE) © 2026 pa0l0s
