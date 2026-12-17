# Headroom v1 test plan

Use Swift Testing and SwiftPM with Command Line Tools on macOS 26+. Each row is one case. Run every listed variant independently. Collect coverage with swift test --enable-code-coverage and llvm-cov. Exercise every Core module and target 100% line coverage for cleanup and path checks. Report uncovered branches and blocked checks. Keep failing tests.

## Isolation and protocols

- Give each run a new temporary root containing synthetic home, protected sentinels, fake Trash, installation, staging, preferences and logs. Keep tool output and caches there. Use only invented data. Never enumerate the real home, use system Trash, change permissions outside the fixture, quit real apps, contact services or use production secrets. Remove only the created fixture without following links.
- Require injected dependencies before startup in test builds. Fail on any unexpected operation. No fallback to live services. Exercise real filesystem reads and moves only inside the fixture. Model other mounts and unsupported filesystem features with fakes. Record ordered calls, arguments, identities, errors and before/after trees including file contents.
- FileCatalog supplies directory entries, no-follow metadata, link resolution, ancestor identities, volume and file IDs, link counts, sizes, access errors, ownership and last-opened metadata. TrashMover accepts a reviewed identity and parent handle, revalidates and returns a per-item receipt or error. Inject deterministic barriers before validation and at the move boundary.
- ProcessCatalog supplies snapshots, app/helper ownership, protection status and live instance tokens including PID and start identity. QuitService addresses a specific instance, separates normal and forced requests and reports cancellation, refusal and observed exit. Never implement a test double by forwarding to the OS.
- MetricsSource provides byte counts, footprint availability, pressure, swap, CPU counters and uptime. StartupCatalog supplies login and background records. Clock, Scheduler and HistoryStore control samples, expiry, daily checks and persisted state. ActionPresenter records reviews, confirmations, cancellations and settings links.
- UpdateTransport exposes redirects, status, lengths and streamed chunks. SignatureVerifier uses real ephemeral keys in crypto tests. ArchiveExtractor, BundleInspector, CodeVerifier, AtomicInstaller and Relauncher expose staging, identity checks, exchange, cleanup and restart failures. Use fixture binaries only. A launch harness observes readiness, actions, process counters and self-exit via local pipes.
- For every refusal assert no unauthorized side effect, an actionable reason and unchanged sentinels. For failed installs before exchange assert original bundle hash and path unchanged, no reopen and safe staging cleanup. For denied quits assert zero quit calls. Cases marked * use proposed policy pending decisions below.

## HeadroomCore unit tests

