# Cursed

Use Claude's models in Cursor, paid for by your own Claude plan. No API key.

Cursed is a Mac menu bar app. It comes with an optional Android app that lets
you read Claude's replies and check your plan's usage from your phone.

Cursed is a Swift rewrite based on
[cursor-byok](https://github.com/hainuoli/cursor-byok). See [Credit](#credit).

> **Before you use it:** this is an unofficial project, not made or approved by
> Anthropic or Cursor. Their terms may not allow using a Claude plan this way,
> or changing what Cursor receives from its servers, and either company could
> act on your account. Use only your own accounts, at your own risk.

## What you need

- A Mac with Apple Silicon and macOS 15 or later
- The [Claude app](https://claude.ai/download), and a Claude plan that includes
  Claude Code. Open the app's Code tab once so it downloads its engine.
- A Cursor account, **signed in inside Cursor**. The free one is enough, but
  Cursor won't work signed out.
- For the phone app, Android 12 or later

You don't need to find the right version of Cursor: Cursed downloads it for you.

## Install

Both apps are on the [releases page](../../releases/latest).

### Mac

1. Download `Cursed-1.0-mac.zip`, unzip it and move `Cursed.app` to Applications.
2. Open it. macOS will block it the first time, because it isn't signed with an
   Apple developer ID. Go to **System Settings > Privacy & Security**, scroll
   down and choose **Open Anyway**.
3. Follow the steps in Cursed's window:
   1. **Claude app**: ticks itself off once the engine is found.
   2. **Claude account**: opens Claude's own sign-in page. Cursed needs its own
      sign-in, even if you're already signed in to the Claude app.
   3. **Certificate**: choose **Trust**. macOS asks for your password.
   4. **Cursor**: choose **Install** or **Replace** if it's offered, then sign in
      to Cursor.
4. Pick your models and turn on **Use Claude in Cursor**.
5. Restart Cursor. The models are in its model picker.

If you use Cursor BYOK, quit it first. Both apps change the same settings.

### Android

1. Download `Cursed-1.0-android.apk` on your phone and open it. Android will ask
   you to allow installs from your browser.
2. In the app's settings, enter the address shown under **Phone** in Cursed on
   your Mac.
3. Choose **Allow** on your Mac.

Your phone must be on the same network as your Mac, or connected to it over
[Tailscale](https://tailscale.com).

## The right Cursor version

Cursed depends on how Cursor talks to its servers, and any update can change
that. It's made for **Cursor 3.30.8**.

| Your Mac has | What Cursed does |
|---|---|
| No Cursor | Offers to install 3.30.8 |
| A newer version | Offers to replace it with 3.30.8 |
| 3.30.8 or older | Leaves it alone |

When you accept, Cursed:

1. Downloads 3.30.8 (about 300 MB) from Cursor's own site, and checks that it's
   exactly the expected file.
2. Closes Cursor and copies your Cursor data to
   `~/Library/Application Support/Cursed/Cursor backups`.
3. Moves the old app to the Trash and puts 3.30.8 in its place. Your chats,
   settings and extensions stay where they are.
4. Blocks Cursor's updates, so it doesn't replace itself again.

Turning Cursed on also blocks updates. The **Block Cursor updates** switch
allows them again.

## How it works

```
Cursor ──> Cursed (127.0.0.1:47823) ──┬─> Claude app's engine ──> Anthropic
                                      ├─> Cursor's servers
                                      └─> other sites, still encrypted
```

**The proxy.** Cursed changes Cursor's `settings.json` to send its traffic
through a proxy on your Mac. The proxy only opens traffic to `cursor.sh`.
Everything else passes through still encrypted.

**The certificate.** Opening that traffic takes a certificate your Mac trusts.
Cursed makes one on your Mac, its key stays there, and it only works for
`cursor.sh`.

**Chats.** A chat with one of Cursed's models is answered by Claude. Chats with
Cursor's own models go to Cursor as usual, and so do its other requests.

**Claude.** The Claude app includes a copy of Claude Code for its Code tab.
Cursed checks Anthropic's signature on that copy and runs it unmodified. The
engine handles the sign-in itself, and Cursed never reads your login.

**Tools.** Claude gets Cursor's tools instead of the engine's own. Cursor runs
them and asks for your approval as usual.

**What it changes in Cursor's replies.** Cursed edits four of the answers
Cursor's servers send to the app on your Mac:

- The model list, to add Claude's models.
- The server settings, to turn off HTTP/2.
- Two feature switches, so that Cursor runs its agent on your Mac.
- The plan details, if your account is free or its last payment failed. Cursor
  is told that you have an active Ultra plan, because it otherwise locks the
  model picker. This only changes what the app on your Mac sees. Your account
  stays the same, and you don't get Cursor's paid models or usage.

### Extras for Claude

- **Plan usage**: ask Claude how much of your plan is left.
- **Messages between chats**: agents in different chats can list each other, send
  messages and wait for replies. Messages are marked as coming from an agent,
  never from you. Each chat can send 20 before you have to write in it again.

### The phone app

The Mac sends Claude's replies, chat names and your plan's usage to your phone
on port 47824. The phone can't send anything to your chats, and it never gets
Claude's thinking.

- Sharing is on by default. To turn it off, use **Share with your phone**.
- A new phone gets nothing until you allow it on your Mac.
- The connection **isn't encrypted**, so only use it on a network you trust or
  over Tailscale.

## What doesn't work

- Tab completion, cloud agents and Cursor's command line agent don't use
  Cursed's models.
- Intel Macs aren't supported, and neither are Windows and Linux.

## Uninstall

1. In Cursed, turn off **Use Claude in Cursor** and **Block Cursor updates**.
2. Choose **Remove** next to Certificate and **Sign out** next to Claude account.
3. Quit Cursed, then move it to the Trash.
4. Delete `~/Library/Application Support/Cursed`. Your Cursor backups are in
   there, so keep those if you want them.

Quitting Cursed also puts Cursor's proxy settings back. Restart Cursor afterwards.

## Build it yourself

**Mac**, with Xcode's command line tools:

```sh
./build.sh            # builds build/Cursed.app
./build.sh --install  # also installs it in /Applications and opens it
```

**Android**, with the Android SDK:

```sh
cd android
./gradlew assembleRelease  # app/build/outputs/apk/release/app-release.apk
./install.sh               # also installs it on the connected phone
```

Your build is signed with your own debug key, so uninstall the released app
before installing it.

**Tests** use stand-ins for Cursor's and Claude's servers, and don't use your
accounts or plan. They need the Claude app's engine:

```sh
Tests/run.sh
```

## Credit

Cursed is based on [hainuoli/cursor-byok](https://github.com/hainuoli/cursor-byok),
which is based on [leookun/cursor-byok](https://github.com/leookun/cursor-byok).
Both are under the MIT License. The main difference is that Cursed uses the
Claude app's engine and your Claude plan instead of an API key.

The license texts are in [LICENSE](LICENSE). Roboto is under the SIL Open Font
License 1.1.
