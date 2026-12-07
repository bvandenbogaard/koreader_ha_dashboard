# KOReader Home Assistant dashboard
A KOReader plugin that turns your e-reader into a Home Assistant dashboard: your devices as tiles with their current state, and a tap to switch them.

Got an e-ink reader with KOReader lying around? Use it to control your smart home while you read, or mount it on the wall as an always-on, low-power display.

![The dashboard, with tiles for lights, a fan, a garage door, a lock and sensors](docs/dashboard.png)

**Note:** This plugin is a work in progress. The basics work, but expect rough edges and changes between versions.

## Features
- Set up by logging in with your Home Assistant account: the plugin creates its own token, valid for as long as you choose
- Shows a dashboard you make in Home Assistant's own editor, with its tile, button, entity, entities and glance cards as tiles with their icon and current state (such as on, off, locked or 21.4 °C)
- A tap runs the card's tap action as in Home Assistant, such as toggling a light or opening the entity's more info, and asks first when the card wants a confirmation; a long press opens more info too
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
- **Tile** and **entity** cards, and the other cards about one entity (**light**, **humidifier**, **sensor**, **gauge**, **alarm panel**, **weather forecast**, **plant status**): one tile with the entity's state, and the card's name and icon if you set them.
- **Button** cards: a tile with the button's name and icon. As in Home Assistant, it shows the entity's state only when the card has **Show state** on. A button without an entity, which only runs an action or goes to another view, works too.
- **Thermostat** cards: Home Assistant's dial, see **Thermostats** below.
- **Media control** cards: what's playing with its controls, see **Media players** below.
- **Picture**, **picture entity** and **picture glance** cards: the picture, see **Pictures** below.
- **Entities** and **glance** cards: a tile per entity row (and a picture glance card whose picture the reader can't show). Rows of type **button** and **perform action** become buttons; dividers and section titles are left out. As in Home Assistant, a row of something that turns on and off (a light, switch, fan, input boolean, automation and the like) shows a switch instead of its state.
- **Grid**, **vertical stack** and **horizontal stack** cards, and the sections of a sections view: the cards inside them.
- **Heading** cards are left out. Other cards, such as graphs, gauges, markdown and custom cards, can't be shown on the reader; when a view has any, the reader says how many once.

**Layout:** the reader follows your view's layout where it fits a small screen:
- **Heading** cards (and a section's title, or an entities card's title) become title rows above their tiles.
- In a **sections** view, each tile is as wide as its card on Home Assistant's 12-column grid: what you set with the card's **Layout** tab (`grid_options.columns`), or Home Assistant's default for the card (half the width for most cards; a quarter for a button that shows only its icon or only its name). The cards of a **horizontal stack** share one row, and a **grid** card has its number of columns (3 unless you change it). Tiles are never narrower than a quarter of the screen.
- Narrow tiles (a third or a quarter of the width), glance entities and tile cards set to **vertical** show their icon above their name.
- Each section starts on a new row. A section that fits on one page isn't split over two, and a title is never left alone at the bottom of a page.
- Card heights don't apply: every tile is equally tall. Other views than sections have no widths, so their tiles are half the width.

**Graphs:** a **sensor** card with its graph turned on (`graph: line`) and a tile card with the **Trend graph** feature get a line graph inside the tile, along its bottom behind the name and value, of the last 24 hours unless the card says otherwise (`hours_to_show`): as in Home Assistant, only a smooth line with the area under it shaded, five times as wide as high, reaching the tile's edges, without scales. It's scaled as Home Assistant scales it: from the lowest to the highest value, with a tenth of that range added above and below, and at least the sensor card's `limits`; with negative values, the shading goes to zero. It averages as many points as Home Assistant does: for a sensor card one per hour (six with `detail: 2`), for a trend graph one per 5 pixels (one per hour with `detail: false`). A **statistics graph** card does too, with Home Assistant's long-term statistics (by default the hourly mean over 30 days; a card showing several statistics gets one line per sensor, of the mean if it's among them), asked for at most hourly. A **history graph** card becomes a wide tile with a graph of its numeric sensors, solid, dashed and dotted lines with their names below, and its title above; as in Home Assistant, its lines aren't averaged or smoothed: each value is held until the next one, so short peaks show; it has scales, as in Home Assistant: round values on the left (such as 5, 10, 15 °C), each with a light line across, and round times below (such as every 3 hours, with the date at midnight, or every day for a week), as many as fit. A graph has one scale, so sensors with another unit than the first are left out of it, and entities that aren't numbers (on/off and the like) aren't drawn yet. The history comes from Home Assistant when the dashboard opens or wakes up, and then at most every 5 minutes, and is kept for when it can't be reached; the latest value is added on every refresh.

**Pictures:** a **picture** card shows its image, a **picture entity** card its camera's snapshot or image (with the entity's name and state over the bottom, as in Home Assistant, unless you hide them), and a **picture glance** card its picture with its title and its entities' icons over the bottom, spread out as in Home Assistant: after the title the entities that don't turn on and off, on the right those that do (lights, switches and the like). An icon is white when its entity is on and gray when it's off, closed, locked or unavailable, with the state under it if the entity is set to show it. Tapping an icon toggles what turns on and off, or runs the entity's own tap action if it has one; long-pressing it shows the entity's details. The picture fills its tile out to the edges, as tall as the card's **aspect ratio** says (else as tall as the picture is for its width, and at most 3/5 of the screen), cut to fit. Pictures can be files from Home Assistant's `www` folder (`/local/…`) or web addresses, cameras (`camera_image`), image entities (`image_entity`), the entity's own picture for a camera, image or person, and pictures per state (`state_image`); media sources aren't supported. An e-ink screen can't show a live camera stream, so a camera shows a snapshot, taken again at most every 5 minutes when the dashboard refreshes; other pictures are downloaded once a session, or when the image entity changes. They're kept in KOReader's cache folder for when Home Assistant can't be reached. Pictures are dithered on e-readers that can do that, which shows gray tones better.

**Thermostats:** a **thermostat** card becomes a tile with Home Assistant's dial, as wide as the section: an arc filled up to the target temperature while heating (from it while cooling), with a handle at the target and a dot at the current temperature; in the middle what the thermostat is doing (such as "Heating"), the target large and the current temperature. Dragging the dial lags on e-ink, so you use the minus and plus buttons in the dial's opening, which step the target by the thermostat's own step (0.5 °C unless it says otherwise) within its limits. A thermostat that keeps a range (heating and cooling) shows both ends; tap one to pick which the buttons change. A tile card for a climate entity with the **Target temperature** feature gets minus, the target and plus at the bottom of the tile (two of them for a range). The new target shows at once, and is sent to Home Assistant 1.5 seconds after your last tap, as Home Assistant does, so a few taps make one change. Temperatures are in Home Assistant's unit (°C or °F).

**Media players:** a **media control** card becomes a tile as wide as the section, as in Home Assistant: the player's name, the title and artist (or the series, album or app) of what's playing, the artwork on the right, a row of buttons and a progress bar. The buttons are the ones Home Assistant shows for the player's state, as far as it supports them: power, previous, play or pause (or stop), and next. A player that's off shows its state and only the power button. The progress bar shows how far it was at the last refresh; it doesn't move in between, as redrawing every second would wear on e-ink. The artwork is downloaded once per track (also right after you tap next or previous) and kept in KOReader's cache folder. Volume and choosing what to play aren't on the reader.

**Calendars:** a **calendar** card becomes a tile as wide as the section with a month of its calendars' events, as Home Assistant's month view: the card's title, the month with buttons for today's month, the previous and the next, the weekdays, and six weeks of days. The week starts on the day set as **First day of the week** in your Home Assistant profile (Language & region), and times use its **Time format**; when these are left at "Use language setting", the day and clock usual for your profile's language and region are used (Monday and 24 hours for Dutch, Sunday and 12 hours for American English), as Home Assistant does. Today's date is in a black circle, days of other months are gray. Each day lists as many of its events as fit: those lasting whole days first, on a gray bar, then the others after their start time; "+2" says two more don't fit. Tap a day to see its events in full, with their times, location and description. The month view is always shown, whatever view the card starts with in Home Assistant. Home Assistant's own **Calendar** page (in its sidebar) is in the reader's dashboard list too (menu icon, **Other dashboard…**): it shows all your calendars together in the same month view, and like Home Assistant's page it has a **Calendars** button that lists them: tap one to show or hide it. The reader remembers your choice; a new calendar shows until you hide it. Events are asked for when the dashboard opens or wakes up, at most every 15 minutes after that, and when you show another month, and are kept for when Home Assistant can't be reached.

**Vacuum controls:** a tile card for a vacuum with the **Vacuum commands** feature gets a row of buttons at the bottom of the tile, as in Home Assistant: start or pause (depending on whether it's cleaning), stop, clean spot, locate and return to dock, as far as the vacuum supports them. Buttons that can't be used right now, such as stop while it's docked, are dimmed.

**Switches:** a tile card with the **Toggle** feature, and an entities card's row of something that turns on and off, get a switch on the right, filled when on and gray while unavailable. Tapping the switch toggles the entity, whatever tapping the rest of the tile does.

**Brightness:** a tile card for a light with the **Light brightness** feature, and a light card, get a bar at the bottom of the tile, drawn like Home Assistant's slider and filled up to the light's brightness. On e-ink a slider you drag lags behind your finger, so you tap it instead: the bar has 10 steps, and a tap sets the brightness of the step under your finger (10 %, 20 %, … 100 %); a tap on the first step while only it is filled turns the light off. It's dimmed for a light that can't be dimmed or is unavailable. Other tile card features aren't shown yet.

**Name, icon and state:** a tile shows what its card shows in Home Assistant. A button card's **Show name**, **Show icon** and **Show state** settings apply (its state is hidden unless you turn it on), as do a tile card's **Hide state** and a glance card's settings (and an entity's own **Show state** in a glance card). A picture glance card without a picture the reader can show gets its entities as icon-only tiles. A tile with only its icon shows it centered; a hidden name is still used when the reader asks to confirm an action.

**States** read as in Home Assistant: translated into KOReader's language with Home Assistant's own texts (a door sensor that's off is "Closed", the weather "Partly cloudy"), numbers rounded to the sensor's display precision with your language's decimal sign, and times in the e-reader's time zone. The reader asks Home Assistant for these texts once a session, only for the integrations on your dashboard, and keeps them in its cache folder for when Home Assistant can't be reached. An **entity** card set to show an **attribute** shows that attribute, with the card's unit.

**Visibility:** cards and sections with visibility conditions, and conditional cards, show only while their conditions hold, checked against the states the reader polls: entity state, numeric state, screen (the e-reader counts as a phone-sized screen), user (the user of the reader's token), and "and", "or" and "not". Conditions the reader can't check, such as time and location, count as met.

**Tapping a tile** does what tapping the card does in Home Assistant: its tap action when it is **Toggle**, **Perform action**, **Navigate** to a view of a dashboard, such as `/lovelace/1` or `/e-reader/bedside` (views counted from 0, as in Home Assistant), or **More info**. Actions the reader can't do (navigating to other pages, URL, assist) make a tile that only shows the state. As in Home Assistant, a card about an entity opens more info unless it says otherwise; a light card, a button card for something that turns on and off, and an entities card's rows of scenes, scripts and buttons toggle or run instead. A **tile card** opens more info when tapped, and tapping its **icon** does the icon's action: it toggles what turns on and off. An entities card's row with a switch toggles with the switch, and opens more info when tapped elsewhere. If a card's action asks for a confirmation, the reader asks too. The tile flashes to show the tap was received, and its state updates right away.

**More info:** tapping a tile whose action is more info, or long-pressing any tile, opens the reader's version of Home Assistant's more-info dialog, over the whole screen. It has the entity's name, its state large (a light's brightness while it's on) and when it last changed. Below that are controls for its domain, as in Home Assistant: a tall switch for something that turns on and off (tap its top half to turn it on, its bottom half to turn it off); for a light, a tall slider with a row of buttons under it: power, and, when the light has more than one, its modes (brightness, color temperature, and on a color screen the color), the chosen one filled. The slider sets what the chosen mode sets, in steps you tap, as dragging lags on e-ink: the brightness in 10 steps, the color temperature in 10 steps from the light's warmest (at the bottom) to its coolest, the color in 12 hues. The large value above shows the brightness or the color temperature. A light with effects (such as a color loop) also gets an effect button, filled while an effect is on: it opens the list of the light's effects, with their names as Home Assistant shows them and the current one checked, and choosing one sets it. Further: a thermostat's dial, a media player's controls, a cover's open, stop and close buttons, a lock's lock or unlock button, a vacuum's commands, or a scene's or script's run button. A sensor with a number gets a graph of the last 24 hours. At the bottom come its attributes, as Home Assistant names and shows them, leaving out the ones it hides, and those its controls show (a light's brightness and colors, a thermostat's temperatures); a long list scrolls. The window follows the entity: what you change in it, or what changes in Home Assistant, shows at the next refresh. Close it with the × in the top right.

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

The mock's WebSocket API (`/api/websocket`) handles authentication, `frontend/get_icons` (which the plugin uses for Home Assistant's icon rules), `get_panels` and `lovelace/config` (the dashboards), `frontend/get_translations` (English state texts from [`data/translations.json`](scripts/mock_ha/data/translations.json)), `config/entity_registry/list_for_display` (display precision), made-up sensor history at `/api/history/period` for the graphs, `auth/current_user` and `auth/long_lived_access_token`. Its dashboards are in [`data/dashboards.json`](scripts/mock_ha/data/dashboards.json): a default one with two views, a small "E-reader" one, and an "Energy" one that Home Assistant would generate itself, so it can't be shown. Those rules, in [`data/entity_icons.json`](scripts/mock_ha/data/entity_icons.json), are taken from [Home Assistant's source](https://github.com/home-assistant/core) (Apache 2.0). The icons are a selection of the Material Design Icons in [`data/icons.json`](scripts/mock_ha/data/icons.json), under the [Pictogrammers license](scripts/mock_ha/data/MDI-LICENSE) (Apache 2.0). [`build_icons.py`](scripts/mock_ha/build_icons.py) explains how to rebuild both.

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