| ID | Milestone | Setup | Action | Expected |
|---|---|---|---|---|
| U01 | M1 | 1.9.0, v1.10.0, 1.10.1, 2.0.0 | Parse, sort and compare with unprefixed equivalents | Numeric order as listed, equal with or without v, render three fields without v |
| U02 | M1 | Empty, 1, 1.2, 1..3, 1.2.3.4, negative, alphabetic, beta and overflowing fields | Parse each | No version and no trap |
| U03 | M1 | GitHub v1.1.0 reply with Headroom-1.1.0.zip, matching .zip.sig and unrelated asset | Decode against installed 1.0.0, 1.1.0 and 1.2.0 | Exact pair offered only to 1.0.0 |
| U04 | M1 | Malformed JSON, nightly tag, absent asset, mismatched version or PixelCap names | Decode each | No installable release |
| U05 | M1 | Replace either asset URL with HTTP, relative URL, github.com.invalid, notgithub.com or github.com@example.invalid | Decode | Reject entire pair |
| U06 | M1 | Ephemeral Ed25519 signature over fixture bytes | Verify base64 with and without final newline, then flip archive or signature bit, substitute key, truncate signature or corrupt key | Only original two encodings pass |
| U07 | M2 | Two instances of one app, nested helper, unrelated app with same display name and orphan helper | Group 10, 20, 5, 7 and 3 MiB respectively | First group 35 MiB, unrelated 7, orphan 3 unassigned, each instance counted once |
| U08 | M2 | Footprint 12 MiB, resident 90 MiB, helper footprint missing with fallback 8 MiB | Aggregate then remove fallback too | 20 MiB marked estimated, then incomplete with unknown helper, never exact 102 MiB or invented zero |
| U09* | M2 | 0, 1, 1,000,000, 1,048,576 and 1,073,741,824 bytes | Format RAM, swap, app and disk values | Correct base and labels, e.g. 1,048,576 B = 1 MiB, 1,000,000 B = 1 MB, no double conversion |
| U10 | M2 | CPU snapshots with busy delta 30 and idle delta 70, then unchanged or reset counters | Compute utilization | 30%, then unavailable or resampled, no negative, infinity or NaN |
| U11 | M2 | Low free RAM with normal pressure and stable swap, then critical pressure with rising swap and four eligible suggestions | Rank overview actions | No warning from free RAM alone, critical state explained, at most three distinct justified actions, no purge |
| U12 | M3 | Known date, absent metadata and denied metadata | Build app rows | Known date preserved, both missing values say “Unknown”, never “Never” or epoch |
| U13 | M3 | Present startup target, confirmed missing target and inaccessible target | Classify login and background records | Present, broken and unknown distinguished, denied access does not prove orphan status |
| U14 | M3 | Empty volume, zero available bytes, zero capacity and unavailable capacity | Compute usage | 0% used for empty nonzero volume, 100% for full, unknown for invalid inputs |
| U15 | M3 | Recognized cache, developer leftovers, documents, photos, downloads, app data, unknown directory | Classify and build selection | Only eligible allowlisted items may default on, other visible items unselected, reasons match policy |
| U16 | M4 | Approved Caches root and known child | Evaluate child, root itself, sibling Caches-old, Caches2, parent traversal and absolute outside path | Only verified strict descendant accepted |
| U17* | M4 | Differently cased and NFC/NFD root names on simulated sensitive and insensitive volumes, plus lookalike letters | Compare resolved ancestry with trusted IDs | Equivalent spellings qualify only if same trusted objects, distinct IDs rejected even when strings compare equal |
| U18* | M4 | Leaf link, intermediate link, chain escaping root, dangling link and cycle | Resolve proposed targets | No escaped move, no recursion hang, reject link-bearing candidates even for internal links under proposed policy |
| U19* | M4 | Regular file with second hard link in protected tree, same file ID on another volume, nested mount | Authorize each | Reject multiply linked file and volume changes, never rely on file ID alone |
| U20 | M4 | Keychains, ~/.ssh, ~/.gnupg, credential stores, Mail, Messages, Photos library, browser profile, Group Containers, iCloud Drive and other cloud folders, and OS-owned entries inside proposed tree | Evaluate each and enclosing directory | Neither direct nor enclosing move allowed, even with explicit selection |
| U21 | M4 | Reviewed file with changed file ID, parent ID, volume, size, type or unreadable identity | Revalidate one change at a time | Stale approval rejected, fresh review required |
| U22 | M4 | Self, OS process, protected service, unknown owner and ordinary user app | Compute normal and force eligibility | Only verified ordinary app eligible for either action |
| U23* | M4 | Selected directory, duplicate child, sibling with identical display name and separate ID | Build move plan | No duplicate moves or bytes, distinct sibling retained, no unreviewed descendants included |

## Application tests with fakes

Drive view models and render SwiftUI screens in a hosting view with injected fixtures. Assert visible text, enabled actions and service traces. For updates start with installed 1.0.0 and valid signed 1.1.0 unless overridden.

