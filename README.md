# Hoarder

A macOS menu bar app that watches free disk space and finds what agent coding leaves behind: git worktrees, node_modules, Docker build cache and images, and package manager caches. Each finding gets a verdict and the command that reclaims it. Other machines on your tailnet, Linux or Mac, can be watched and cleaned from the same popover over SSH.

<img src="docs/screenshots/menubar.png" alt="Menu bar label showing 22G free in amber" height="24">

<p>
<img src="docs/store/1-overview.jpg" alt="Know what is filling your disk: the popover hangs from Hoarder's 22G label in the menu bar, with free space, what is safe to clean, and caches and worktrees with sizes and verdicts" width="49%">
<img src="docs/store/2-confirm.jpg" alt="See the command before it runs: a merged worktree opened to show its git worktree remove command, Run and Cancel" width="49%">
</p>
<p>
<img src="docs/store/3-clean-safe.jpg" alt="Clean safe, one list then Run: a Safe or Safe + review switch, the 11 safe rows it will run with their sizes, Show the 11 commands, Run and Cancel" width="49%">
<img src="docs/store/4-running.jpg" alt="Watch it work, stop any time: two rows done, one cleaning, the rest waiting, 3 of 11 and Stop after this one" width="49%">
</p>
<p>
<img src="docs/store/5-force.jpg" alt="Nothing that loses work runs by accident: a worktree with uncommitted changes opened to a red warning and a git worktree remove --force command behind Run ⌘⏎" width="49%">
<img src="docs/store/6-picker.jpg" alt="Every Mac and Linux box on your tailnet: a picker reading This Mac, 2 low, 2 unreachable, 6 machines above the free-space sum" width="49%">
</p>

<details>
<summary>Every section, with in-use rows shown and a clean running</summary>

<img src="docs/screenshots/full-list.png" alt="Full popover: caches, worktrees, node_modules and Docker with a row per volume, with kept rows listed" width="400">

</details>

