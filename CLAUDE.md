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
| M1 | Skeleton, CI, GitHub repo, signed updater, signing probe | An installed build updates itself from GitHub |
| M2 | Overview, Memory, menu bar | Numbers agree with Activity Monitor |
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
