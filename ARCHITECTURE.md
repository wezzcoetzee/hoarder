# Architecture

Hoarder is a macOS menu bar app for developers who run coding agents: it watches free disk space, finds what the agents leave behind and runs a cleanup only when the user asks. One Swift library does the scanning, used in-process by the app and through a small CLI that the app installs on other Macs and Linux boxes and runs over SSH.

Behaviour, verdict rules, config keys and device setup are in [README.md](README.md). Product intent is in [PRODUCT.md](PRODUCT.md) and UI rules are in [DESIGN.md](DESIGN.md).

## Topology

```mermaid
flowchart LR
  subgraph mac["This Mac"]
    App["HoarderApp"]
    Core["HoarderCore"]
    Config[("config.json")]
    Defaults[("UserDefaults")]
    Tools["git, find, du, docker"]
  end
  subgraph device["Device (Linux or Mac)"]
    CLI["hoarder CLI"]
    DeviceCore["HoarderCore"]
    DeviceConfig[("its own config.json")]
  end
  Releases["GitHub Releases"]
  Tailscale["Tailscale CLI"]

  App -->|"scan and clean in-process"| Core
  Core -->|"reads and cleans through"| Tools
  App -->|"reads and writes"| Config
  App -->|"keeps alert state"| Defaults
  App -->|"lists peers to add"| Tailscale
  App -->|"ssh: install, scan, free space, clean"| device
  CLI -->|"scan"| DeviceCore
  CLI -->|"reads"| DeviceConfig
  CLI -.->|"Linux binary downloaded from"| Releases
```

| Part | Job | Where |
|---|---|---|
| HoarderCore | Scanners, verdicts, `Report`, config, shell and SSH | `Sources/HoarderCore` |
| HoarderApp | Menu bar, popover, Settings, schedule, alerts, cleaning | `Sources/HoarderApp` |
| hoarder CLI | Prints a report or free space, never cleans | `Sources/hoarder` |

`Monitor` holds one `Machine` for this Mac and one for each configured device. `Remote` is the only route to a device.

## Main flow

`Monitor` reloads the config and reads free space every minute. It scans each machine separately on the configured interval, so a slow device never holds up this Mac.

```mermaid
sequenceDiagram
  actor User
  participant App as "HoarderApp (Machine)"
  participant Core as "HoarderCore on this Mac"
  participant Device as "hoarder on a device"

  alt This Mac
    App->>Core: Hoarder.scan(config)
    Core-->>App: Report
  else Device
    App->>Device: Remote.scan over SSH, installing the CLI if missing
    Device-->>App: Report as JSON
  end
  User->>App: Run a row, or Clean safe
  alt This Mac
    App->>Core: Hoarder.clean in a login shell
    Core-->>App: result
  else Device
    App->>Device: the row's command over SSH, without the CLI
    Device-->>App: result
  end
  alt succeeded
    App->>App: drop the row from the Report
  else worktree refused
    App->>App: recheck that row on this Mac, rescan on a device
  end
```

`Hoarder.scan` runs the four scanners concurrently. Each returns `Finding`s carrying a verdict and the literal command that reclaims the space.

## Boundaries and constraints

### Deleting

| Rule | If broken |
|---|---|
| Scanners only read. Disk space is reclaimed only by a finding's `cleanup` command, run after the user confirms. | Data goes without consent. |
| A config rule that guards data (changes, a lock, a volume's contents) goes through `Verdict.guarded`, and a cache with no command is never reclaimable. | Clean safe runs a command that loses work, or counts space it cannot free. |
| A command that loses data carries a `warning`, which keeps a review row out of Clean safe. It does not keep out a reclaimable one, and `InUseRules.caches` can set a cache with a warning (agent transcripts) to reclaimable. | A batch deletes data whose warning the user never saw. |
| A clean worktree is removed without `--force`. | A worktree an agent changed since the scan is deleted instead of refused. |
| Clean safe runs one row at a time, and only while the row's verdict, command and warning match what was listed. | A worktree races its own `node_modules`, or a command nobody saw runs. |
| `find` and `git` output that becomes a path is NUL-separated where the tool allows it, and paths are shell-quoted. | A newline or space in a name aims `rm -rf` at the wrong folder. |

Git older than 2.36 has no `worktree list -z`, so `WorktreeScanner` falls back to newlines there.

### Devices

| Rule | If broken |
|---|---|
| HoarderCore and the CLI build on Linux. AppKit and SwiftUI stay in HoarderApp. | Linux devices get no binary. |
| `Report` and `--free` JSON are the protocol between the app and the device's CLI. Linux devices download the release that matches the app's version. | A device reports something the app cannot read. To test an unreleased change, [bundle the CI binaries](README.md#devices). |
| An install replaces every other build under `~/.local/share/hoarder/` on the device. | Two app versions watching one device remove each other's CLI. |
| SSH runs in `BatchMode` and never prompts. | A background scan hangs on a password or host key question. |
| The SSH control socket stays in `/tmp`. | Longer paths exceed the macOS socket limit and every device looks unreachable. |

### Running commands

`Shell.run` is how HoarderCore starts every process, and these details are deliberate:

| Rule | If broken |
|---|---|
| Common tool folders are added to `PATH`, and `TERM` is set. | An app launched from Finder cannot find tools, and Tailscale's CLI tries to open its GUI. |
| Commands run from the home folder. | Tools that write temporary files fail in `/`. |
| Each command gets its own thread, not a GCD worker. | Concurrent scans exhaust GCD's pool and hang. |
| Output pipes are drained before waiting for exit. | A full pipe buffer deadlocks the command. |

### Sizes and settings

- Worktrees are sized without `node_modules`, which `Hoarder.scan` adds back. `Report.total` counts nested paths once. Changing either alone double-counts or loses space.
- `Config.save` writes only non-default values and keeps unknown keys. While the file does not parse, Settings is read-only, so a hand edit is never overwritten.

## Key decisions

| Chosen | Instead of | Why |
|---|---|---|
| Run the CLI over plain SSH, installed on first use | A server or daemon on each device | No open ports and nothing to keep running. The scan sees that machine's own files and tools. |
| One row and verdict per Docker volume ([#10](https://github.com/wezzcoetzee/hoarder/pull/10)) | `docker volume prune` | Since Docker 23 it skips named volumes, and with `-a` it deletes a stopped registry's images. |
| Free space as `df` reports it | Finder's figure | Finder counts purgeable space, which reads calmer than it is while a build fills the disk. |
| Show each row's literal command | A generic Clean button | The user sees what will run before it runs. |
