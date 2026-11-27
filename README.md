# Spotify for Zeron

A [Zeron](https://zeron.sh) plugin that shows what plays on any of your Spotify Connect devices (this computer, your phone, a speaker) in Zeron's title bar, and lets you control it.

- **Title bar:** the cover, "Title · Artist", and play/pause and next.
- **Player** (click the title bar item): the large cover, like, a seek bar, previous/play/next, volume, and your devices. Click a device to move playback there.

<p>
  <img src=".github/titlebar.png" alt="The title bar item: cover, title and artist, play/pause and next" width="410">
</p>
<p>
  <img src=".github/player.png" alt="The player: cover, like, seek bar, controls, volume and devices" width="365">
</p>

It talks to the Spotify Web API directly, with your own Spotify app, so nothing runs in between.

## Requirements

- Zeron with plugin support.
- A Spotify account. Controls (play, pause, skip, seek, volume, moving playback) need **Spotify Premium**. Reading what plays doesn't.
- A Spotify app of your own, from the [Spotify developer dashboard](https://developer.spotify.com/dashboard). Its owner must have Premium. An app in development mode allows up to 5 users, each added to its allowlist.

## Install

In Zeron: Settings → Plugins → Install, with `https://github.com/trmcnvn/zeron-spotify`.

Or ask an agent in Zeron to install `trmcnvn/zeron-spotify` (its `install_plugin` tool). Zeron then asks you to allow it.

## Set up

1. In the [developer dashboard](https://developer.spotify.com/dashboard), open your app (or create one, with **Web API** selected) and add this redirect URI:

   ```
   http://127.0.0.1:43117/callback
   ```

2. In Zeron, click the note in the title bar. The **Connect Spotify** dialog opens.
3. Paste your app's **Client ID**, click **Copy sign-in link**, open the link in your browser and sign in.
4. The browser ends on a page that won't load. Copy that page's address, paste it in the dialog, and click **Finish**.

Or click **Sign in inside Zeron instead** (with a chat open): Spotify's sign-in opens in a tab of the chat's side panel, and the plugin finishes by itself.

Spotify asks you to sign in again every 6 months.

## Permissions

| Permission | Why |
|---|---|
| `ui.add` | The title bar item and its player |
| `network` | `api.spotify.com` and `accounts.spotify.com` for the Web API and sign-in; `*.scdn.co` and `*.spotifycdn.com` for covers |
| `web` | Spotify's sign-in page, in the side panel |
| `panel.tabs` | The side panel tab for that sign-in |
| `clipboard` | Copying the sign-in link |

Spotify scopes: `user-read-playback-state`, `user-modify-playback-state`, `user-read-currently-playing`, `user-library-read`, `user-library-modify`.

## How it works

- **Sign-in:** OAuth Authorization Code with PKCE, so there is no client secret. Zeron plugins have no OAuth of their own, so the redirect goes to a loopback address that nothing serves, and the plugin reads the code from that address.
- **Tokens:** kept in Zeron's storage for this plugin (`~/.zeron/plugins/.storage/spotify.json`), in plain text, as Zeron has no secret storage for plugins. They refresh by themselves.
- **Updates:** Spotify has no push for playback, so the plugin asks every 3 seconds while something plays and every 10 seconds otherwise, and only while Zeron's window shows. Between those, the progress moves on its own.

## Known issues

- Zeron floats buttons of its own beside the panel toggle (Expand with the side panel open, Updates with an update to install), where anything a plugin adds to the title bar's actions would cover them or stop clicks reaching them. So the plugin's item stands at the end of the open chats' tabs instead, which Zeron keeps clear of those buttons.

## Files

| File | |
|---|---|
| `init.luau` | The title bar item, player, sign-in dialog and sign-in tab |
| `spotify.luau` | Sign-in, tokens and the Web API calls |
| `pkce.luau` | PKCE: SHA-256 and base64url in Luau |
| `zeron.luau` | Zeron's plugin SDK |
| `zeron-plugin.json` | The manifest, signed by Zeron |
