# EVE daily-gift claimer (`src/Claim-DailyGifts.ps1`)

> ⬇️ **[Download the latest release](https://github.com/pa0l0s/eve-daily-gift-claimer/releases/latest)** — unzip and run. See [README](../README.md) for a quick start.


Reliable, standalone claimer. **Not** Auto Macro Recorder — AMR's built-in image
matcher wouldn't match the small teal-text buttons. This matches physical-resolution
templates with **numpy** (85–100% live) and clicks precisely. It's what actually
claimed all 5 accounts on 2026-11-27.

## What it does
**By default it sweeps every account in the launcher and claims for real.** For each
account it:
1. launches the client (PLAY NOW),
2. waits for character-select + the Daily Login Campaigns popup,
3. finds the `>> Claim <<` button by image match,
4. **claims the gift** (default) — or, with **`-Test`**, pops a "FOUND" box and does
   **not** click,
5. closes the client (title-bar X → Quit Game → Yes), only ever closing a
   char-select `EVE` window — never an in-game `EVE - <char>` (protects other bots).

## Requirements
- Run in your **interactive desktop session, as Administrator** (so input reaches EVE).
  The `.exe` requests Administrator automatically via UAC.
- Python with numpy + PIL. Auto-detected from `PATH` / a per-user install; override with
  the `EVE_PYEXE` environment variable. (`pip install numpy pillow`.)
- `templates\daily_claim.png`, `templates\quit_yes.png`, `templates\play_now.png`,
  `templates\account_icon.png`, `tools\match.py` (all ship in the release).

## Easiest: the .exe
Open the EVE launcher, then **double-click `eve-daily-gift-claimer.exe`** and approve UAC.
It claims today's gift on **every** account, then waits for Enter. For a dry run, run it
from a terminal as `eve-daily-gift-claimer.exe -Test`.

## Dry run first (no clicking)
```powershell
.\src\Claim-DailyGifts.ps1 -Test
```
It launches each account's client, finds the Claim button, and shows a message box:
**"Daily Login CLAIM button FOUND at (x,y)… TEST MODE — it was NOT clicked."**
That message = detection works. ✅ (Already-claimed accounts report "Claim NOT found".)

## Claim for real (default)
```powershell
.\src\Claim-DailyGifts.ps1                 # every account
.\src\Claim-DailyGifts.ps1 -SelectedOnly   # just the selected account
```

## Options
| Param | Meaning |
|-------|---------|
| *(none)* | **Claim for real, every account** (default) |
| `-Test`  | dry run — find Claim, show "FOUND", **don't** click |
| `-SelectedOnly` | only the currently-selected account (default: all accounts) |
| `-NoLaunch` | don't start the launcher (assume it's already open) |
| `-ClientTimeoutSec <n>` | max wait for the popup (default 180) |
| `-PopupSeconds <n>` | how long the dry-run "FOUND" box stays (default 10, auto-closes) |

