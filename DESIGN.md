---
name: Hoarder
description: A menu bar ledger of what agent coding left on your disks, each line with a verdict and the command that reclaims it.
colors:
  go-green: "#5EE08A"
  caution-amber: "#F2B84A"
  idle-grey: "#737885"
  stop-red: "#FF6B66"
  ink-black: "#000000"
  paper-white: "#FFFFFF"
  annotation-grey: "#8C919C"
  kept-title: "#B8B8B8"
  command-grey: "#CCCCCC"
  rule-line: "#262626"
  hover-wash: "#121212"
  open-panel: "#1F1F1F"
  amber-on-light: "#804D00"
  red-on-light: "#9E140F"
typography:
  headline:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "16px"
    fontWeight: 600
  title:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 600
  body:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 400
    fontFeature: "tnum"
  label:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "12px"
    fontWeight: 400
    fontFeature: "tnum"
  label-strong:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "12px"
    fontWeight: 600
  overline:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "11px"
    fontWeight: 400
    letterSpacing: "0.5px"
  mono:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: "11px"
    fontWeight: 400
  mono-field:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: "12px"
    fontWeight: 400
rounded:
  none: "0px"
  sm: "5px"
spacing:
  hairline: "1px"
  xs: "4px"
  sm: "6px"
  md: "8px"
  lg: "12px"
  xl: "14px"
  2xl: "20px"
components:
  text-button:
    textColor: "{colors.paper-white}"
    typography: "{typography.label}"
    padding: "5px 6px"
  text-button-action:
    textColor: "{colors.go-green}"
    typography: "{typography.label}"
    padding: "5px 6px"
  text-button-quiet:
    textColor: "{colors.annotation-grey}"
    typography: "{typography.label}"
    padding: "5px 6px"
  text-button-destructive:
    textColor: "{colors.stop-red}"
    typography: "{typography.label}"
    padding: "5px 6px"
  finding-row:
    backgroundColor: "{colors.ink-black}"
    textColor: "{colors.paper-white}"
    typography: "{typography.body}"
    padding: "4px 12px"
  finding-row-hover:
    backgroundColor: "{colors.hover-wash}"
  finding-row-open:
    backgroundColor: "{colors.open-panel}"
  verdict-dot:
    size: "7px"
  device-tab:
    textColor: "{colors.paper-white}"
    typography: "{typography.label}"
    padding: "7px 10px"
  device-tab-selected:
    backgroundColor: "{colors.open-panel}"
    borderBottom: "1px {colors.paper-white}"
  sidebar-item-selected:
    backgroundColor: "{colors.open-panel}"
    rounded: "{rounded.sm}"
    padding: "5px 10px"
  command-block:
    textColor: "{colors.command-grey}"
    typography: "{typography.mono}"
---

# Design System: Hoarder

## Overview

**Creative North Star: "The Ledger"**

Hoarder is a ledger. Every line is an entry with a mark (the verdict dot), a name, a plain note and an amount, and every section ends in a total. The header is the balance: free space now, what is safe to clean and what needs review, then the sum, where Clean safe leaves you against your limit. Nothing is on the page that a bookkeeper would not write down. The interface earns trust the way a ledger does, by showing its working: open any line and the exact command is printed underneath before anything runs.

The surface is native macOS, dark, and dense. A 400pt popover on true black, system type at 12 to 13pt, rows separated by rhythm rather than boxes, 1px rules between regions. Color is scarce and always means something: four signal colors, each tied to a verdict or a status, on an otherwise black, white and grey page. Controls are words. There are no filled buttons, cards, pills or badges in the popover; an action is colored text with a generous hit area. There is no motion: state changes swap in place, and rows are laid out so hover and cleaning never reflow them.

The app icon is the same ledger in three dimensions: a stack of green, amber and grey slabs (`Support/AppIcon.svg`) using the exact verdict hex values. It is the only place a gradient or depth appears.

**Key Characteristics:**
- One ledger: rows grouped by category, totals right-aligned, numbers in tabular figures.
- Four signal colors, each meaning one thing; everything else is black, white or grey.
- Words for controls, colored by consequence (green runs, red destroys, grey is quiet).
- The command is always visible before Run.
- Flat and still: no shadows, no animation, no reflow.

