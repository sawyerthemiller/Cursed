<h1 align="center">cursed</h1>

Puts Claude's models in Cursor on your Mac - paid for by the Claude
plan you already have, with an Android app for reading along from your phone

IT IS NOT an API key wrapper, and there's no key to paste in... Cursed sits
between Cursor and its servers, picks out the chats that use Claude's models,
and answers them with the engine inside the Claude app on your Mac. Everything
else goes on to Cursor as usual.

<p align="center">
  <img src="docs/cursed.jpg" width="420" alt="Cursed's window, with everything set up and two Claude models switched on">
</p>

It's a Swift rewrite of [cursor-byok](https://github.com/hainuoli/cursor-byok) -
see [credit](#credit)

**Before you use it -** this is unofficial, and not made or approved by Anthropic
or Cursor. Their terms may not allow using a Claude plan this way, or changing
what Cursor's servers tell it, and either one could act on your account. Use only
your own accounts, at your own risk.

## What works

- **Claude in Cursor's model picker -** choose which models show up, then pick
  their effort and context size in Cursor.
- **Cursor's own tools -** Claude reads, edits and runs things through Cursor,
  which asks for your approval as usual.
- **Cursor's own models -** still there, and still answered by Cursor.
- **Free Cursor accounts -** you have to be signed in, but you don't have to pay
  for Cursor.
- **Plan usage -** ask Claude how much of your plan is left.
- **Summing up by itself -** Cursor sums a chat up once 15% of its context is left,
  while Claude keeps working.
- **Messages between chats -** agents in different chats can list each other,
  send messages and wait for replies. They're marked as coming from an agent,
  never from you, and each chat can send 20 before you have to write in it again.
- **Suggested replies -** after each reply, Cursor's chat bar shows what you
  might say next in grey, and Tab fills it in. See [below](#suggested-replies).
- **Themes -** one dropdown recolours both of Cursor's windows. See
  [below](#cursors-look).
- **Reading along on Android -** see [below](#the-phone-app).

## The Mac app

[Cursed.app](https://github.com/sawyerthemiller/Cursed/releases) lives in your
menu bar. The first time, its window takes you through four steps

- **Claude app -** ticks itself off once the engine is found.
- **Claude account -** opens Claude's own sign-in page. Cursed needs its own
  sign-in, even if the Claude app already has one.
- **Certificate -** press Trust, and macOS asks for your password.
- **Cursor -** press Install or Replace if it's offered, then sign in to Cursor.

Then pick your models, turn on **Use Claude in Cursor** and restart Cursor

**Launch Agents** and **Launch IDE**, at the top of the window, open either of
Cursor's windows, through Cursed so suggested replies and themes work there.

It isn't signed by a registered developer, so macOS blocks it the first time - go
to System Settings, Privacy & Security, and choose Open Anyway (or run
`xattr -dr com.apple.quarantine Cursed.app`)

If you use Cursor BYOK, quit it first - both change the same settings.

### The right Cursor version

Cursed depends on how Cursor talks to its servers, and any update can change
that. It's made for **Cursor 3.30.8**, and gets it for you

- **No Cursor -** it offers to install 3.30.8.
- **A newer Cursor -** it offers to replace it with 3.30.8.
- **3.30.8 or older -** left alone.

It downloads about 300 MB from Cursor's own site and checks that it's exactly the
right file. Then it closes Cursor, copies your Cursor data, moves the old app to
the Trash and puts 3.30.8 in its place. Your chats, settings and extensions stay
where they are.

Cursor's updates are blocked after that, and whenever you turn Cursed on. The
**Block Cursor updates** switch allows them again.

### Suggested replies

Like in Claude, the empty chat bar shows a guess at your next message once
Claude has answered (from the second message of a chat on). Press Tab to use
it, or just type something else.

- **Cursor has to be opened by Cursed -** choose Open Cursor in Cursed's menu
  (or Reopen Cursor if it's already open). Opened from the Dock, it's plain
  Cursor.
- **Each one is a small extra request on your plan**, to the chat's own model.
  They're only asked for while a Cursor opened by Cursed is running. The
  **Suggested replies** switch turns them off.
- **Not with the old engine -** Claude Code 2.1.112 can't make them.

### Cursor's look

- **Theme -** a dropdown of themes for both windows: Deep Sea, Midnight Harbor,
  Lagoon, Campfire, Volcano and Neon Arcade (dark), and Sandbar and Lavender
  Fields (light). Each uses one of the themes built into Cursor's IDE (Abyss,
  Tomorrow Night Blue, Solarized Dark, Kimbie Dark, Red, Monokai, Solarized
  Light, Quiet Light) and gives the Agents window matching colours. Picking one
  turns off Cursor's following macOS between light and dark. **Cursor's own**
  puts your earlier theme settings back. The Agents window's colours need Cursor
  opened by Cursed.
- **See-through Agents window -** a slider that makes the Agents window's glass
  clearer than Cursor has it. Also needs Cursor opened by Cursed.
- **Less Grok Build -** Cursed switches off the Grok Build banners, callouts and
  account menu item that Cursor's servers turn on.
- **Cursor developer mode -** off unless you turn it on. Cursed tells Cursor
  you're one of its developers, which unlocks its developer commands, like
  overriding its feature switches for a day. Cursor then marks its metrics and
  crash reports as coming from a developer, and its servers can tell.
- **Block Cursor telemetry -** off unless you turn it on. Sets Cursor's own
  telemetry setting to off and, while Claude is in use in Cursor, answers its
  usage stats, logs and crash reports itself, so they reach neither Cursor nor
  Sentry. Cursor Tab and everything else still go through.

Cursor closes when its debugging pipe does, so a small helper (Cursed's own
program, run as `Cursed --hold-cursor`) opens Cursor and holds the pipe for as
long as Cursor runs. Cursed talks to it through a socket in its folder that
only your account can open, and the helper only answers Cursed itself. There's
no network port. Through it, Cursed adds a script to Cursor's windows that
draws the grey text where the chat bar's placeholder goes, and the theme and
glass colours, and nothing else. It reads nothing from the page.

## The phone app

Optional - it shows Claude's replies as they're written, and how much of your
plan is used. It needs the Mac app, and it only reads: it can't send anything to
your chats, and it never gets Claude's thinking.

- **Install -** get the APK from the
  [releases page](https://github.com/sawyerthemiller/Cursed/releases) and open it
  on your phone. Android asks you to allow installs from your browser.
- **Connect -** in its settings, enter the address shown under Phone in Cursed on
  your Mac, then choose Allow on the Mac. A new phone gets nothing until you do.
- **Away from home -** use the [Tailscale](https://tailscale.com) address instead.

The connection isn't encrypted, so stick to a network you trust, or Tailscale.
Sharing is on by default - turn off **Share with your phone** if you don't want it.

## What you need

- An Apple Silicon Mac with macOS 13 or later, or an Intel Mac whose chip has
  AVX2 (2013 or newer, mostly).
- The [Claude app](https://claude.ai/download), and a Claude plan that includes
  Claude Code. Open its Code tab once so it downloads its engine.
- Or, on macOS 12 or an Intel chip without AVX2, like the 2013 Mac Pro:
  [Node.js](https://nodejs.org) 18 or later instead of the Claude app. See
  **The old engine** below.
- A **Cursor account, signed in inside Cursor**. The free one is enough, but Cursor
  won't work signed out.
- For the phone app, Android 12 or later.

## How it works

- **The proxy -** Cursed points Cursor's `settings.json` at a proxy on your Mac
  (`127.0.0.1:47823`). It only opens traffic for `cursor.sh` - everything else
  passes through still encrypted.
- **The certificate -** opening that traffic takes a certificate your Mac trusts.
  Cursed makes one on your Mac, its key stays there, and it only works for
  `cursor.sh`.
- **The engine -** the Claude app keeps a copy of Claude Code for its Code tab.
  Cursed checks Anthropic's signature on it and runs it unmodified. The engine
  does its own signing in, and Cursed never reads your login.
- **The phone -** gets a one-way feed from your Mac on port 47824.

### The old engine

Where the Claude app's engine can't run, Cursed gets Claude Code 2.1.112 from npm
instead: the last version written in JavaScript, run with Node.js. It checks the
download against npm's checksum, and the script each time it starts it, since
there's no Anthropic signature to check. It signs in on its own, apart from any
Claude app.

It's from April 2026, so a few things differ:

- **No plan usage -** it can't look up how much of your plan is left, so
  `plan_usage` comes back empty.
- **Thinking -** Fable thinks as it goes, as usual. Opus and Sonnet use the
  older way of thinking, with a set budget.
- **Long chats -** it doesn't sum a chat up by itself. Past 1M tokens, Cursor
  does.
- Anthropic could stop taking requests from a version this old at any time.

Cursed also edits four of the answers Cursor's servers send to your Mac

- **The model list -** to add Claude's models.
- **The server settings -** to turn off HTTP/2.
- **Two feature switches -** so Cursor runs its agent on your Mac.
- **The plan details -** if your account is free or its last payment failed, Cursor
  is told you have an active Ultra plan, because it locks the model picker
  otherwise. Only the app on your Mac sees this. Your account doesn't change, and
  you don't get Cursor's paid models or usage.

## Building

<details>
<summary>Build the Mac app</summary>

Needs Xcode's command line tools

```bash
./build.sh            # builds build/Cursed.app
./build.sh --install  # also puts it in /Applications and opens it
```

</details>

<details>
<summary>Build the Android app</summary>

Needs the Android SDK

```bash
cd android
./gradlew assembleRelease  # app/build/outputs/apk/release/app-release.apk
./install.sh               # also installs it on the connected phone
```

Your build is signed with your own debug key, so uninstall the released app
before you install it.

</details>

## Tests

<details>
<summary>Run the tests</summary>

```bash
Tests/run.sh
```

</details>

They run Cursed against stand-ins for Cursor's and Claude's servers, so they don't
touch your accounts or your plan. They do need the Claude app's engine.

## Not yet

- Tab completion, cloud agents and Cursor's command line agent - none of them use
  Cursed's models.
- Windows and Linux.
- Waking a chat that has finished - a message from another agent waits there until
  you next write in it.

## Uninstalling

<details>
<summary>Take it all off</summary>

1. Turn off **Use Claude in Cursor** and **Block Cursor updates**.
2. Press Remove next to Certificate, and Sign out next to Claude account.
3. Quit Cursed, move it to the Trash and restart Cursor.
4. Delete `~/Library/Application Support/Cursed`. The copies of your Cursor data
   are in there, under `Cursor backups`, so keep those if you want them.

</details>

Quitting Cursed puts Cursor's proxy settings back too

<details>
<summary>Under the hood</summary>

```
Sources/Proxy.swift            the proxy, and the answers it edits
Sources/Certificate.swift      the certificate, made and trusted on your Mac
Sources/Runs.swift             a chat with Claude, from first message to last
Sources/Claude.swift           finds, checks and runs the Claude app's engine
Sources/OldEngine.swift        Claude Code 2.1.112, for Macs that engine can't run on
Sources/Compat.swift           stand-ins for what macOS 12 doesn't have
Sources/Holder.swift           opens Cursor and holds its debugging pipe
Sources/CursorHook.swift       suggested replies, themes and glass in Cursor
Sources/CursorMessages.swift   reads and writes Cursor's messages
Sources/CursorApp.swift        downloads and swaps in the right Cursor
Sources/CursorSettings.swift   edits settings.json, and puts it back
Sources/Mail.swift             messages between chats
Sources/Feed.swift             what the phone reads
Sources/LeopardUI/             the look of the Mac app
android/                       the phone app (Kotlin, Jetpack Compose)
Tests/                         the stand-in servers and the suite
```

</details>

## Credit

Based on [hainuoli/cursor-byok](https://github.com/hainuoli/cursor-byok), which is
based on [leookun/cursor-byok](https://github.com/leookun/cursor-byok) - both MIT.
The big difference is that Cursed uses the Claude app's engine and your Claude plan
instead of an API key.

Their license, and the one for the Roboto font, are in [LICENSE](LICENSE)

Cursor and the Claude app are not part of cursed - you bring your own accounts
