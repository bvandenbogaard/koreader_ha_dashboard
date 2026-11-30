# KOReader Home Assistant dashboard
A KOReader plugin that turns your e-reader into a Home Assistant dashboard: your devices as tiles with their current state, and a tap to switch them.

Got an e-ink reader with KOReader lying around? Use it to control your smart home while you read, or mount it on the wall as an always-on, low-power display.

![The dashboard, with tiles for lights, a fan, a garage door, a lock and sensors](docs/dashboard.png)

**Note:** This plugin is a work in progress. The basics work, but expect rough edges and changes between versions.

## Features
- Set up by logging in with your Home Assistant account: the plugin creates its own token, valid for as long as you choose
- Shows a dashboard you make in Home Assistant's own editor, with its tile, button, entity, entities and glance cards as tiles with their icon and current state (such as on, off, locked or 21.4 °C)
- A tap runs the card's tap action, such as toggling a light, and asks first when the card wants a confirmation; a long press shows the entity's details
- Switch between the dashboard's views, or to another dashboard, on the reader
- As many tiles per page as fit your screen
- States refresh every 30 seconds while the dashboard is open, and right away after a tap
- Pauses while your device sleeps or is offline, and catches up as soon as the network is back
- Follows KOReader's language, with translations for 12 languages

## Installation
1. Download this repository: on GitHub, choose **Code → Download ZIP**, and unzip it.
2. Copy the `ha_dashboard.koplugin` folder into KOReader's `plugins` folder on your e-reader:
   - Kobo: `.adds/koreader/plugins/`
   - Kindle: `koreader/plugins/`
   - Other devices: the `plugins` folder where KOReader is installed
3. Restart KOReader.

Open KOReader's top menu and go to its last tab (☰). You'll find **Home Assistant Dashboard** there, with **Home Assistant Dashboard settings** next to it.

## Setting up
The plugin needs your Home Assistant's address and a long-lived access token, which lets it in without your password. The first time you open the dashboard, the plugin welcomes you and opens its settings. Enter your Home Assistant URL, such as `http://homeassistant.local:8123`, and then get a token in one of the ways below.

![The settings dialog](docs/settings.png)

*(The URL and token in the screenshots are those of a test setup.)*

### Logging in (easiest)
Tap **Log in** and enter your Home Assistant username and password. Choose how long the token stays valid with **Token valid for**: 1 month, 1 year, 5 years or 10 years. Then tap **Log in**. If your account uses two-factor authentication, the plugin asks for the code from your authenticator app.

The plugin then creates a long-lived token for itself and saves it with the URL. Your password isn't saved. The token appears in your Home Assistant profile, under **Security** → **Long-lived access tokens**, named "KOReader dashboard" with the date. Delete it there to revoke the plugin's access. When the token expires, log in again.

![Logging in](docs/login.png)

Logging in works for Home Assistant's own user accounts. If you sign in to Home Assistant another way, use a token you create yourself.

### Creating a token yourself
1. In Home Assistant, open your user profile (click your name in the sidebar) and go to the **Security** tab.
2. Under **Long-lived access tokens**, choose **Create token**, give it a name such as "KOReader", and copy the token. Home Assistant shows it only once.
3. Enter the token in the plugin's settings and tap **Test and save**. The plugin checks that it can reach Home Assistant with them before saving.

### Entering the token from your computer
A token is long, and typing it on an e-reader is easy to get wrong. You can put it in a settings file from your computer instead. Connect your e-reader and create the file `ha_dashboard.lua` in KOReader's `settings` folder:
- Kobo: `.adds/koreader/settings/ha_dashboard.lua`
- Kindle: `koreader/settings/ha_dashboard.lua`

Put your URL and token in it:
```lua
return {
    ["base_url"] = "http://homeassistant.local:8123",
    ["token"] = "<paste your token here>",
}
```

The next time you open the dashboard, the settings appear filled in. Tap **Test and save** to check and confirm them.

