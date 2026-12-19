<p align="center">
  <img src="docs/banner.svg" alt="QuotaBar: the remaining Claude Code and Codex CLI quota in the macOS menu bar" width="100%">
</p>

# QuotaBar

**English** · [Русский](README.ru.md)

A macOS menu bar app that shows how much quota is left on each Claude Code and Codex CLI subscription, and when the next charge is due.

QuotaBar makes no network requests and never touches tokens. It only shows what the CLIs themselves have already written to disk.

The interface is in Russian. UI labels quoted below come with a translation.

## What the menu shows

For each account it finds:

- **Header:** the name you gave the account (`Personal · Claude`) or, without one, service and plan (`Codex · Pro`); account directory (`~/.codex`), email, and the time the data is from («актуально на 21:17», "as of 21:17").
- **Quota windows:** for Claude, the 5-hour session and the week; for Codex, whichever windows it reports. Each window shows the percentage left, a bar and the reset time. The bar is:
  - green when 50% or more is left;
  - orange between 20% and 50%;
  - red below 20%.

  If a window has reset since the last data, it shows 100% and «лимит уже обновился» ("limit has already reset").
- **A warning with a terminal command** when there is no data: the CLI isn't signed in, the statusline isn't set up, or there hasn't been a reply yet.
- **The next charge date,** with a ✎ button to enter the date of your last payment.

Accounts appear in the order you set with «Настроить» ("Customize") at the bottom of the menu.

The menu rereads the files every minute, each time it opens, and when you click ↻.

## Why no API requests

The services report the remaining quota in every response, and both CLIs save it:

