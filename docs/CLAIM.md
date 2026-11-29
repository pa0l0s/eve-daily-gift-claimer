# EVE daily-gift claimer (`src/Claim-DailyGifts.ps1`)

> ⬇️ **[Download the latest release](https://github.com/pa0l0s/eve-daily-gift-claimer/releases/latest)** — unzip and run. See [README](../README.md) for a quick start.


Reliable, standalone claimer. **Not** Auto Macro Recorder — AMR's built-in image
matcher wouldn't match the small teal-text buttons. This matches physical-resolution
templates with **numpy** (85–100% live) and clicks precisely. It's what actually
claimed all 5 accounts on 2026-11-27.

## What it does
With **`-All`** it sweeps **every account in the launcher**; without it, just the
currently-selected one. For each account it:
1. launches the client (PLAY NOW),
2. waits for character-select + the Daily Login Campaigns popup,
3. finds the `>> Claim <<` button by image match,
4. **TEST mode** (default): pops a "FOUND" confirmation and does **not** click;
   **`-Real`**: clicks Claim to claim the gift,
5. closes the client (title-bar X → Quit Game → Yes), only ever closing a
   char-select `EVE` window — never an in-game `EVE - <char>` (protects other bots).

## Requirements
- Run in your **interactive desktop session, as Administrator** (so input reaches EVE).
- Python with numpy + PIL (the script points at
  `C:\Users\paolo\AppData\Local\Programs\Python\Python314\python.exe` — edit `$PyExe` if different).
- `templates\daily_claim.png`, `templates\quit_yes.png`, `tools\match.py` (all present).

## Test it (tomorrow, after the daily reset — no real clicking)
1. Open the EVE launcher, **select an account that still has today's gift unclaimed**.
2. From the project folder, run (default = TEST, no click):
   ```powershell
   .\src\Claim-DailyGifts.ps1
   ```
3. It launches that account's client, finds the Claim button, and shows a message box:
   **"Daily Login CLAIM button FOUND at (x,y)… TEST MODE — it was NOT clicked."**
   then closes the client. That message = the detection works. ✅
   (If the account was already claimed, you'll get "Claim button NOT found".)

## Claim for real
```powershell
.\src\Claim-DailyGifts.ps1 -Real
```

## All accounts
```powershell
.\src\Claim-DailyGifts.ps1 -All          # TEST every account (no clicking)
.\src\Claim-DailyGifts.ps1 -All -Real    # really claim every account
```

## Options
| Param | Meaning |
|-------|---------|
| *(none)* | TEST mode — find Claim, show "FOUND", **don't** click |
| `-Real`  | actually click Claim |
| `-All`   | sweep **every** account in the launcher (auto-detected), not just the selected one |
| `-NoLaunch` | don't start the launcher (assume it's already open) |
| `-ClientTimeoutSec <n>` | max wait for the popup (default 120) |
| `-PopupSeconds <n>` | how long the confirmation box stays (default 12, auto-closes) |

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

## Safe real-claim (`-Real`)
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
  `$YesFrac`, `$AccountIconFrac`; reference sizes; templates. Claim threshold 0.80 (live
  Claim ≈0.93, no-Claim ≈0.68); Yes 0.72; PLAY NOW 0.70; account icon 0.85 (tol 30).

## Multi-account selection (portable — no per-account config)
`-All` finds every account by matching the **generic account icon** — the
person-in-hexagon that sits on every account row (`templates/account_icon.png`),
identical across accounts. One template → N matches = N accounts, in stable
top-to-bottom order. This means:
- **Add or remove an account** → the sweep adapts automatically (no new images).
- **Runs on any PC** with any accounts in the launcher — nothing is hard-coded to
  *these* 5 accounts.

For each account it re-screenshots, re-detects the icons (handling the launcher's
reflow, where the selected account expands and the rest collapse), and **clicks the
i-th icon** to select account *i*. Clicking an already-selected account's icon is a
harmless no-op (verified live). Detection tuning (top of script): region
`$AccountIconRegion`, `$AccountIconTol = 30` (survives the varying per-row
backgrounds), `$AccountIconThresh = 0.85`, `$AccountIconScale = 1`.

> Note: the old per-account `templates/acc_sel_*.png` strips are no longer used.

> The AMR macro attempt (`DailyGift.amr`, `tools/build_daily.py`) is superseded by this
> script — kept only for reference. AMR couldn't reliably match the Claim/Yes buttons.