## Using the dashboard
You make the dashboard in Home Assistant, with its own dashboard editor on your computer or phone, and the reader shows it. At first it shows the first view of Home Assistant's default dashboard (**Overview**). Most people make a dashboard just for the reader: in Home Assistant, go to **Settings → Dashboards**, add a dashboard such as "E-reader", and add the cards you want on the reader. Then choose it on the reader with the menu icon in the top left.

**Choosing a view or dashboard:** tap the menu icon in the top left. It lists the views of the dashboard shown (✓ marks the one on screen); **Other dashboard…** lists the dashboards your Home Assistant user can open. Your choice is saved.

**Cards the reader shows**, each as one or more tiles in the order of the view:
- **Tile**, **button** and **entity** cards: one tile, with the card's name and icon if you set them.
- **Entities** and **glance** cards: a tile per entity row. Dividers and section titles are left out.
- **Grid**, **vertical stack** and **horizontal stack** cards, and the sections of a sections view: the cards inside them.
- **Heading** cards are left out. Other cards, such as graphs, gauges, markdown and custom cards, can't be shown on the reader; when a view has any, the reader says how many once.

The reader keeps its own grid of tiles, so card sizes and the layout settings of your view don't apply.

**Tapping a tile** runs the card's tap action when it is **Toggle** or **Perform action**. Actions the reader can't do (more info, navigate, URL, assist) make a tile that only shows the state. A tile card opens more info when tapped in Home Assistant, while tapping its icon toggles; on the reader, tapping such a tile does what its icon does. Rows of an entities card toggle what has a switch, and run scenes, scripts and buttons. If a card's action asks for a confirmation, the reader asks too. The tile flashes to show the tap was received, and its state updates right away.

**Long-press a tile** to see the entity's details: its state, when it last changed and its attributes.

The reader loads the view when you open the dashboard, when it wakes up and when the network comes back, and keeps a copy: when Home Assistant can't be reached, it shows the view as last loaded. Home Assistant's own **Overview** dashboard is made automatically until you **take control** of it in Home Assistant; until then, it has no cards the reader can show, so choose another dashboard.