Screenshots are rendered from a made-up report; see [Screenshots](#screenshots).

```mermaid
flowchart LR
  subgraph HoarderCore
    W[WorktreeScanner] --> H[Hoarder.scan]
    N[NodeModulesScanner] --> H
    D[DockerScanner] --> H
    C[CacheScanner] --> H
    H --> R[Report]
  end
  R --> CLI[hoarder CLI]
  R --> App[HoarderApp menu bar]
  App -->|every 60s| F[DiskSpace + AlertState] --> Notify[Notification]
  App -->|ssh device hoarder --json| Remote[hoarder CLI on a device] --> App
```

## Install

Download the DMG from [Releases](https://github.com/wezzcoetzee/hoarder/releases) and drag Hoarder to Applications.

The app is not notarized, so the first launch shows "Apple could not verify Hoarder". Click Done, then open System Settings, Privacy & Security, and click Open Anyway next to Hoarder. Or clear the quarantine flag:

```sh
xattr -dr com.apple.quarantine /Applications/Hoarder.app
```

Setting up with a coding agent? Point it at [`.claude/skills/setup-hoarder`](.claude/skills/setup-hoarder/SKILL.md), which walks through install, config and adding devices, checking each step.

## Run it

```sh
swift run hoarder              # scan and print a report
swift run hoarder --commands   # include each cleanup command
swift run hoarder --json       # machine-readable report
swift run hoarder --free       # free space as JSON, what the app asks devices every minute
swift run hoarder --root ~/src # scan these folders instead of projectRoots (repeatable)
./scripts/bundle.sh            # build dist/Hoarder.app
./scripts/bundle.sh --install  # and copy it to ~/Applications
swift scripts/make-icon.swift  # regenerate Support/AppIcon.icns after editing AppIcon.svg
```

Notifications and Open at login only work from the bundled app. To check the popover without the menu bar, render it from a saved report:

```sh
swift run hoarder --json > /tmp/report.json
swift run HoarderApp --snapshot /tmp/report.json /tmp/popover.png
```

That also writes the menu bar label to `/tmp/popover-menubar.png`. Pass `none` instead of a report to show the first scan. An optional third argument, a JSON state file, sets the rest; every key is optional (see `Snapshot.State`):

```json
{ "freeGB": 22, "alertBelowGB": 40, "scanning": false, "snoozed": false,
  "hovered": "worktree:/path", "keyboard": "cache:/path", "confirming": "docker:Unused images", "confirmingSafe": false,
  "showingCommands": false,
  "batchDone": 2, "scanned": ["worktree", "cache"], "cleaning": "cache:/path",
  "expanded": ["worktree"], "showingKept": ["worktree"],
  "failures": { "worktree:/path": "fatal: …" }, "lastCleaned": "Cleaned …",
  "lastFailed": "1 cleanup not done, see Worktrees", "notificationsOff": false, "full": true,
  "devices": [{ "host": "homeserver", "freeGB": 123, "alertBelowGB": 20, "problem": null,
                "platform": "linux x86_64", "projectRoots": ["~/development"] }],
  "settings": "homeserver" }
```

`settings` renders the Settings window instead of the popover: `general`, `local` for This Mac, or a device's host.

## Screenshots

```sh
./scripts/screenshots.sh   # regenerate docs/screenshots, then docs/store
```

The README images come from `scripts/screenshots/report.json`, a made-up report, so no real paths ship. Each `scripts/screenshots/states/<name>.json` is a state file as above and renders to `docs/screenshots/<name>.png`; add one to add a shot. The script then composes the store shots at the top of this README into `docs/store/` (2880 by 1800, the Mac App Store size): `scripts/store-shots.swift` puts each popover under its own menu bar label on a desktop, beside the headline listed for it in that script. Rerun the script after UI changes; it renders at 2x whatever the Mac's display. It needs Xcode's toolchain, as the Command Line Tools lack SwiftUI's macro plugin: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./scripts/screenshots.sh` if `xcode-select -p` points at CommandLineTools.

## Verdicts

| Verdict | Meaning | Examples |
|---|---|---|
| reclaimable | nothing is lost by deleting it now | orphaned or clean+merged worktrees, node_modules idle 30d+, Docker build cache, Go build cache |
| review | probably dead weight, look first | clean unmerged worktrees 14d+, stopped Docker containers, unused Docker images and volumes, download caches, agent transcripts |
| keep | in use; cleanable, never suggested | dirty, locked or recent worktrees, active node_modules, the Docker VM disk |

Worktree rules come from the `worktree-cleanup` skill: orphan, then hold (dirty, locked, under 14 days), then merged, then stale. A worktree's age is the later of its branch tip and its own HEAD changing, so one made today from an old main is active, not merged and old.

What counts as in use is set in Settings, In use: uncommitted changes and locks (In use or Review), how long a worktree or node_modules stays active, untracked files that are not changes (`.DS_Store` by default; such a worktree's command deletes them by name before a plain `git worktree remove`, so anything else that appeared still stops it), mounted and registry Docker volumes, a live builder's cache, and each cache's verdict. A rule that guards data never goes past Review, so Clean safe can never run a command that loses work.

<img src="docs/screenshots/in-use.png" alt="Settings, In use page: worktree, node_modules, Docker and cache rules, each set to In use, Review or Safe" width="560">

The header adds it up: what is safe to clean on this machine, what is safe inside Docker's disk (on a Mac, Docker prunes free space inside its VM disk, not on the Mac, so that part is listed apart), what is left to review, and, while you are under your limit, the free space after Clean safe against it. "After Clean safe 32 GB, still under your 40 GB limit" in amber says Clean safe alone will not be enough.

Clean safe runs every reclaimable row's command, one at a time. Switch its checklist to Safe + review and it also runs the review rows whose command loses nothing (a row with a red warning always waits for its own Run); the pick is remembered and the button reads Clean all. Either way, rows that free space on the disk go first and Docker's in-VM prunes last. A row that already failed is left out of it and of the header's sums until a scan judges it again; its own panel offers Try again. A row a scan judged again mid-run is skipped and marked not done unless it is still safe with the same command, so a worktree that picked up changes never gets a `--force` nobody saw. Pressing it first lists every row it will run, in order, with each command one click away, and names any row left out because its last clean failed. While it runs, the same list marks each row done, cleaning or not done, with "3 of 11" and Stop after this one (⌘.), which lets the running command finish and starts no more. It ends with "Cleaned 10 of 11, 23.1 GB, plus 19.4 GB inside Docker's disk" (Docker's share counted apart, as in the header), or "Stopped after 3 of 11, cleaned 18.5 GB". A partial run's line is grey, not green. A device that stops answering mid-run stops the run ("Cleaned 2 of 11, then homeserver stopped answering"), rather than timing out on every row left, and the row cut off is not counted as failed, since it may never have run; and an unreachable device offers no Clean safe or Run until it answers again. While Clean safe runs, other rows' panels say so instead of offering Run.

Kept rows can be cleaned one by one: a recent worktree or active node_modules runs its plain command, while a dirty worktree uses `--force` and a locked one `-f -f`, with a red warning that the uncommitted changes go. A Docker volume a container mounts is removed with that container (`docker rm -f api-db-1 && docker volume rm pgdata`), and agent transcripts with `rm -rf` (Claude Code's keeps each project's `memory` folder), each behind a red warning saying what goes. Rows with no command (the Docker VM disk, T3 Code data) only show where they are.

A cleanup that fails says why under its row in plain words ("it has uncommitted changes now", "a container is using it now", "pnpm is not on the login shell's PATH; add its folder to PATH in your shell profile", "something wrote to it while cleaning; try again" when a build or gopls writes into the Go cache as it goes). Its panel has Show output for the command's own words, and Open Docker when Docker is not running and Docker Desktop is installed. Commands without `--force` never go past what the scan saw, so git refuses a worktree an agent touched since. On this Mac that worktree is checked again at once and its row changes to what it is now, in place, with the force command behind the usual red warning; a folder that is already gone counts as cleaned. A device's worktree is checked by rescanning the device, and its row says "checking again" until then. A refused row keeps its place until the popover closes, and sections hold their order while you clean.

Docker volumes get a row each instead of one `docker volume prune`, which since Docker 23 skips named volumes and so frees little of what `docker system df` calls reclaimable. A registry's volume is kept: pushed images are not a cache. A BuildKit state volume (`buildx_buildkit_<node>_state`) is kept while `docker buildx ls` lists its builder or a container mounts it, and is a review row once neither does, as CI builders that are removed with their state kept leave these behind. Other unused volumes are review rows; volumes a container mounts are kept and name that container.

On Linux, a `/tmp` mounted as tmpfs is shown as kept with its used size and no command: clearing it frees RAM and swap, not disk.

Bun cleanup removes the reported `~/.bun/install/cache` directory directly, so it works outside a project too. pnpm cleanup requires `pnpm` on the target machine's login-shell `PATH`; it runs `pnpm store prune` to retain packages in use.

## Alerts

Free space is read every minute (the `df` figure, not Finder's, which counts purgeable space). Below `alertBelowGB` the menu bar turns amber and one notification is sent per dip. Below a quarter of it, the menu bar turns red with a warning sign and the heading and notification say "critically low". Recovering re-arms it; Snooze silences it for a day, and Unsnooze (⌘S again) ends that early.

## Keyboard

The popover works without the pointer. ↑ and ↓ move a ringed highlight through the rows and the "N more" and "N in use" lines, Return opens a row (or toggles a line) and Return again runs it, and Esc closes. A row whose command loses data (a red warning), or one whose last clean failed (Try again), runs on ⌘Return instead, so two Returns never force anything or repeat a known failure. ⇧⌘C starts Clean safe and ⌘. stops it after the running row, ⌘R rescans, ⌘S snoozes, ⌘1 to ⌘9 pick a machine, and ⌘, opens Settings. The gear menu lists these too.

## Devices

List other machines under `devices` in the config and the popover gets a strip with each one's free space. Pick one (or ⌘1 to ⌘9) and the list below is that machine's, with the same verdicts, panels and Run. Past four machines the strip becomes one line, the machine shown and a count such as "2 low · 2 unreachable · 6 machines", that opens a menu of every machine with its free space and shortcut. Names drop a `.ts.net` or `.local` suffix, so `box.tail1234.ts.net` shows as `box`; Settings' Host row and SSH keep the full name. Add them in Settings, which lists your tailnet's Linux and Mac peers, or under `devices` in the config.

```mermaid
sequenceDiagram
  participant App as HoarderApp
  participant D as device (over SSH)
  App->>D: uname -sm (once per launch)
  App->>D: ~/.local/share/hoarder/<build>/hoarder --json
  alt not installed (exit 127)
    App->>D: copy or download the binary, then retry
  end
  D-->>App: Report
  loop every minute
    App->>D: hoarder --free
  end
  App->>D: Run: the row's command, in the device's login shell
```

- **SSH has to work without prompting.** Hoarder runs `ssh -o BatchMode=yes`, so it never answers a host key or password question. Run `ssh <host>` once by hand to accept the host key; until then the device shows as unreachable with that hint. See [Tailscale setup](#tailscale-setup) below; Host entries in `~/.ssh/config` apply too.
- **What it installs.** The first scan puts the CLI in `~/.local/share/hoarder/<build>/hoarder` on the device and removes older builds from that folder. Nothing else is written until you press Run. Mac devices get the copy bundled in the app; Linux devices download `hoarder-linux-<arch>` from this version's release (x86_64 and aarch64), so they need `curl`.
- **Paths are the device's own.** Its scan reads its own `~/.config/hoarder/config.json`, unless the device entry sets `projectRoots`. Caches are looked up where that OS keeps them (`~/.cache` on Linux). On Linux, Docker prunes free space on the disk directly, so those rows lose the "inside Docker's disk" note.
- **Alerts** work per device, with its own `alertBelowGB` if set, and are titled with the host. Another device under its limit tints the menu bar amber and adds its name ("· homeserver low"), or a count when several are ("· 2 low").
- **Testing unreleased changes** on a Linux device: download the `hoarder-linux-<arch>` artifact from the PR's CI run into `dist/linux/`, then `./scripts/bundle.sh`. The bundled copy is used before any download.

### Tailscale setup

Hoarder talks to devices with plain `ssh`, so Tailscale's job is to make each device reachable by name with no ports open to the internet. Hoarder opens no ports or servers of its own.

```mermaid
flowchart LR
  Mac["Hoarder on this Mac"] -->|"ssh homeserver"| TS["tailnet (WireGuard)"]
  TS --> Linux["homeserver: Tailscale SSH or sshd"]
  TS --> Mini["mac-mini: Remote Login (sshd)"]
```

1. **Find the names.** `tailscale status` lists every device. With MagicDNS on (the default) the second column's name, like `homeserver`, is what goes in `host`. The `100.x` address or the full `homeserver.<tailnet>.ts.net` name work too. A `Host` entry in `~/.ssh/config` with the same name wins over MagicDNS, so check `ssh -G <host> | grep hostname` if a device resolves somewhere unexpected.
2. **Turn SSH on for each device.**
   - **Linux:** `sudo tailscale set --ssh` enables Tailscale SSH, which authenticates with your tailnet identity and needs no keys. A regular `sshd` with your key in `~/.ssh/authorized_keys` works as well.
   - **macOS:** the App Store and standalone Tailscale apps cannot be a Tailscale SSH server, so turn on System Settings, General, Sharing, Remote Login, and add this Mac's key to the device's `~/.ssh/authorized_keys` (`ssh-copy-id mac-mini`).
3. **Use `accept` in the tailnet policy** (Tailscale SSH only). The default policy's SSH rule uses `check`, which asks for a browser login every 12 hours, and since Hoarder runs with `BatchMode`, scans fail until you SSH in by hand again. Change it in the admin console's Access controls to:

   ```json
   "ssh": [{ "action": "accept", "src": ["autogroup:member"], "dst": ["autogroup:self"], "users": ["autogroup:nonroot"] }]
   ```
4. **Connect once by hand.** `ssh homeserver` from this Mac accepts the host key into `~/.ssh/known_hosts`. Then `ssh -o BatchMode=yes homeserver true` should return with no prompt; if it does, Hoarder can reach it.
5. **Add it** in Settings with Add from tailnet, or under `devices` in the config. Settings' Test connection runs the same calls a scan starts with and shows the fix if one fails.

If a device shows as unreachable, its header says why:

| Message | Fix |
|---|---|
| Host key not trusted | `ssh <host>` once and accept the key |
| …'s host key changed | If the device was reinstalled, `ssh-keygen -R <host>`, then `ssh <host>` once |
| … refused SSH | Turn on its SSH server (Remote Login on a Mac) |
| SSH refused the login | Enable Tailscale SSH (step 2), fix the policy (step 3), or install your key |
| No device named … | Check the name in `tailscale status`, and that MagicDNS is on; a misspelt device is removed and added again |
| Did not answer | The device is asleep or offline, or Tailscale is not running on one end |

## Config

Everything below is editable in Settings (the gear, then Settings…): General holds open at login and the scan interval, In use holds the rules above, then each machine has its own page with its free-space limit, project folders, a connection test and Remove. ↑ and ↓ move through the sidebar. A Test connection that gets through also rescans, so a device fixed by hand shows its list straight away. Settings… from the popover opens on the device shown, and an in-use row's In use settings opens the In use page. A config.json that does not parse names the line ("config.json is not valid JSON near line 12"). A config.json fixed by hand is read again as soon as you switch back to Hoarder. Changing an In use rule rescans This Mac at once. Devices are added there from your tailnet peers or by name; a pasted URL such as `https://homeserver.<tailnet>.ts.net/` is trimmed to its host.

<img src="docs/screenshots/settings.png" alt="Settings window: General and a list of machines on the left, homeserver's page on the right with status, host, its own 20 GB limit, two project folders, Test connection and Remove device" width="560">

Settings saves to `~/.config/hoarder/config.json` as you change things, writing only what differs from the defaults. Hand edits still work and apply within a minute. While the file does not parse, the popover and Settings show the error with Open config.json (devices named in words, "device 2's host should be text"), the app keeps the last settings that loaded, and Settings stays read-only, so it never overwrites what you typed. A failed save or an unknown key shows the same way, and a save error stays until a save succeeds. Every key is optional; Open config.json in General writes the defaults if the file is missing.

```json
{
  "alertBelowGB": 40,
  "idleNodeModulesDays": 30,
  "projectRoots": ["~/Development", "~/.t3/worktrees", "~/.codex/worktrees", "~/.cursor/worktrees"],
  "scanEveryMinutes": 60,
  "staleWorktreeDays": 14,
  "inUse": {
    "uncommittedWorktrees": "keep",
    "lockedWorktrees": "keep",
    "ignoredUntracked": [".DS_Store"],
    "mountedVolumes": "keep",
    "registryVolumes": "keep",
    "liveBuilderCache": "keep",
    "caches": { "Claude Code transcripts": "review" }
  },
  "devices": [
    { "host": "homeserver", "alertBelowGB": 20 },
    { "host": "mac-mini", "projectRoots": ["~/src"] }
  ]
}
```

`inUse` rules take `keep`, `review` or `reclaimable`; the worktree and volume rules treat `reclaimable` as `review`. `caches` is keyed by the name a row shows and defaults to empty. A device's scan uses its own config.json's rules. `devices` defaults to none. `host` is anything `ssh` accepts; `alertBelowGB` and `projectRoots` are optional per device.

## Known gaps

- Worktrees with only tool noise changed (`.vscode/settings.json`, a lockfile) count as dirty and are kept.
- Squash-merged branches are not detected, so they show as unmerged.
- pnpm and bun node_modules share blocks with their stores, so their sizes overstate what deleting frees.
- A full scan takes about 45s, almost all of it `du` walking node_modules. The first scan on this Mac names the parts that are done; a device's scan is one SSH call and shows no progress.
- Mac devices get the CLI built for this Mac's architecture; an Intel Mac device needs a bundle built on Intel.