- **Claude Code** passes it to the [statusline](https://code.claude.com/docs/en/statusline) command in the `rate_limits` field. This is a documented interface.
- **Codex CLI** writes it to its session log, as `token_count` events in `sessions/**/rollout-*.jsonl`.

So fresh numbers are already on disk after every reply, and a separate request to the service would add nothing. The alternative would be to poll the services ourselves with the CLI's OAuth token. We chose not to, because:

- **Extra requests.** The app would hit the API every few minutes, even while you aren't working. Meanwhile the CLI gets the same data for free, in the responses to your regular requests.
- **The tokens belong to the CLI.** Claude Code keeps its token in the Keychain, so reading it requires Keychain access. Refreshing an expired token means overwriting the CLI's credentials, and if that goes wrong, the CLI can end up signed out. QuotaBar only reads files: it can neither spend quota nor break a sign-in.
- **No public API.** The endpoints that return remaining quota are internal and undocumented. They can change at any time.
- **Anthropic's terms.** OAuth in Claude Code is [designed](https://code.claude.com/docs/en/legal-and-compliance) "to support ordinary use of Claude Code and other native Anthropic applications". Third-party developers may not "route requests through Free, Pro, Max, or Ultra plan credentials on behalf of their users". An app that calls the API with a user's subscription token falls under this restriction; reading a local file doesn't.

This approach has a cost:

- The numbers are as of the CLI's last reply on this Mac. That's why each account shows the «актуально на …» ("as of …") time.
- Usage on the web, on a phone or on another computer shows up only after the next CLI reply on this Mac.

## Requirements

- macOS 14 or later, Xcode with Swift 6.
- Claude Code with a Pro or Max subscription. With an API key, the statusline gets no `rate_limits`.
- Codex CLI signed in with a ChatGPT account. API-key sign-in isn't supported: it has no subscription limits.

## Installation

```sh
git clone https://github.com/xfr1ghtx/QuotaBar.git
cd QuotaBar
./scripts/build-app.sh          # builds build/QuotaBar.app
open build/QuotaBar.app
```

To start the app when you log in:

1. Copy `build/QuotaBar.app` to `~/Applications`.
2. Add it under System Settings → General → Login Items.

## Setup

### 1. Accounts

Accounts are found automatically. They are directories in your home folder:

| Directory | Condition | How to run the CLI |
|---|---|---|
| `~/.claude` | the directory exists | `claude` |
| `~/.claude-<name>` | contains `.claude.json` | `CLAUDE_CONFIG_DIR=~/.claude-<name> claude` |
| `~/.codex` | the directory exists | `codex` |
| `~/.codex-<name>` | contains `auth.json` or `config.toml` | `CODEX_HOME=~/.codex-<name> codex` |

To add a second subscription, add an alias to `~/.zshrc` and sign in:

```sh
alias claude2='CLAUDE_CONFIG_DIR="$HOME/.claude-second" claude'
alias codex2='CODEX_HOME="$HOME/.codex-second" codex'
```

```sh
claude2 auth login
codex2 login
```

The CLI creates the required files on first launch and sign-in. After that, the account appears in the menu on the next refresh. The name after the dash can be anything; the menu shows it.

### 2. Claude Code: statusline

After each reply, Claude Code runs the statusline command and passes it JSON that includes `rate_limits`. QuotaBar reads this JSON from `statusline-last.json` in the account directory. Your statusline script has to save that file.

**If you don't have a statusline script yet,** create `~/.claude/statusline.sh`:

```bash
#!/usr/bin/env bash
input=$(cat)

# For QuotaBar: save the JSON to the current account's directory
config_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
printf '%s' "$input" >"$config_dir/statusline-last.json.$$" &&
  mv -f "$config_dir/statusline-last.json.$$" "$config_dir/statusline-last.json"

# The line Claude Code shows below the input box (requires jq)
printf '%s' "$input" | jq -r '.model.display_name // empty'
```

Then make it executable: `chmod +x ~/.claude/statusline.sh`.

**If you already have one,** add the "For QuotaBar" block right after the line that reads stdin (`input=$(cat)`).

Two details in this block matter:

- **The directory comes from `CLAUDE_CONFIG_DIR`.** Each account writes to its own directory. With a fixed path, accounts would overwrite each other's file.
- **The write is atomic.** The JSON goes to a temporary file first and is then renamed, so QuotaBar never reads a half-written file.

Next, enable the script in the `settings.json` of **every** account: `~/.claude/settings.json`, `~/.claude-<name>/settings.json`. One script is enough for all accounts:

```json
{
  "statusLine": {
    "type": "command",
    "command": "/Users/<you>/.claude/statusline.sh"
  }
}
```

If `settings.json` already has other keys, add `statusLine` alongside them.

To check the setup, start that account's CLI and send any message. After the first reply, the file with the limits should appear:

```sh
jq .rate_limits ~/.claude-second/statusline-last.json
```

At the start of a new session, Claude Code saves JSON that has no `rate_limits` yet; they appear after the first reply. If the app is already running, it keeps showing the last known values in the meantime.

### 3. Codex CLI

There's nothing to set up. Codex writes the limits to `<directory>/sessions` and `<directory>/archived_sessions` on its own, and QuotaBar takes the latest entry from the most recent files. The limits appear after Codex's first reply on this Mac.

### 4. Billing date

The services don't store the next charge date locally, so QuotaBar calculates it, assuming a monthly charge:

- **From your last payment date,** if you entered one.
- **For Claude without an entered date,** from the subscription start date (`subscriptionCreatedAt` in `.claude.json`), marked «≈».
- **For Codex without an entered date,** the menu shows «Дата списания неизвестна» ("billing date unknown").

If the payment day doesn't exist in a month, the charge moves to that month's last day: after a payment on the 31st, the next one falls on February 28 or 29. Annual subscriptions aren't supported.

After paying, click ✎ next to the account, pick the date and click «Сохранить» ("Save"). «Сбросить» ("Reset") forgets the entered date.

The dates are stored in the app's defaults under `lastPayment.<service>:<directory path>` keys:

```sh
defaults read local.quotabar
defaults delete local.quotabar 'lastPayment.codex:/Users/<you>/.codex'
```

### 5. Account names and order

When you have several accounts of the same service, every header says «Claude» or «Codex». To tell them apart, click «Настроить» ("Customize") at the bottom of the menu. Account headers then turn into an editor:

- **Name:** type it in the field. Under the field are the service, the directory and the email, so you can see which account you're naming. Clear the field to show the service name again.
- **Order:** move an account with the ↑ and ↓ buttons.

Changes are saved right away. Click «Готово» ("Done") or press Return to go back to the quotas.

Accounts that appear later are added at the bottom. Names and order are stored in the same defaults domain, under `name.<service>:<directory path>` and `accountOrder`:

```sh
defaults delete local.quotabar accountOrder   # back to the default order
```

### 6. What you can change in the code

| What | Where |
|---|---|
| Refresh interval (60 s) | `refreshInterval` in `Sources/QuotaBar/QuotaStore.swift` |
| Color thresholds (50% and 20%) | `WindowRow.color` in `Sources/QuotaBar/MenuContentView.swift` |
| Menu bar icon (SF Symbol) | `Sources/QuotaBar/QuotaBarApp.swift` |
| Window names («Сессия (5 ч)» "Session (5 h)", «Неделя» "Week") | `Sources/QuotaCore/Claude.swift`, `windowTitle` in `Sources/QuotaCore/Codex.swift` |
| Which directories count as accounts | `Sources/QuotaCore/AccountDiscovery.swift` |
| Bundle ID (`local.quotabar`) | `Resources/Info.plist` |

The bundle ID is also the name of the defaults domain: if you change it, saved payment dates, names and order are lost.

After making changes, rebuild the app (`./scripts/build-app.sh`), quit the running one with «Выйти» ("Quit"), and open the new one.

## Troubleshooting

| The menu shows | What to do |
|---|---|
| «Нет сохранённого входа» ("No saved sign-in") | Run the sign-in command shown. |
| «Нет statusline-last.json» ("No statusline-last.json") | Check `statusLine` in that account's `settings.json` (section 2), then get one reply in its CLI. |
| «Лимитов пока нет» ("No limits yet") | Get one reply in that account's CLI. For Claude, make sure you're signed in with a subscription, not an API key. |
| The numbers don't match the website | The quota was used elsewhere. The numbers update after the next CLI reply on this Mac. The «актуально на …» time shows how old the data is. |

## Limitations

- The Claude plan (Pro, Max) isn't shown: it's stored only in the Keychain, next to the token.
- The Codex session log format is undocumented. If Codex changes it, the parser in `Sources/QuotaCore/Codex.swift` will need an update.
- An account can't be hidden from the menu: every directory found is shown.

## Project layout

- `Sources/QuotaCore` finds accounts, parses Claude Code and Codex files, calculates billing dates and builds the UI text. It has no UI and is covered by tests.
- `Sources/QuotaBar` is the app: a SwiftUI `MenuBarExtra` and the state store.
- `Tests/QuotaCoreTests` holds the tests. Run them with `swift test`.

## Uninstalling

1. Click «Выйти» ("Quit") in the menu and delete `QuotaBar.app`.
2. Delete the settings: `defaults delete local.quotabar`.
3. Optionally, remove the "For QuotaBar" block from your statusline script and delete the `statusline-last.json` files.

## License

[MIT](LICENSE)