## Colors

A black page with white ink, grey annotations, and four signal lights that only switch on to report a verdict or a problem.

### Primary
- **Go Green** (`go-green`): the reclaimable verdict. Filled verdict dots, the "safe to clean" total, Clean safe, Run on a reclaimable row, Add folder, "Notifications On", and the last-cleaned confirmation. Green means "this action loses nothing".

### Secondary
- **Caution Amber** (`caution-amber`): the review verdict and the low-space state. Ring verdict dots, the "to review" total, the popover heading and device status when under the limit, and the menu bar label when this Mac or any device is low.

### Tertiary
- **Stop Red** (`stop-red`): danger and failure. The critical heading (under a quarter of the limit), unreachable devices, failed cleanups, config parse errors, Remove device, and the warning line plus Run on a cleanup that loses data (dirty or locked worktree, a volume's contents, agent transcripts).

### Neutral
- **Idle Grey** (`idle-grey`): the keep verdict. Small solid dots on in-use rows.
- **Ink Black** (`ink-black`): every background, popover and Settings window alike.
- **Paper White** (`paper-white`): primary text, row titles, sizes of cleanable rows, neutral text buttons.
- **Annotation Grey** (`annotation-grey`): secondary text. Row reasons, section totals, setting labels, timestamps, "1 more", unit suffixes, quiet buttons.
- **Kept Title** (`kept-title`): titles of in-use rows, a step down from white so kept entries read as listed but not suggested.
- **Command Grey** (`command-grey`): the monospaced cleanup command in an open row.
- **Rule Line** (`rule-line`): 1px dividers between header, device strip, list and footer, between device tabs, and the Settings sidebar edge.
- **Hover Wash** (`hover-wash`): the barely-there row background under the pointer.
- **Open Panel** (`open-panel`): the background of an open row, the selected device tab, and the selected Settings sidebar item.
- **Amber on Light / Red on Light** (`amber-on-light`, `red-on-light`): darker tints used only for the menu bar label when the menu bar is light. The menu bar follows the system appearance independently of the popover.

### Named Rules
**The Signal Rule.** Green, amber, red and idle grey are reserved for verdict and status. A color that appears on screen answers "what verdict?" or "is something wrong?"; there is no brand accent and no decorative color.

**The Consequence Color Rule.** An action's color is the color of what it does. Run and hover "Clean" take the row's verdict color (green on reclaimable, amber on review, Kept Title grey on an in-use row that loses nothing) and turn red when the row carries a warning: the command loses uncommitted changes, a lock, a volume's data or transcripts. Navigation and dismissal stay white or grey.

## Typography

**Body Font:** SF Pro, the macOS system font (`.system`), with the platform fallback.
**Label/Mono Font:** SF Mono (`.system(design: .monospaced)`) for commands, hosts and paths.

**Character:** One system family at small sizes, weight doing the hierarchy. It reads as part of macOS, not as an app with a typeface of its own.

### Hierarchy
- **Headline** (600, 16pt): the popover heading ("22 GB free", or "6.0 GB free, critically low") and a Settings page title (the machine name). One per view.
- **Title** (600, 13pt): section headers in the list (Caches, Worktrees, node_modules, Docker).
- **Body** (400, 13pt, tabular figures): row titles and sizes, the base size of both windows.
- **Label** (400, 12pt, tabular figures): row reasons, header totals line, footer, text buttons, device status, setting help lines.
- **Label Strong** (600, 12pt): device names in the device strip.
- **Overline** (400, 11pt, 0.5pt tracking, uppercase): the MACHINES heading in the Settings sidebar. The only uppercase text.
- **Mono** (400, 11pt): the cleanup command in an open row, selectable.
- **Mono Field** (400, 12pt): host names and project folder paths in Settings.
- The menu bar label uses `NSFont.menuBarFont` so it matches the other menu bar items.

### Named Rules
**The Tabular Rule.** Every byte count, GB figure and timestamp uses tabular figures (`.monospacedDigit()`) so sizes align down the right edge like a column of amounts.

**The Middle Truncation Rule.** Titles truncate in the middle, so a branch name keeps its distinctive end (`storefront · feat/che…redesign`). Reasons never truncate; they move under the title when they do not fit beside it.

## Layout

The popover is a fixed 400pt column. From top: the device strip (only with devices), a 1px rule, the header (12pt padding), a 1px rule, the scrolling list (capped at 470pt, and lower when the screen would not fit the whole popover: never under 100pt), a 1px rule, the footer. Closing the popover brings it back to what the menu bar names, the one low device while This Mac is fine and otherwise This Mac, unless the shown machine is mid Clean safe. The Settings window is a fixed 700 by 460pt split: a 200pt sidebar, a 1px rule, and a scrolling detail with 20pt horizontal and 16pt vertical padding.

Rows use 12pt horizontal and 4pt vertical padding. Text starts at a 27pt inset (12pt padding, 7pt dot, 8pt gap), and every line under a title (reason, open panel, warning, command) aligns to that inset, so the dots form a clean left column. Section headers get 14pt above and 3pt below, which is the only vertical separation between groups; there are no section boxes. Sizes sit in a right-aligned trailing column.

Sections are ordered by what is safe to clean, most first, with Docker last. Once a clean starts, that order holds until the popover closes or a scan lands, so the section being worked in never moves under the pointer.

A row's reason sits beside its title when both fit on one line and drops beneath it when they do not (`ViewThatFits`). The trailing size and its hover "Clean" share one slot, so hovering never shifts the row.

Settings rows put a grey label in a 150pt right-aligned column and the control on the shared first baseline, so values line up across every page. Groups of settings are separated by 1px rule lines.

### Named Rules
**The Inset Rule.** Anything that belongs to a row starts at the 27pt text inset. A line that starts elsewhere is not part of that row.

## Elevation & Depth

Flat. Nothing in the popover or Settings casts a shadow, and there are no gradients or blur. Depth is tonal: black at rest, `hover-wash` under the pointer, `open-panel` for the row that is open or the tab that is selected. Regions are separated by 1px `rule-line` dividers. The window chrome itself (the popover shape, the Settings window) is the system's.

### Named Rules
**The Three Tones Rule.** A surface is one of three tones: black (rest), hover wash (pointer), open panel (selected or open). There is no fourth level.

## Shapes

Square by default. Rows, the header, the device strip and the open panel are full-bleed rectangles with no corner radius. The one rounded shape is the selected item in the Settings sidebar (5pt radius). Native controls (text fields, steppers, switches, menus) keep their system shapes.

Verdict dots are 7pt circles, and their shape carries the verdict alongside color: a filled circle for reclaimable, a 1.6pt ring for review, and a smaller filled circle (inset 1pt) for keep. In the menu bar, critical swaps the drive symbol for a filled warning triangle.

### Named Rules
**The Shape Plus Color Rule.** Verdicts and warnings always differ by shape as well as color: filled, ring, small dot; drive versus triangle. Color is never the only signal.

## Components

### Buttons
Words, not buttons.
- **Shape:** none drawn. A text label with 6pt horizontal and 5pt vertical padding, giving at least a 24pt tall hit area (`TextButtonStyle`).
- **Action:** Go Green text for anything that loses nothing (Clean safe, Run on a safe row, Add folder). When Clean safe takes in review rows it reads Clean all, and it and its checklist's Run turn Caution Amber.
- **Neutral:** Paper White text for navigation and dismissal (Cancel, Close, Snooze 1 day, Rescan, Show in Finder).
- **Quiet:** Annotation Grey for secondary or repeated actions (Remove on a folder line, the gear).
- **Destructive:** Stop Red for Remove device and for Run on a forced cleanup.
- **Row-bound:** Run and hover "Clean" on a row take its verdict color (amber on a review row, Kept Title on a plain in-use row), per the Consequence Color Rule.
- **Pressed:** 60% opacity. No hover fill.
- **Run** carries its shortcut: `Run ⏎` is the default action. On a row whose command loses data it is `Run ⌘⏎` and answers only ⌘Return, since a destructive button is never the default. Cancel is bound to Escape.

### Finding Row (signature component)
The ledger line.
- **Closed:** verdict dot, title (white, or Kept Title for in-use rows), reason in Annotation Grey at 12pt, size right-aligned. Hovering a cleanable row washes it with `hover-wash` and swaps the size for "Clean" in the row's consequence color.
- **Open:** background turns `open-panel`; the title wraps in full (only closed rows middle-truncate); under it come the full reason, the row's warning in red when its command loses data ("Deletes the uncommitted changes; not undoable", "Removes container api-db-1 and deletes the volume's data; not undoable") or a dim note on what stays when it does not ("Removes the folder; the branch and its commits stay"), the dim "Frees space inside Docker's disk; the Mac's free space may not change at once" note on a Mac, the command in Command Grey mono, then `Run ⏎` (or `Run ⌘⏎`), Cancel and Show in Finder; an in-use row on This Mac adds an "In use settings" text button that opens Settings on the In use page (left out once the row has failed, so the line of buttons still fits). On a device, VoiceOver hears Run with the device: "Run cleanup for build cache on homeserver". While Clean safe or another row's cleanup runs, or the device is unreachable, a dim line says so where Run would be ("Clean safe is running", "Another cleanup is running", "Unreachable, so nothing can run"), and hover does not offer "Clean".
- **Cleaning:** the reason is replaced by "cleaning" (lowercase, like "done" and "checking again") in the verdict color and the size dims; the row keeps its height. A failed row's size dims too, since the header's sums leave it out.
- **Failed:** "Not cleaned:" and the reason in plain words under the row in red at 12pt ("it has uncommitted changes now"); the command's own output is the tooltip and, for keyboard and VoiceOver, a "Show output" text button in the open panel (dim mono under the command). When Docker is not running on this Mac and Docker Desktop is installed, the panel adds Open Docker; the scan's "Start Docker to see what it can clean" note gets the same button. A failed row leaves Clean safe and the header's sums, and its panel's Run reads "Try again ⌘⏎": a repeat of a known failure takes ⌘Return, never a bare Return. A refused worktree is judged again at once and changes verdict where it stands (grey dot, "uncommitted changes", force command ready behind the red panel). Refused rows keep their place in the list until the popover closes, even once kept; a row forced from an open in-use group and refused stays in that group. On a device the reason column reads "checking again" until its rescan. The header adds "Not cleaned: storefront · feat/x" (the title alone, as the checklist names it, and as every header line names a row: "Cleaning", "Cleaned", "Already gone", "Connection dropped"; Docker rows keep "Docker", and notifications use the full name) (or "3 cleanups not done, show the first") in red, a text button that opens that row.
- **Collapsed groups:** "1 more" or "3 in use" in grey with the hidden total, expanding in place to "Hide 1 more" or "Hide 3 in use", total kept: the line stays where it is and its rows open beneath it, so it never moves under the pointer either way. When nothing is safe or to review, the in-use groups start open. Docker's in-use total leaves out the VM disk, which holds the volumes listed with it.
- **No command:** the panel says "Nothing to run; it shows where the space is" above Close and Show in Finder.
- **Keyboard:** ↑ and ↓ move a highlight through the rows on screen, and the "N more" and "N in use" lines, which Return toggles: the hover tone plus a 1px inset ring in Annotation Grey (6.65:1 on black; the hover tone alone is 1.1:1, too faint to find), scrolling it into view and closing any open panel. The pointer takes over from the keys and drops the ring, but only once it moves: a row scrolled under a still pointer does not take the highlight. Return opens the highlighted row; once a panel is open its Run answers Return (⌘Return on a warning row), and Esc closes it. After Run cleans the highlighted row, the next arrow carries on from its place, and VoiceOver focus moves to the row now there. The popover takes keyboard focus whenever it opens; its own focus ring is off, but every control inside shows the system ring under Full Keyboard Access. VoiceOver hears a warning row's warning and "Command-Return" as Run's hint.

### Command Block
- **Style:** SF Mono 11pt in Command Grey, no background of its own (it sits on the open panel), selectable, wrapping, capped at 120pt with its own scroll.
- **Rule:** it is the literal string that will run, never a paraphrase.

### Header
The balance, written as a ledger sum.
- **Headline** in white, amber (low) or red (critical), with Clean safe at the trailing edge of the same line. Critical adds a warning triangle and reads "6.0 GB free, critically low". A device that does not answer reads "homeserver is unreachable" in red, then its reason in red (when it says more than the heading), then a dim "8.0 GB free when last seen" followed by a "Device settings" text button that opens its Settings page (the button alone when it was never seen); no After Clean safe or Snooze. VoiceOver hears "homeserver is unreachable" once when the shown device drops, and an open checklist closes. The headline names the limit ("under your 40 GB limit") only when no After Clean safe line states it. Problem lines sit right under the headline, 4pt further from the sum than from each other, before the sum they can undermine: a config.json that does not parse adds its red error, a dim "Using defaults until it is fixed" and Open config.json (an unknown key: "Ignored until it is fixed", or, when only its case differs, "config.json: alertBelowGb should be alertBelowGB"); a device's problem line is selectable, and a fix that ends "run: <command>" puts the command on its own line in Mono 12pt, so it never wraps mid-command and copies cleanly.
- **Sum rows:** the Finding Row anatomy at header scale (label 12pt, size 13pt, right-aligned). A filled green dot and "Safe to clean" for this machine; on a Mac, a dim "plus inside Docker's disk" line with no dot, since Docker's prunes free space inside its VM disk and not on the Mac; a ring amber dot and "To review". When only Docker has safe rows, that line becomes "Safe to clean inside Docker's disk" with the green dot.
- **After Clean safe:** only while the machine is under its limit. Under a 1px rule, semibold 13pt, the free space once safe rows are cleaned (Docker's share left out), in the headline's free-space format, with a dim note "above your 40 GB limit" or "still under your 40 GB limit"; the line takes the color that figure would have: white above the limit, amber under it, red under a quarter of it.
- **Checklist:** pressing Clean safe (or ⇧⌘C) adds, under a 1px rule, a segmented Safe / Safe + review switch when there are both safe rows and review rows that lose nothing (the pick is remembered; with nothing safe, review is all it offers and the switch is left out), then one line per row it will run in run order (its verdict dot in the sum's dot column, title, middle-truncated, then its kind as a separate dim 12pt word that never truncates: "cache", "worktree", "node_modules", "Docker", or "inside Docker's disk" on a Mac; size at the trailing edge), indented to the sum's labels and scrolling past 240pt. A dim "Show the 11 commands" opens each command in Command Grey mono under its line, entries 8pt apart. Then `Run ⏎` and Cancel at the checklist's inset, as in a row's panel, with a dim "Runs 11, one at a time" trailing ("Runs 11 on homeserver, one at a time" on a device, as VoiceOver hears Run); VoiceOver lands on Run. Each title carries its full name as a tooltip. Rows inside Docker's disk and 0 MB rows have dim sizes, as in the ledger. Past the cap the scroller shows and a 1px rule marks the cut, which always falls between entries. Rows held back because their last clean failed are named in one dim line above the list ("Left out: Homebrew downloads, its last clean failed"), and with review included, review rows that lose data ("Left out: 2 that lose data; run each from its row"), which never join a batch, and the header's red "Not cleaned" line waits until the checklist closes, so it never reads as this run's result. ↑ and ↓ scroll it an entry at a time while it waits, with no highlight, stopping where it can scroll no further, and Space shows or hides the commands; Esc or Cancel closes it, and so does a scan that changes what it would run (VoiceOver hears "Clean safe closed: a scan changed the list"). While it or a run shows, the list below caps at 200pt, so the popover stays inside a small screen. It is not offered while a run is going, even between a device's rows.
- **Order:** rows that free space on the disk first, Docker's in-VM prunes last, as the ledger orders sections.
- **Running:** the same lines put a status before the size, which dims and stays so the column of amounts holds: green "cleaning", green "done" (the line dims, the word to 70%, about 6:1, so "cleaning" is the one full-strength mark), red "not done", each in the kind word's place beside the title, so the title never re-truncates. "Show the 11 commands" stays where it was and still works; "Stop after this one" takes Run's exact place, so nothing moves under the pointer (a click within a double-click of Run is ignored; ⌘. always stops), on ⌘. rather than Esc so a stray key cannot interrupt a run (once pressed it reads "Stopping after this one" in dim, not disabled grey), VoiceOver focus moving to it as the run starts, back to Clean safe after Cancel or when the run ends (to the headline when Clean safe cannot start again), and a dim "3 of 11" where "Runs 11, one at a time" was. A device running Clean safe reads "cleaning" in green in the strip, picker and Settings sidebar, as the rows do (VoiceOver and the picker menu keep its figure and state: "cleaning, 8.0 GB, low"); the headline and menu bar keep the low color. A dropped connection stops the run ("Cleaned 2 of 11, then the connection to homeserver dropped") and puts the row it was on back to waiting. The header's cleaning and outcome lines wait until the run ends, then read "Cleaned 10 of 11, 23.1 GB, plus 19.4 GB inside Docker's disk" (green "Cleaned all 11, …" only when every row was cleaned, grey otherwise) or "Stopped after 3 of 11, cleaned 18.5 GB". VoiceOver hears the outcome once, not each row.
- Status lines (first scan, cleaned, failed, notifications off, snoozed) stack below the sum, 4pt further from it than from each other, in their signal color; "Cleaning X" is dim, since the row itself shows the green "cleaning". Notifications off ends in an "Open System Settings" text button: "Settings" alone means Hoarder's own window.
- **First scan:** "The first scan takes about a minute", then, as scanners finish, "Checked worktrees and caches, still checking node_modules and Docker". The scanners run side by side, so it names what is done rather than a percentage, and nothing moves on screen. A device's first scan is one call and keeps the first line.
- **Nothing to offer:** with no rows the headline is followed by "Nothing to clean" and the list is left out, so the header meets the footer. With only in-use rows it reads "Nothing safe to clean or to review; the rows below are in use".

### Navigation: Device Strip
- **Up to four machines, each name whole:** equal-width tabs across the top, separated by 1px rules. Device name in Label Strong over its free space as a bare figure ("123 GB", grey; amber when low, red when critical), or "unreachable" in red when SSH does not answer, never a last-known figure. A scan that fails on a device that answers keeps its figure; the header's problem line says what failed, and its rows still run. `Machine.shortStatus` and `statusColor` give the same word and color to the strip, the picker, the menu and the Settings sidebar. A name never truncates in a tab: when any name does not fit its tab whole, the picker is used instead, since names that differ only in the middle (build-west-1.corp…, build-west-2.corp…) would truncate to the same tab. A tooltip names the shortcut ("homeserver, ⌘2").
- **Selected tab:** `open-panel` background and a 1px white rule along its bottom edge, since the fill alone is 1.26:1 on black.
- **Past four machines, or a name too long for a tab (picker):** one line, 12pt horizontal and 8pt vertical padding: the machine shown in 13pt semibold with a small dim chevron, wrapping rather than truncating, then at the trailing edge a summary in words, "2 low · 2 unreachable · 6 machines" (amber, red, dim); the machine count drops first when a long name needs the room. Clicking opens a native menu: each machine with its status in words right-aligned ("8.0 GB, low" in amber, "unreachable" in red, plain figures in secondary label color), the shown machine checked and placed under the pointer, ⌘1 to ⌘9 as key equivalents.
- **Names:** a `.ts.net` or `.local` suffix is dropped for display; the full host stays in Settings' Host row.
- **Keyboard:** ⌘1 to ⌘9 in both forms, menu closed or open. Opened from the keyboard, the menu drops from the picker line rather than from the pointer.

### Navigation: Settings Sidebar
- General, In use, then an uppercase MACHINES overline, then one item per machine with free space trailing in its status color. Selected item gets `open-panel` with a 5pt radius; ↑ and ↓ move between pages, and keep doing so after the add field closes. VoiceOver reads a machine with its status in words ("build-box, 8.0 GB, low"). A long name wraps to a second line rather than truncating. A machine that leaves config.json takes its open page back to General. The machines scroll when they do not fit. A machine that is scanning with a figure already shown reads dim "scanning", This Mac included. Add from tailnet (borderless menu, "Looking for tailnet devices" while it loads) and Add by name sit 16pt below at the machines' 27pt pitch, in Go Green like every Add, lined up with the labels above. Add by name's refusal ("Already added", "Fix config.json first") is red and selectable under the field, which stays open. On a broken config Add by name is grey but still opens, so it can say why; the tailnet menu says "No Linux or Mac peers on the tailnet" when there are none to offer.
- **Pages:** every page opens with a Headline title (General, In use, or the machine's name), then any config.json problem (red, selectable, with Open config.json), then the page's one dim note (General and In use), then its controls. Titles, the MACHINES overline and In use's group headings are headings to VoiceOver. Notifications "Off" is grey, as in the popover. General's footer reads "Saved to" and the path in Mono 12pt. While config.json does not parse, the banner adds "Settings saved in config.json are read-only until then.", only controls that write it are disabled, and disabled text buttons dim to 40%; Test connection, Open System Settings and Open config.json still work. In use opens with one dim line on what In use, Review and Safe do and that the rules are This Mac's, and its groups are separated by 1px rules; a change rescans This Mac. A machine's Status puts the free-space figure on its own line, white when fine and amber or red when low or critical, with platform and scan age dim beneath; an unreachable machine reads "unreachable" in red, a dim "8.0 GB free when last seen" and its problem as a red detail line; Test connection sits in the control column and says "Connected" or "Not connected" once it has run.

### Inputs / Fields
- **Style:** native `roundedBorder` text fields and steppers, small switches. Numbers right-aligned in tabular figures, with the unit in grey after the stepper. Paths and hosts in Mono Field.
- **Behavior:** saves on Return, focus loss or a step; no Save button. An inline add field takes focus when it appears and Escape cancels it; a name it refuses keeps it open with a dim reason under it ("Already added", or "Already listed" for a folder or name already in the list). Each field has a VoiceOver name of its own ("Device host name", "Folder on homeserver"), since its placeholder is only an example. Each page opens scrolled to its top. Every control is named after its setting for VoiceOver, numbers with their unit.

### Menu Bar Label
- A drive symbol and free space ("22G") in the menu bar font, template-rendered so it follows the menu bar. Amber when this Mac or any device that answers is low, naming one low device ("22G · homeserver low"; a dotted host by its first part, "build-east-1 low", an IP whole; cut in the middle past 14 characters) or counting several ("22G · 2 low"); red with a warning triangle when this Mac is critical. Light menu bars get the darker on-light tints.

### Footer
- "Scanned just now" in grey at the leading edge; Snooze 1 day (⌘S), Rescan (⌘R) and a gear menu trailing, all as text buttons at 12pt. The gear menu lists the popover's actions with their shortcuts (Clean safe… ⇧⌘C, Rescan ⌘R, Snooze 1 day ⌘S, each disabled when it does not apply), then Settings ⌘, and Quit (disabled while a cleanup runs, which quitting would cut off part way), so the shortcuts are findable where macOS shows them.

## Do's and Don'ts

### Do:
- **Do** give every new list item the Finding Row anatomy: dot, title, reason, right-aligned size, all text at the 27pt inset.
- **Do** show the exact command, in Command Grey mono, before any Run.
- **Do** color a row's action by its verdict (green, amber, Kept Title grey) and switch it to Stop Red when it forces; keep navigation white or grey.
- **Do** use tabular figures for every number and right-align sizes.
- **Do** keep layouts stable across states: hover, cleaning and confirmation swap content in place without reflowing the row.
- **Do** pair every color signal with a shape or word (dot style, triangle, "unreachable", "cleaning").
- **Do** check new states with `swift run HoarderApp --snapshot` and add a state file under `scripts/screenshots/states/` when the state is worth a README shot.

### Don't:
- **Don't** use green, amber, red or idle grey for anything other than a verdict or status. No brand accent, no decorative color.
- **Don't** add filled or bordered buttons, cards, pills, chips or badges to the popover. Actions are colored text with a padded hit area.
- **Don't** let color be the only difference between two states; verdicts and warnings also differ by shape or wording.
- **Don't** add a fourth surface tone or a shadow to separate content; use a 1px rule line or the open panel tone.
- **Don't** truncate a reason or a command; truncate titles in the middle instead.
