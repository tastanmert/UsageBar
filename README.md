# UsageBar

UsageBar is a macOS menu bar app that shows the usage limits of your Claude and OpenAI Codex subscriptions, and of Google Gemini and ElevenLabs if you add them. It lists every account on your Mac with its 5-hour, weekly and top-model windows, pools them into one budget per provider, and starts new Claude Code and Codex sessions on the account with the most quota left.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/panel-dark.png">
    <img src="assets/panel-light.png" width="560" alt="The UsageBar panel: one card per Claude, Codex and Gemini account, each with its limits and the time to the next reset, on Liquid Glass">
  </picture>
</p>

It is free, open source and native (Swift, SwiftUI and AppKit, with a Rust core for reading conversation transcripts). Usage is read through the official `claude` and `codex` command line tools (Google's `agy` for Gemini), on your own paid subscriptions.

## What it does

- **Every account side by side.** Each Claude and Codex login gets a card with its 5-hour, weekly and top-model windows, the time each one resets, and its credits. The panel picks its own columns until you arrange them, so the cards fill it whatever the number of accounts.
- **One notch per limit.** The notch on a limit's line marks how much time is left before it resets. Fill past the notch means you are spending slower than the clock; fill short of it, and the notch takes your colour.
- **Your own panel.** The Customize button changes the colour and how a limit is drawn (notch, segments or numbers), hides an account from the panel, and lets you drag the cards where you want them, in as many columns as you choose. Automatic keeps one provider's accounts under each other.
- **Google Gemini.** Add it in Settings > Accounts to see each model group's 5-hour and weekly limits, your AI credits and, with Google's `colab` CLI signed in to the same account, your Colab compute units. Connect Google Flow on the card to add your Flow credits and the time until they renew. It needs the Antigravity CLI (`agy`) 1.5.22 or later and covers the one Google account that CLI is signed in to.
- **ElevenLabs credits.** Paste an API key in Settings > Accounts to see the credits left in your ElevenLabs plan, the time until they reset and any extra usage billed. Read access to User (`user_read`) is the only permission the key needs.
- **Menu bar mark.** An icon, the tightest limit, or the accounts and windows you pick, in Settings > General.
- **Refresh.** Every 2, 5, 15 or 30 minutes, in Settings > General, for every provider and balance. Reading stops while the Mac sleeps or is offline and picks up again by itself.
- **Pools and an advisor.** `usagebar status` pools the accounts of one provider, estimates how long the pool lasts at your recent pace, and says whether that pace calls for another account.
- **Smart launch.** `usagebar claude` and `usagebar codex` start a session on the account whose quota lasts best right now, weighing reset times as well as remaining percent. Each provider can be set to Smart, Manual (you pin an account) or Off. The session opens with the permissions, model and start Claude Code or Codex would use by itself; add a flag such as `--continue` to change that.
- **Handoff.** When an account hits its cap mid-conversation, the same conversation resumes on the next best account. Claude Code normally stops to ask before a conversation continues on another login; UsageBar switches that question off for a session it moved itself. A conversation you resume by hand still asks. With two or more Claude accounts, Settings > Advanced sets how much quota is left when it moves.
- **Waiting dot.** A red dot in the menu bar shows when a session started through UsageBar is waiting on you.
- **Usage tab.** Cost and tokens per project, model and provider, read from the CLIs' local transcripts and priced at Anthropic list prices. Working folders are grouped into their projects (subfolders, worktrees and moved folders join their project). Codex tokens are counted but not priced.
- **Reset credits.** Banked rate-limit resets are shown on the account, and using one always asks for confirmation first.
- **Login health.** Accounts that are signed out or close to login expiry are flagged, with a shortcut to sign in again.
- **Limit alerts.** A notification when any account's 5-hour, weekly or top-model window passes your threshold (75, 90 or 95%), another when it is used up, and one a day before a weekly window resets with half of it unused. Settings > Notifications.
- **Service status.** When status.claude.com or status.openai.com reports an incident, the panel says so in one line that links to the page, and a notification says when it starts.
- **Desktop widget.** Small, medium and large widgets with each account's 5-hour and weekly windows.
- **Shortcut and keep awake.** Record any key combination in Settings > General to open the panel from anywhere, and the Mac can be kept from idle sleep while a session started through UsageBar is working.
- **Copy as image.** The copy button in the panel puts a picture of your accounts on the clipboard.

## Install

With Homebrew:

```sh
brew tap tastanmert/tap
brew trust tastanmert/tap
brew install --cask usagebar
```

Or by hand:

1. Download the latest `UsageBar-<version>.dmg` from [GitHub Releases](https://github.com/tastanmert/UsageBar/releases/latest).
2. Open the DMG and drag UsageBar into Applications.
3. Launch UsageBar. It lives in the menu bar and has no Dock icon.

Requires macOS 14 or later, Apple Silicon or Intel.

### Updates

UsageBar checks for new versions on its own and installs them in the background. You can turn that off, or check by hand, in Settings > Advanced. You never need to download a DMG again after the first install.

## First run

UsageBar needs Claude Code and/or the Codex CLI. If neither is installed, the first-run window offers to install one and walks you through signing in.

Accounts come from two places:

- **Existing logins.** UsageBar looks for Claude Code config folders matching `~/.claude*` and for Codex installs under `~/.codex*`, and shows each login it finds.
- **Add an account.** In Settings > Accounts, choose Add an account. UsageBar creates the next numbered config folder (for example `~/.claude2`) and opens the provider's own sign-in page in your browser. You can have the new account link to your main account's instructions, skills, hooks, agents, settings and conversation history. Sign-in details are never shared. From a terminal, `usagebar add claude` or `usagebar add codex` does the same.

## Integrations

Settings > Advanced installs all of it with one click. Details lists the pieces, each of which can be installed or removed on its own.

| Row | What it installs |
| --- | --- |
| Command line tool | Links the bundled `usagebar` command into `/usr/local/bin`. macOS asks for your password if that folder needs it. |
| MCP, skill and command | A skill that teaches Claude Code to answer quota questions, the `/usagebar` command, and an MCP server for account and model pickers. |
| Claude Code status line | Shows the active account, model and effort under each Claude Code session, and optionally the quota bars. An existing custom status line keeps running and is restored on removal. |
| Claude Code hooks | The session start and limit events handoff uses, the low-quota warning, and the waiting signal behind the menu bar dot. |
| Codex | Codex hooks for working and idle states. Review them in Codex `/hooks`. |
| CLI shims | Small shims so a bare `claude` or `codex` follows your launch policy. |

Hook rows leave whatever you already registered on the same event in place, and removal takes out only UsageBar's own entries.

## Command line

The `usagebar` command reads a local snapshot written by the app, so any number of terminals cost no extra usage reads.

```sh
usagebar status               # accounts, windows, resets
usagebar status --json        # the same, machine readable
usagebar claude               # start Claude Code on the best account
usagebar claude -w feature    # start in a git worktree named feature
usagebar codex                # start Codex on the best account
usagebar resume               # move this directory's latest conversation to another account
usagebar account <name>       # move the current session to another account
usagebar model <model>        # pin the current conversation to a model
usagebar add claude           # sign in one more account
usagebar cost                 # token and spend totals (add --json)
usagebar reload               # restart supervised sessions at their next quiet moment
usagebar session send "text" --session <pid>
usagebar update
usagebar help
```

Run `usagebar help` for the full list. Optional aliases:

```sh
alias c='usagebar claude'
alias cc='usagebar claude --continue'
```

## Build from source

You need Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and a Rust toolchain (`rustup` picks the version pinned in `rust/rust-toolchain.toml`).

```sh
brew install xcodegen
git clone https://github.com/tastanmert/usagebar && cd usagebar
xcodegen generate
xcodebuild -project UsageBar.xcodeproj -scheme UsageBar -configuration Release -destination 'platform=macOS' build
```

To package a DMG, run `scripts/make-release.sh --unsigned` for a local test build, or `scripts/make-release.sh` for a signed and notarized one. The one-time setup is in [docs/releasing.md](docs/releasing.md).

`project.yml` is the source of truth for the Xcode project. `UsageBar.xcodeproj` is generated and is not edited by hand. The Rust core is built by `scripts/build-rust-core.sh` as part of the build.

## Privacy

- Usage is read by running the official `claude` and `codex` CLIs, plus `agy` and `colab` if you added Gemini. UsageBar does not proxy, share or resell access, and it does not log or send tokens.
- Reading a Claude login's expiry date means opening the local credential store briefly to extract the date. Only the date is kept.
- After a sign-in that UsageBar drove, it marks Claude Code's first-run wizard as completed in that one config folder. It merges one key and never replaces the file.
- The Usage tab reads the CLIs' local transcripts on your Mac. They never leave it.
- UsageBar has no telemetry: no usage ping, no analytics and no crash reporting.
- The network requests are the ones the official CLIs make to read usage, plus requests to `api.anthropic.com` that list and claim Claude reset credits, which run only for those features, and the status page reads described below.
- With Service incidents on (Settings > Notifications), UsageBar sends one anonymous GET every 5 minutes to `status.claude.com` and `status.openai.com`, only for the providers you have accounts with. No cookie or identifier is sent. Turn it off to stop these requests.
- The desktop widget is sandboxed and can read only `~/.usagebar`, where the app writes the snapshot it draws.
- Plan renewal dates are read a few times a day with one GET per account. For Codex, UsageBar asks the official CLI for its access token, keeps it in memory for one request to `chatgpt.com/backend-api/subscriptions` and drops it. `auth.json` is never opened.
- For Claude, the renewal date is only on claude.ai. It is read after you sign in to claude.ai inside UsageBar, in a web session kept apart from your browser and from every other account. Without that sign-in nothing is sent.
- Google has no API for the Flow balance. If you connect it on the Gemini card, you sign in to Google inside UsageBar, in a web session kept apart from your browser. That session is a full Google sign-in and stays on your Mac. UsageBar uses it to open `flow.google.com` and ask for the balance at the chosen refresh interval, and never to generate anything. Right-click the balance to disconnect, which deletes the session from this Mac only. Without that sign-in nothing is sent.
- ElevenLabs is read with the API key you enter. The key is kept in your login keychain and sent only to `api.elevenlabs.io`, in one GET at the chosen refresh interval. Removing the account deletes it from the keychain. Without a key nothing is sent.
- Local state lives in `~/.usagebar`, including the snapshot at `~/.usagebar/snapshot.json`, which holds percentages and paths and no tokens.

## Documentation

- [Claude to Codex harness](docs/harness.md)
- [Session wait events](docs/session-wait-events.md)

## License

MIT. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