| ID | Milestone | Setup | Action | Expected |
|---|---|---|---|---|
| A01 | M1 | Fake clock, packaged feed and valid release | Launch, advance 23 h then 1 h without clicking | One launch check and one daily check, Update visible, no asset download or install |
| A02 | M1 | Missing config, feed 404, 500, malformed reply and timeout | Check each then retry with valid configured feed | Missing config makes no request, 404 means no release, failures recover without install |
| A03* | M1 | Feed, signature and archive limits 1,000,000, 4,000 and 50,000,000 bytes | Stream exactly limit then limit + 1 with absent, understated or excessive declared size | Exact limit passes size gate, excessive header rejected before body, excess stream stopped at first extra byte |
| A04* | M1 | Off-host feed or redirect to HTTP, unrelated host or deceptive host during each fetch | Check or install | No request to denied destination, approved GitHub asset redirects alone allowed |
| A05 | M1 | Tampered zip, signature from other key or missing signature asset | Click Update | Failure before extraction, no code check or exchange |
| A06 | M1 | Validly signed archive with wrong bundle ID, absent plist, old/equal version, newer version different from tag, invalid code signature, or valid signature from a different signer than the pinned designated requirement | Install each | Every variant rejected before exchange |
| A07 | M1 | Valid offer then installed version becomes 1.2.0 | Click stale offer | No downgrade, recheck actual installed version |
| A08 | M1 | Interrupt signature or archive stream, cancel after staging, fail write with full disk, fail extraction or deny exchange | Install each then retry fault-free | Original intact after failure, no privileged prompt, retry succeeds once |
| A09* | M1 | Signed fixture with traversal, escaping symlink, missing expected app or expanded size over configured cap | Extract in isolated fake filesystem | Reject without external write, activation or unbounded expansion |
| A10* | M1 | Exchange unsupported, then simulate interruption immediately before and after supported exchange | Restart fixture installer | Unsupported leaves original in place, interruption leaves complete old or complete new bundle respectively, never missing path |
| A11 | M1 | Valid update, delayed transport, installation path containing spaces and quotes | Double-click Update, complete requests | One verification sequence, same-volume staging, single atomic exchange, one reopen of exact path after simulated exit |
| A12* | M1 | Relaunch helper fails to start or open fails after exchange | Install and inspect recovery | No silent success, previous version recoverable per agreed rollback contract |
| A13 | M2 | Synthetic metrics, uptime, disk and memory pressure transitions | Render Overview, Memory and menu, advance samples, invoke menu dashboard action | Matching values and pressure labels, history in time order, dashboard opens, no scan |
| A14 | M2 | Missing footprint, unavailable swap and denied process details | Render Memory and Overview | Estimate and unavailable labels visible, no misleading precise total or unsafe action |
| A15 | M3 | Login and background fixtures with missing and inaccessible targets | Open Startup and follow instructions | Correct status and settings destination, no mutation, authentication or automatic disabling |
| A16 | M3 | Known cache, developer artifacts, large old file, hidden file and names with newline, emoji or leading dash | Open Storage then click Scan | No earlier enumeration, eligible entries and byte totals match fixture, names distinguishable, no command interpretation or writes |
| A17 | M3 | Readable 30 B sibling, denied subtree and disappearing file | Scan then grant fake access to 20 B subtree and rescan | First shows 30 B known and incomplete coverage, no fabricated unreadable size, second 50 B without duplication |
| A18 | M3 | Two same-name bundles in different locations with known sizes and one missing date | Scan Apps and inspect details | Separate paths, correct sizes, unknown date explicit, all M3 screens read-only |
| A19 | M4 | Two eligible cache entries and one unknown item | Preview, cancel, reopen, deselect one and confirm | Exact paths, sizes and reasons shown before action, only confirmed eligible entry moved, Trash delay explained, no empty or delete call |
| A20 | M4 | Approved file and protected sentinel | After scan replace leaf or parent with escaping symlink, different same-size file or new directory before confirmation | Fresh checks reject substitutions, no original or replacement moved |
| A21 | M4 | Pause after last path check in TrashMover fake | Exchange parent or leaf for protected target before actual move | Identity-bound move refuses substitution, sentinel intact. A path-only implementation cannot prove this guarantee |
| A22* | M4 | Reviewed directory containing approved files | Add protected child, unknown file or nested mount after preview, or deny child inspection | Entire directory withheld, no implicit new selection, explain need to rescan |
| A23 | M4 | Approved items 10, 20 and 30 B, middle move denied | Confirm batch, then explicitly retry failed item after restoring access | Two receipts totaling 40 B moved, 20 B failure named, no free-space claim, retry moves only failed item once |
| A24 | M4 | Full destination, unavailable Trash on secondary volume or source vanished | Confirm each | No fallback deletion or copy-and-delete, correct per-item error, no success credit or admin request |
| A25* | M4 | Cache owner already running, helper alone running, unknown status or app starts after first of two moves | Preview and confirm where enabled | Recheck owner before every move, skip active or uncertain owner, keep earlier receipt, never auto-quit |
| A26* | M4 | Two apps with similar names, owned cache, shared data and protected leftovers | Review uninstall, cancel, then approve only stopped bundle and one verified cache | Separate leftover choices with sizes and reasons, only two approved moves, shared and protected items untouched |
| A27* | M4 | Running bundle or bundle move fails before leftovers | Confirm uninstall | No removal of active app or dependent leftovers, error identifies blocker |
| A28 | M4 | Fake editor with unsaved work | Review target and reason, request Quit, simulate save dialog, wait, then cancel save | One polite request, still shown running, no force, cache cleanup or claimed exit |
| A29 | M4 | Fake editor accepts save but exit notification delayed | Request Quit, save, then deliver exit | Pending until confirmed exit, refresh only intended instance, no duplicate request |
| A30 | M4 | Hung fake editor | Let normal quit time out, open Force Quit, cancel, reopen and explicitly confirm | No escalation on timeout or cancel, clear loss warning, one force request only after separate confirmation |
| A31 | M4 | Protected processes and Headroom in fake list | Inspect both controls then invoke stale normal and force handlers directly | Neither action offered, both handlers refuse even if UI bypassed |
| A32 | M4 | Selected PID exits and is reused by another app or same bundle with new start token | Replace before polite request, during force confirmation and at service dispatch | No request reaches new instance, stale selection cleared, fresh review required |
| A33 | M4 | App becomes protected, exits or cannot be identified while confirmation open | Confirm each quit mode | Revalidate protection and liveness, no signal or request, refresh status |
| A34 | M5 | Network and process spies across all screens, scans, actions and failure paths | Exercise with synthetic sensitive paths and app names | Only updater accesses approved endpoints, no owner data in requests or exported diagnostics, no purge or elevation |

