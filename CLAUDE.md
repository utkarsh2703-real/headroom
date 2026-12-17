# Headroom: build spec v1

Headroom is a native macOS dashboard that shows what is using the Mac's memory, CPU and disk, says what is unnecessary and why, and helps the owner clear it safely.

This file is the single source of truth. If it is unclear or wrong, stop and ask.

## 1. Who does what

| Who | Does |
|---|---|
| **Claude** (main chat) | Plans, writes briefs, checks every report against the code, merges, reports to the owner |
| **ChatGPT** (`codex`) | Visual design, copy, and the test plan |
| **Antigravity** (`antigravity`) | All app code, the tests written from ChatGPT's plan, and the test runs |
| **Owner** | Approves the design and each milestone |

- ChatGPT agents always run `gpt-6.3-astra` with reasoning effort **medium** (default) or **low** (simple tasks). Never high or above, even for design. (Owner's instruction, 2026-12-17.)
- Claude sends work with `delegate_task`. Code work gets its own worktree. Delegates may use their own subagents when the brief says so.
- Treat a report as a claim. Claude reruns the tests and reads the risky code (deleting, quitting, updating) before accepting it.
- Claude writes no app code except small review fixes.

## 2. Saving tokens

1. One milestone at a time. Stop and report after each one.
2. Briefs name the spec section and the files. They don't paste the spec or the chat.
3. Once code exists, use Graphify (`.claude/skills/graphify/SKILL.md`) to find things before opening large files.
4. Follow `.claude/skills/ponytail/SKILL.md`: the smallest complete change. This file wins where they differ.
5. Delegates return at most 30 lines: what changed, test output, what is unproven.
6. Two failed attempts at the same problem: stop and tell the owner.
7. Before starting agents or a milestone, run `ai-usage` (T3's latest reading of every provider's limits). Report it with tokens used at the end of each milestone.
8. If a weekly limit would pass 80%, or a 5-hour limit 90%, pause and ask the owner before starting more work on that provider. Prefer the provider with the most room for work any of them could do, such as reviews.

## 3. Safety rules (non-negotiable)

1. **Nothing is removed or quit without a click.** Show the exact items, sizes and reason first.
2. **Trash, never permanent deletion.** Headroom never empties the Trash. Space comes back only when the owner empties it, and the app says so.
3. **Clean from an allowlist** of known locations. Anything unrecognised is shown, never preselected.
4. Never preselect documents, photos, downloads or app data.
5. A fixed denylist that no setting or click overrides: Keychains, `~/.ssh`, `~/.gnupg`, password and credential stores, Mail, Messages, Photos libraries, browser profiles, `Group Containers`, iCloud Drive and other cloud folders, and anything owned by macOS.
6. Bind each approved item to its file identity (volume, file ID, parent), not just its path. Recheck that identity with no-follow checks at the moment of the move, and refuse anything that changed or left its allowed folder.
7. Quit apps politely, so they can ask to save. Force quit is a separate, confirmed action. Never offer to quit system processes or Headroom itself.
8. Don't clean an app's cache while it is running.
9. **Be honest about memory.** macOS uses spare RAM as cache on purpose. Judge by memory pressure and swap, not "free" RAM. No fake "boost" button and no `purge`.
10. Everything stays on this Mac. The only network requests are the updater's, to GitHub.
11. No administrator password in v1. If something needs one, explain how to do it by hand.

## 4. Version 1

| Screen | Contents |
|---|---|
| **Overview** | Memory pressure, RAM, swap, CPU, disk, uptime, and up to three suggestions worth acting on |
| **Memory** | Usage grouped by app with helpers included, history, and Quit |
| **Startup** | Login and background items, which are broken or left behind, and how to turn them off |
| **Storage** | Known caches and developer leftovers, large and old files, and space it could not read |
| **Apps** | Size, last opened (or "unknown", never "never"), and uninstall to Trash with leftovers listed |
| **Menu bar** | Pressure at a glance, and a way into the dashboard |
| **Update** | Button shown when a newer version exists |

Memory per app uses physical footprint, not resident size, which counts shared memory more than once. Where footprint can't be read, label the number as an estimate.

Headroom must be light. Budgets: under 1% average CPU and 100 MB footprint with the window closed. Scans run only when asked.

**Cleaning verdicts** come from `Docs/RESEARCH.md` (sources cited there): *Safe to offer*, *Offer with warning*, *Explain only* (open the owning app or setting), *Never*. One change from the research: a user LaunchAgent in `~/Library/LaunchAgents` whose program no longer exists is *Offer with warning*.

**Bold mode** (owner's decision, 2026-12-17): a setting, off by default, that the owner turns on in Settings. It turns *Explain only* items that a normal app can move (Trash column Y or P in the research) into *Offer with warning*, each with its own warning. Everything is still unchecked, still goes to the Trash, and still needs the owner's click per item. *Never* items and the fixed denylist stay off-limits in every mode.

Out of scope for v1: antivirus, duplicate photos, automatic cleaning, other Macs, App Store.

## 5. Architecture

Swift 6 package, SwiftUI, **macOS 26 or later** (for Liquid Glass), no third-party dependencies, buildable with Command Line Tools alone. Liquid Glass needs Command Line Tools with the macOS 26 SDK or later. Checking and, if needed, updating them is M1's first step, and the owner installs them.

**Liquid Glass:** glass for navigation and controls (sidebar, toolbar, buttons, menu bar popover, sheets), solid surfaces for numbers, lists and charts. Never glass on glass. Under Reduce Transparency, use the solid fallbacks. Release builds use the Hardened Runtime (`codesign --options runtime`) with no entitlements that allow injecting code.

- `HeadroomCore`: pure logic. Grouping, suggestions, cleanup rules, path checks, version checks.
- `Headroom`: UI and system access, behind small protocols so tests use fakes.

### Updater

Reuse the owner's PixelCap updater (`../pixelcap`: `Updater.swift`, `Update.swift`, `make-update.sh`, `sign-update.swift`, spec §5.6). Headroom gets its own key and bundle ID.

- Every push to `main` becomes a release: once CI passes on it, Claude runs `make release` on the owner's Mac, which publishes the next version. Unfinished work stays on branches.
- **Releases are built and signed on the owner's Mac** (`make release`), never in CI. The update key and any code-signing certificate stay in the owner's Keychain, never in GitHub secrets. CI only builds and tests, with `permissions: contents: read` and actions pinned to a full commit SHA.
- The app checks at launch and daily, then shows **Update**. Nothing installs until it is clicked.
- Order: download to a private (0700) folder on the app's own volume, verify the Ed25519 signature over the raw bytes, only then unpack. Then check bundle ID, a strictly newer version that matches the release, and the code signature against Headroom's pinned designated requirement. Then swap in one step and reopen. Any failure before the swap leaves the installed app alone. After the swap the new version stays; if it doesn't reopen, Headroom says so and links the previous release.
- Unlike PixelCap, never fall back to two renames: if the one-step swap (`RENAME_SWAP`) isn't supported, refuse and say so. PixelCap's fallback parks the old app in a temporary folder that is deleted afterwards, so a double failure loses the app.
- Redirects must stay on GitHub hosts over https. Cap the unpacked size, and reject archives with paths or links that leave their folder.

**Owner probes in M1** (manual, outside the isolated tests): a real update from GitHub, and Full Disk Access. macOS ties Full Disk Access to an app's code signature, so an ad-hoc signed app may lose it on every update. Test whether one stable signing certificate keeps it. Ask before anything that costs money.

## 6. Testing

ChatGPT writes the plan. Antigravity writes and runs the tests. Claude reruns them. The plan is `Tests/TEST_PLAN.md`; cases marked * follow a proposed policy that Claude settles before the milestone that needs it.

- **Unit:** all of `HeadroomCore`, aiming for 100% line coverage of cleanup rules and path checks.
- **Application:** view models and screens with fake data, plus launching the built app and checking it stays within budget. XCUITest needs full Xcode, so it isn't assumed.
- **Hostile cases:** symlinks out of an allowed folder, files that change mid-scan, unreadable folders, running apps, odd names, empty and full disks, tampered or older updates.
- **Tests only touch temporary folders they create.** They never clean the real home folder or quit real apps.
- Never delete or weaken a test to make it pass.

## 7. Milestones

| # | Work | Done when |
|---|---|---|
| M0 | ChatGPT: design of all screens, and the test plan | Done: owner approved `Design/` (mockup.html, DESIGN.md) on 2026-12-17, including the mountain look, one suggestion at a time, and leftovers kept by default |
| M1 | Skeleton, CI, GitHub repo, signed updater, signing probe | Shipped as v0.1.0 (2026-12-17). Owner probes still open, see §10 |
| M2 | Overview, Memory, menu bar | Shipped as v0.1.1 (2026-12-17). Memory used within 0.21% of vm_stat |
| M3 | Startup, Storage, Apps, read-only | Scan is correct and deletes nothing |
| M4 | Quit, clean and uninstall to Trash | Hostile cases pass and Claude has reviewed every removal path |
| M5 | Accessibility, performance, security review, v1.0.0 | Owner's hands-on check passes |

## 8. Git, privacy and security

Public GitHub repo. Clear commits. Merge to `main` only when tests pass.

**Nothing personal goes public:** no real email, full name, home folder path, installed app list, scan result or screenshot of the owner's Mac. Use invented data in tests, mockups and docs.

Every push passes two checks:

1. **Automatic:** `.githooks/pre-push` blocks personal details, real email addresses and keys. Never bypass it with `--no-verify`. Stage files by name, never `git add -A` or `git add .`, so agents' scratch files can't slip in. A new clone needs `git config core.hooksPath .githooks`, the GitHub noreply address as `user.email`, and the owner's patterns in `headroom.private`.
2. **Security subagent:** Claude starts a read-only Antigravity reviewer in the background on the exact commits to be pushed. It looks for personal data, secrets, unsafe deletion, updater weaknesses, unexpected network requests and workflow permissions. Claude confirms each finding in the code. Because a push to `main` becomes an update, real findings are fixed before that push.

Merge locally and push. GitHub's merge button can write the owner's real email into the merge commit.

## 9. M2 plan: Overview, Memory and menu bar (decisions settled by Claude, 2026-12-17)

Build exactly what `Design/DESIGN.md` and `Design/mockup.html` show for Overview, Memory and the menu bar popover, with live data. Sources and caveats are in `Docs/RESEARCH.md` part B. Read-only: no Quit button yet (M4), no storage scan (M3).

**Readings** (all behind protocols, so tests use fakes)

| Reading | Source | Notes |
|---|---|---|
| Pressure | `kern.memorystatus_vm_pressure_level` (1 normal, 2 warning, 4 critical) plus `DispatchSource.makeMemoryPressureSource` for changes | Anything else reads "unavailable", never a guess |
| Memory used | `host_statistics64(HOST_VM_INFO64)`: (internal − purgeable + wired + compressor pages) × page size | Activity Monitor's "Memory Used". Must agree within 5% |
| Swap | `sysctlbyname("vm.swapusage")` → `xsw_usage.xsu_used`; swap-ins/outs per second from VM counters | Counter going backwards resets the rate |
| CPU | `host_statistics(HOST_CPU_LOAD_INFO)` tick deltas | First sample and counter resets read "unavailable" |
| Disk | `volumeTotalCapacity` and `volumeAvailableCapacityForImportantUsage` of the home volume | |
| Per app | `proc_pid_rusage(RUSAGE_INFO_V4).ri_phys_footprint` | Helpers grouped into their app when their executable lives inside that app's bundle (`proc_pidpath`). Others stay separate. Unreadable processes are counted and shown as "unknown", never 0 |

**Sampling and cost:** every 2 s while the window is open, every 10 s otherwise, on a utility-QoS queue. One hour of history in memory only, never on disk. With the window closed: under 1% average CPU and 100 MB footprint (the window-open M1 build measured 112 MB).

**Display:** bytes as GB/MB with `ByteCountFormatter(.memory)`, `monospacedDigit()`. The verdict and copy are DESIGN.md's, chosen only from real readings. Swap wording says the observed interval ("past hour" only after an hour of samples, else "Collecting history…").

**Suggestions in M2:** memory only (Review open apps when pressure is warning or critical). Growth: an app is flagged only when its footprint has risen for 30 min, by at least 500 MB and to at least twice its first sample, while it kept the same PID and start time. Say "since Headroom started watching", never "since launch".

**Tests (from TEST_PLAN.md):** U07–U11, A13, A14, L02, plus fixture tests for each formula. Render each screen with fixed sample data in light, dark and Reduce Transparency with `ImageRenderer` and save PNGs to `.build/screens/` (git-ignored) so Claude can compare them with the mockup.

**Owner check (O02):** with Activity Monitor open, memory used, swap and pressure agree.

## 10. Status and handoff (read this first in a new chat)

**Done:** M0 (design, test plan, research) and M1, shipped as v0.1.0: SwiftPM app for macOS 26+, Liquid Glass shell with five placeholder sections, MenuBarExtra, the signed self-updater, CI on `macos-26`, `make release`. 25 tests; HeadroomCore line coverage about 95%.

**Also done:** M2, shipped as v0.1.1 (commit 04827b5): live Overview, Memory and menu bar panel, the app icon, and growth and pressure suggestions. 44 tests. The security review caught `proc_listallpids` being read as bytes (it returns a count, so only ~1/10 of processes were seen); fixed, with a live regression test.

**Next:** M3 (Startup, Storage, Apps, read-only). ChatGPT writes the M3 plan at medium effort, Claude settles the decisions into a §11 here, and Antigravity builds on a branch `m3` (thought_level high).

**Every change goes through this loop:**
1. Antigravity builds on a branch. Claude reviews the risky code and reruns `make test` three times.
2. A read-only security review by a separate agent (medium or low effort), and its findings confirmed in the code.
3. Push the branch and wait for CI. Then fast-forward `main`, push, wait for CI on `main`, and run `make release` (it refuses unless `main` is clean, matches origin and passed CI).
4. Before each run of agents, check `ai-usage`. Report usage at each milestone.

**Where things are:** spec in this file, design in `Design/`, test plan in `Tests/TEST_PLAN.md`, storage and memory research in `Docs/RESEARCH.md`. Release signing: the update key is in the owner's login Keychain (service "Headroom update key"). The app is signed ad hoc until the owner creates the "Headroom Local Signing" certificate.

**Open owner probes from M1:**
- Install v0.1.0 in /Applications (not installed as of 2026-12-17) and confirm it offers **Update** to v0.1.1 and reopens.
- Create the "Headroom Local Signing" certificate (Keychain Access → Certificate Assistant → Create a Certificate: Self Signed Root, Code Signing, login keychain). Then pin its leaf hash in `HeadroomCodeRequirement` and check that Full Disk Access survives an update.

**Known limits:** full Xcode isn't installed, so there's no XCUITest (use SwiftPM and `ImageRenderer`). The Command Line Tools lack the `@State` macro, so views use `@Observable` models. T3 delegates from a scratch chat can't use worktrees, so agents work on a branch in this folder, one at a time.