> `-Real` and `-All` are still accepted (they're the defaults now): `-Real` forces a real
> claim even alongside `-Test`.

## Resolution independence (any screen size / DPI)
There are **no absolute screen coordinates**. Every click target and search region is a
**fraction of the owning window's content rect** (`GetClientRect` + `ClientToScreen`),
turned into pixels at runtime — the launcher for PLAY NOW + account icons, the client for
Claim + Quit "Yes". And templates are matched at a **scale factor** = measured-size /
reference-size (`match.py --tplscales`, which resizes the template ±15% around that
ratio), so the same images match whether the UI is rendered at 1080p, 1440p, 4K, or under
DPI scaling. Reference sizes (where templates were authored): launcher content 1556×883,
client 1920×1080 — set at the top of the script (`$LauncherRefW/H`, `$ClientRefW/H`).

So moving/resizing the launcher, a different monitor resolution, or Windows display
scaling are all handled automatically. (Proven: on a synthetic 1.25× launcher, all 5
icons still matched at the right spots.)

## Safe real-claim (the default)
Clicking Claim is done **defensively**, because the Daily popup auto-closes after a few
minutes idle and a stray click into the character-select screen would **log a character in**.
So the claim never clicks a stale position:
- Up to **3 rounds**. Each round: focus the client → move the cursor **off** the button (so a
  hover tooltip can't hide it) → take a **fresh screenshot** → re-find the Claim button.
- It clicks **only if the button is still there**, at the **freshly-found** spot.
- Button gone **after** a click → **claimed**. Button gone **before** any click → the popup
  auto-closed, so it **clicks nothing** (no character gets logged in).

A single firm-click doesn't always register server-side, so the verified retry is what makes
it reliable. A successful claim turns `>> Claim <<` into a reward-reveal + **Close** button and
advances "Today's Gift" to the next day. (Validated live 2026-11-29: one account, click 1
didn't take, click 2 claimed, no stray login.)

## Position memory & reliability
- **Position cache** (`state/positions.json`): each button's last-found spot is saved as a
  fraction of its window's content rect. Next run, a tiny box at that spot is searched
  **first** (fast and accurate — it can't match the wrong thing), full-region only on a
  miss. PLAY NOW additionally **always** clicks the known spot even if the match is weak,
  so a moved launcher or a low score never stops it. Delete the file to reset to defaults.
- **Client is brought to the foreground** before each Claim screenshot — otherwise a client
  that launches *behind* the launcher would be hidden and the Claim button missed.
- **Settle delay** after switching account (`$SwitchSettleMs`, default 2500 ms) so the
  launcher finishes reflowing before PLAY NOW is clicked.
- Slow client launches get up to `$ClientTimeoutSec` (default 180 s) before giving up.

## How it works / tuning
- DPI-aware **physical**-pixel screenshots (`SetThreadDpiAwarenessContext(-4)`).
- `tools/match.py` downsamples for speed, then does a row-vectorised sliding-window
  pixel-share match, optionally over several template scales (`--tplscales`) and returning
  all matches (`--all`). Prints `RESULT found=.. score=.. cx=.. cy=..`.
- Tunables at the top of the script: the fractional regions `$PlayNowFrac`, `$ClaimFrac`,
  `$YesFrac`, `$BadgeFrac`; reference sizes; templates. Claim threshold 0.80 (live
  Claim ≈0.93, no-Claim ≈0.68); Yes 0.72; PLAY NOW 0.70; account badge 0.76 (tol 24).

## Multi-account selection (portable — no per-account config)
Every account is found by matching its **subscription badge** — the Omega/Alpha hexagon
shown on every account row (`templates/omega.png`, `templates/alpha.png`). Every row has
exactly one, so the combined match count = number of accounts, in stable top-to-bottom
order. This is used instead of the old person-in-hexagon icon, which some launcher builds
don't render (e.g. ones that show account login names as text). It means:
- **Add or remove an account** → the sweep adapts automatically (no new images).
- **Runs on any PC / any launcher build** — nothing is hard-coded to *these* accounts.

For each account it re-screenshots, re-detects the badges (handling the launcher's reflow,
where the selected account expands and the rest collapse), and clicks the row **just left
of the i-th badge** (never on the badge itself) to select account *i*. Badges are matched
in a narrow column (`$BadgeFrac`, x≈0.49 of the content width) at full resolution over a
few scales, then filtered to one vertical column so stray matches are dropped. Detection
tuning (top of script): `$BadgeTol = 24`, `$BadgeThresh = 0.76`, `$BadgeScales`.
Validated live on two different launcher builds (one with the person-icon, one without).

> Note: the old per-account `templates/acc_sel_*.png` strips and the single
> `account_icon.png` are no longer used.

> The AMR macro attempt (`DailyGift.amr`, `tools/build_daily.py`) is superseded by this
> script — kept only for reference. AMR couldn't reliably match the Claim/Yes buttons.