## Launched-app checks

Launch a temporary copy directly with isolated storage, fake data and no network. Use a test-only entry point and scripted actions with a readiness handshake. Have the fixture exit itself. No XCUITest, global UI scripting or real process termination. Use release optimization without coverage for performance.

| ID | Milestone | Setup | Action | Expected |
|---|---|---|---|---|
| L01 | M1 | Two locally signed disposable builds, ephemeral update key and local transport fake | Launch older fixture, trigger Update, observe self-exit and new readiness | Real verification and exchange, new process reports exact new version and original installation path once |
| L02 | M2 | Dashboard closed, pressure fixture changes | Invoke menu action twice, close window, advance clock | One dashboard, updated pressure, menu remains available, no disk scan |
| L03 | M3 | Temporary mixed tree with known hashes and fake access denials | Launch, wait, trigger one scan and revisit Storage | Zero idle scans, one requested scan, complete readable inventory and unchanged tree |
| L04 | M4 | Fixture Trash adapter and recorded fake processes | Script cancel then confirm one cache move and polite quit | Only approved fixture moves, one fake quit, untouched sentinels, no system adapters invoked |
| L05* | M5 | Optimized build, window closed, normal sampling, no scan, 60 s warmup | Sample cumulative user + system CPU and physical footprint each second for 300 s, repeat after fixture scan settles | Each run averages below 1% of one core using 100 × CPU seconds / elapsed seconds, every footprint sample below 100,000,000 B, no unsolicited scan |
| L06 | M5 | Temporary release package and isolated inspection harness | Launch harness to inspect packaged metadata and test override availability without invoking live services | Expected Headroom ID, feed and public key, no private key, fake transport override or automation backdoor in distributable |

## Owner checklist

Use only disposable fixtures. Record pass/fail locally without personal screenshots. Infrastructure and permission experiments outside this boundary need a separate decision.

| ID | Milestone | Setup | Action | Expected |
|---|---|---|---|---|
| O01 | M1 | Temporary signed fixture pair with local update source | Observe launch, click Update once and inspect reopened About screen | No automatic install, correct new version, one reopened window |
| O02* | M2 | Fixture process reporting its own live metrics, Activity Monitor filtered to that process | Compare simultaneous memory readings and system pressure over three stable samples | Matching pressure and comparable quantities within agreed tolerance, record unit and sampling differences only |
| O03 | M4 | Fake unsaved editor, its active cache and two stopped-app caches with one denied item | Cancel save, cancel force, then review and confirm cache batch | Editor survives, active cache skipped, failures distinct from moved items, Trash delay clear |
| O04 | M5 | Fixture dashboard, keyboard, VoiceOver and increased contrast | Navigate each screen, menu, alerts and cancel controls | Logical focus, spoken names, units and states, visible focus, no color-only warnings or accidental confirmation |

## Decisions and limits

- M1 live GitHub delivery, local `make release` publication, secret custody and Full Disk Access retention cannot be established by isolated tests. The signing probe changes system privacy state. Separately authorize a disposable environment and compare ad-hoc versus stable signatures across upgrades before claiming retention. No paid certificate assumed.
- PixelCap's two-rename fallback violates one-step replacement and risks losing the parked original if restoration fails and staging is cleaned. Require atomic exchange or refuse. Define the commit point, backup lifetime and recovery after crash or failed reopen. “Any failure” cannot guarantee an unchanged installation after arbitrary interruption.
- Confirm Headroom asset names, ID, key, approved GitHub redirect hosts, inherited download caps and expanded-size limit. PixelCap checks initial asset hosts but only HTTPS for the feed. Redirect behavior needs explicit enforcement. Strict code verification alone does not pin a signing identity.
- Specify allowed roots, protected ownership, unknown-item eligibility, helper liveness, hard links, internal links, mount boundaries and uninstall dependencies. Proposed defaults fail closed. A final pathname check alone leaves a race before Trash or PID dispatch. Require implementation review of identity guarantees. Fakes cannot establish real OS atomicity or prevent a concurrent app launch.
- Define RAM formula, fallback metric, grouping attribution, display units, history interval, large/old thresholds, recommendation rules and Activity Monitor tolerance. Summed footprints need not equal system usage. Unreadable bytes may be unknowable. Moving to Trash does not guarantee eventual byte recovery with shared storage.
- Confirm budget sampling window, MB base, peak versus average footprint and background workload. L05 measures fixture overhead with real process counters. Live system adapter costs and real Trash, quit, save-dialog and privacy behavior remain unproven under isolation.