**Icons** come from your own Home Assistant, which serves the [Material Design Icons](https://pictogrammers.com/library/mdi/) it uses. A tile shows the icon Home Assistant would: the entity's own icon if it has one, or else the one Home Assistant picks for its kind of device and current state, such as an open door or a light that's off. Each icon is downloaded once and kept in KOReader's cache folder (`cache/ha_dashboard/icons`), so it keeps working offline and when you update the plugin. Until an icon is downloaded, its tile shows a general icon for its kind of device.

## Troubleshooting

### The settings test fails
Check that you can open the URL in a web browser on the same network as your e-reader. Use the address you open Home Assistant with, such as `http://homeassistant.local:8123` or `http://192.168.1.10:8123`. A trailing `/` or `/api` is removed for you. If `homeassistant.local` doesn't work from your e-reader, use Home Assistant's IP address instead.

### The token is not accepted
The token may have expired or been deleted in Home Assistant: [log in](#logging-in-easiest) again for a new one. If you entered it yourself, a character is easily lost when copying a token this long. Create a new token and enter it again, preferably [from your computer](#entering-the-token-from-your-computer).

Home Assistant bans an address after too many failed logins, so check your username and password before trying many times.

If Home Assistant doesn't open in your web browser either, your e-reader's address may have been banned after too many failed logins. See [IP filtering and banning](https://www.home-assistant.io/integrations/http/#ip-filtering-and-banning).

### The dashboard says the network is disconnected after sleep
Your e-reader turns Wi-Fi off while it sleeps. To reconnect automatically when it wakes up, turn on **Restore Wi-Fi connection on resume** in KOReader's network settings. The warning disappears by itself once the connection is back.

## Development
You can run the plugin on a computer with the Linux desktop version of KOReader. [`scripts/koreader-wsl.sh`](scripts/koreader-wsl.sh) symlinks this checkout's `ha_dashboard.koplugin` into KOReader's plugin folder (`~/.config/koreader/plugins`), so KOReader picks up your edits when it restarts. Despite its name, the script works the same on Linux and in WSL2.

Most of the plugin's log messages are at debug level. To see them, start KOReader with debug logging from `/usr/lib/koreader`: `./reader.lua -d ~`.

### Linux
Install the KOReader `.deb` package from the [KOReader releases](https://github.com/koreader/koreader/releases), then run the script from the repository root:

```bash
bash scripts/koreader-wsl.sh          # syntax-check, link the plugin and start KOReader
bash scripts/koreader-wsl.sh check    # only syntax-check the Lua files
bash scripts/koreader-wsl.sh link     # only (re)create the symlink
bash scripts/koreader-wsl.sh unlink   # remove the symlink
bash scripts/koreader-wsl.sh demo     # start KOReader with the mock Home Assistant (see below)
```

### Windows (WSL2)
Install the KOReader `.deb` package inside your WSL2 distro (for example Ubuntu); WSLg shows the KOReader window on your Windows desktop. Run the script from the repository root, either from PowerShell with a `wsl` prefix or in the distro's own terminal (where the repository is under `/mnt/<drive>/...`):

```bash
wsl bash scripts/koreader-wsl.sh          # syntax-check, link the plugin and start KOReader
wsl bash scripts/koreader-wsl.sh check    # only syntax-check the Lua files
wsl bash scripts/koreader-wsl.sh link     # only (re)create the symlink
wsl bash scripts/koreader-wsl.sh unlink   # remove the symlink
wsl bash scripts/koreader-wsl.sh demo     # start KOReader with the mock Home Assistant (see below)
```

The symlink points at the checkout you ran the script from, so run `link` again after moving or re-cloning the repository.

If KOReader only shows up as a taskbar icon without a window (its title may start with `[WARN:COPY MODE]`), WSLg's graphics sharing is broken. Update and restart WSL from PowerShell, then try again:

```bash
wsl --update
```

```bash
wsl --shutdown
```

If typing on your keyboard doesn't reach KOReader's text fields, turn on KOReader's on-screen keyboard and click its keys instead: **Settings → Device → Keyboard → Show virtual keyboard**.

### Mock Home Assistant
[`scripts/mock_ha`](scripts/mock_ha) holds a mock Home Assistant with a fictional home: lights, switches, a garage door, a lock, sensors and more. You can tap tiles freely, and screenshots show no real devices or addresses; the screenshots in this README come from it. It needs only Python 3. The `demo` command starts it together with KOReader.

The demo runs in a KOReader profile of its own (`~/.config/koreader-ha-demo`), with an empty folder of its own in the file browser, so your own settings, books and Home Assistant token are left alone. It always starts on the mock's default dashboard, with the settings in [`scripts/mock_ha/demo/ha_dashboard.lua`](scripts/mock_ha/demo/ha_dashboard.lua). KOReader's HTTP Inspector runs on <http://localhost:8080/koreader/>, where `device/screen/bb` gives a screenshot. Closing KOReader stops the mock too.

The mock can also run on its own. It listens on port 8123 and accepts the token `mock-token`; `--help` lists the other options. To use it from an e-reader on your network, let it listen on all addresses:

```bash
python3 scripts/mock_ha/mock_ha.py --host 0.0.0.0
```

Calling a service changes the entity's state the way Home Assistant would, for example toggling a light or opening a cover. For testing, `POST /mock/outage/on` makes the API answer 503 until `POST /mock/outage/off`, and `POST /mock/reset` restores every state.

Logging in works with the username `demo` and password `demo`, or `mfa` and `mfa` with the two-factor code `123456`. Tokens created that way are accepted too, and the mock prints their name and lifespan.

The mock's WebSocket API (`/api/websocket`) handles authentication, `frontend/get_icons` (which the plugin uses for Home Assistant's icon rules), `get_panels` and `lovelace/config` (the dashboards) and `auth/long_lived_access_token`. Its dashboards are in [`data/dashboards.json`](scripts/mock_ha/data/dashboards.json): a default one with two views, a small "E-reader" one, and an "Energy" one that Home Assistant would generate itself, so it can't be shown. Those rules, in [`data/entity_icons.json`](scripts/mock_ha/data/entity_icons.json), are taken from [Home Assistant's source](https://github.com/home-assistant/core) (Apache 2.0). The icons are a selection of the Material Design Icons in [`data/icons.json`](scripts/mock_ha/data/icons.json), under the [Pictogrammers license](scripts/mock_ha/data/MDI-LICENSE) (Apache 2.0). [`build_icons.py`](scripts/mock_ha/build_icons.py) explains how to rebuild both.

### Installing on a Kobo
[`scripts/upload-kobo.ps1`](scripts/upload-kobo.ps1) copies the plugin to a Kobo over USB from Windows. Connect the Kobo, tap **Connect** on its screen, then run from the repository root:

```bash
pwsh -File scripts/upload-kobo.ps1 -Eject
```

The script finds the Kobo by its `KOBOeReader` drive label (pass `-Drive F` to pick a drive yourself). It mirrors `ha_dashboard.koplugin` to `.adds/koreader/plugins/`, so files deleted from the plugin are removed from the Kobo too; your settings in `.adds/koreader/settings/` are left alone. `-Eject` safely ejects the Kobo once every write has finished and no program has a file open on it, and `-WhatIf` shows what would happen without copying anything. Restart KOReader on the Kobo to load the new version. In Windows PowerShell 5.1, use `powershell -ExecutionPolicy Bypass -File scripts/upload-kobo.ps1` if script execution is blocked.

### Lint and tests
Lint the code with [luacheck](https://github.com/lunarmodules/luacheck) and run the unit tests in `spec/` with [busted](https://lunarmodules.github.io/busted/), from the repository root (on Windows, inside WSL or with a `wsl` prefix). The tests also need LuaSocket and dkjson; install them with `luarocks install luasocket` and `luarocks install dkjson` if they're missing. CI runs the same steps on every push and pull request (see [`.github/workflows/lua-ci.yml`](.github/workflows/lua-ci.yml)).

```bash
luacheck .
```

```bash
busted
```

```bash
busted --coverage && luacov
```

The last command writes a coverage report to `luacov.report.out`. Specs load plugin modules by name; the KOReader modules they need (such as `gettext`) are stubbed in [`spec/helper.lua`](spec/helper.lua).

### Translations
The plugin follows KOReader's language. Texts KOReader itself also uses (such as "Cancel", "on" and "off") get KOReader's own translation. The plugin's other texts are translated in [`ha_dashboard.koplugin/l10n`](ha_dashboard.koplugin/l10n), one gettext `.po` file per language, named like KOReader's (`nl_NL.po`, `de.po`) and read by [`ha_gettext.lua`](ha_dashboard.koplugin/ha_gettext.lua).

There are translations for Dutch, German, French, Spanish, Italian, Brazilian and European Portuguese, Russian, Polish, Japanese, and Simplified and Traditional Chinese; other languages show these texts in English. The translations are machine-made, so corrections from native speakers are very welcome: edit the language's `.po` file with any text or PO editor (such as Poedit). To add a language, copy `ha_dashboard.pot` to `<language>.po`, using the folder name KOReader uses in its `l10n` directory. Untranslated or fuzzy texts stay in English.

After adding or changing texts in the code (always as a single string inside `_("...")`), update the template and every language file, then fill in the new, empty translations:

```bash
python3 scripts/update-translations.py
```

The script also checks that translations keep the `%1`/`%2` placeholders and line breaks; `--check` only checks. Texts KOReader already translates are left out, using KOReader's catalogs in `/usr/lib/koreader/l10n` (pass `--koreader-l10n` for another location).
