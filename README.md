# KOReader Home Assistant dashboard
A plugin for KOReader that allows you to control devices connected to Home Assistant.

Got an E-ink eBook reader kicking around with KOReader installed? And do you want to control your smart home with it? Then this plugin will enable you to do so! You can use it while reading or perhaps use it as an always-on low energy wall-mounted display!

**Note:** Hi there! 👋 This plugin is a work in progress: the basics work, but expect rough edges and changes between versions. You're welcome to check in once in a while to see progress!

## Installation
1. Download the plugin files.
2. Place the `ha_dashboard.koplugin` folder in the `koreader/plugins` directory.
3. Restart KOReader to see the plugin in action.

## Configuration
Create a long-lived-access-token in Home Assistant:
- Visit your account profile settings, under the Security tab.
- Create a Long-lived access token.
- Copy the access token.

Because the token is very long to type in, which is prone to errors, you can setup your configuration using your computer instead.

On your KOReader device, create a configuration file and add your information:
```lua
return {
    ["base_url"] = "<ENTER YOUR HOME ASSISTANT URL HERE>",
    ["entities"] = {},
    ["settings_are_valid"] = false,
    ["token"] = "<PASTE YOUR TOKEN HERE>",
}
```
Save it in the location where you installed koreader and then under ```settings/ha_dashboard.lua```
- For Kobo devices this should be ```.adds/koreader/settings/ha_dashboard.lua```
- For Kindle devices this should be ```Kindle/koreader/settings/ha_dashboard.lua```

If everything works out, you should see this settings screen after a welcome message:

![Settings dialog screenshot showing prefilled settings](docs/settings.png)

*(Don't worry, the token in the screenshot is fake.)*

## Usage
Once installed, you can access Home Assistant from the KOReader menu. When you start the dashboard for the first time, the settings dialog will appear. Enter the URL and token and then save your settings by tapping `Test and save`.

**Note:** This portion of the plugin is highly in development and is subject to change in the future.

After the test succeeds, you should see an empty dashboard with `No items` in the bottom. You need to select things you want to show, because Home Assistant exposes a lot of things which would clutter the dashboard.

Tapping the plus icon in the top left opens a dialog with a list of devices. Here you can browse and search for the device you want to add. You can search by tapping the page number in the bottom. After picking the device a dialog allows you to customize the device. The defaults are mostly fine for lights and switches but you might want to change default behaviour. Tap `Save` and the device should appear on the dashboard from now on.

## Features
- Specify a list of devices you want to control from KOReader
- Specify what kind of action you want to perform per device (for example, toggle a light)
- See the current state of your devices (i.e. on/off)

## Troubleshooting

### The settings test fails
Make sure that your Home Assistant URL is correct and does not contain any trailing slashes and do not add /api at the end. The default Home Assistant URL is [http://homeassistant.local:8123](http://homeassistant.local:8123).

### The token is not accepted
Make sure that your Home Assistant URL is correct and confirm you can open it in a web browser. The default Home Assistant URL is [http://homeassistant.local:8123](http://homeassistant.local:8123).
If you also can't access Home Assistant from your web browser, make sure you are not IP banned. This can happen when there were too many failed login attempts. See: https://www.home-assistant.io/integrations/http/#ip-filtering-and-banning

### My device stays disconnected after sleep
When your device enters sleep, Wi-Fi is switched off. If you want to automatically restore the connection when you wake-up the device, you have to enable the "Restore Wi-Fi connection on resume" option in the network settings. The dashboard will show a warning when the network is disconnected. The warning will automatically disappear once the connection is restored.

## Development
You can test the plugin on a computer with the Linux desktop version of KOReader. [`scripts/koreader-wsl.sh`](scripts/koreader-wsl.sh) symlinks this checkout's `ha_dashboard.koplugin` into KOReader's user plugin folder (`~/.config/koreader/plugins`), so your edits are picked up after restarting KOReader. Despite its name, the script works the same on Linux and in WSL2.

Most of the plugin's log messages are at debug level. To see them, start KOReader with debug logging from `/usr/lib/koreader`: `./reader.lua -d ~`.

### Linux
Install the KOReader `.deb` package from the [KOReader releases](https://github.com/koreader/koreader/releases), then run the script from the repository root:

```bash
bash scripts/koreader-wsl.sh          # syntax-check, link the plugin and start KOReader
bash scripts/koreader-wsl.sh check    # only syntax-check the Lua files
bash scripts/koreader-wsl.sh link     # only (re)create the symlink
bash scripts/koreader-wsl.sh unlink   # remove the symlink
```

### Windows (WSL2)
Install the KOReader `.deb` package inside your WSL2 distro (for example Ubuntu); WSLg shows the KOReader window on your Windows desktop. Run the script from the repository root, either from PowerShell with a `wsl` prefix or from the distro's own terminal (where the repository is under `/mnt/<drive>/...`):

```bash
wsl bash scripts/koreader-wsl.sh          # syntax-check, link the plugin and start KOReader
wsl bash scripts/koreader-wsl.sh check    # only syntax-check the Lua files
wsl bash scripts/koreader-wsl.sh link     # only (re)create the symlink
wsl bash scripts/koreader-wsl.sh unlink   # remove the symlink
```

The symlink points at the checkout you ran the script from, so run `link` again after moving or re-cloning the repository.

If KOReader only shows up as a taskbar icon without a visible window (the window title may start with `[WARN:COPY MODE]`), WSLg's graphics sharing is broken. Update and restart WSL from PowerShell, then try again:

```bash
wsl --update
```

```bash
wsl --shutdown
```

### Lint and tests
Lint the code with [luacheck](https://github.com/lunarmodules/luacheck) and run the unit tests in `spec/` with [busted](https://lunarmodules.github.io/busted/), from the repository root (on Windows, inside WSL, or prefix each command with `wsl`). CI runs the same steps on every push and pull request (see [`.github/workflows/lua-ci.yml`](.github/workflows/lua-ci.yml)).

```bash
luacheck .
```

```bash
busted
```

```bash
busted --coverage && luacov
```

The last command writes a coverage report to `luacov.report.out`. Specs can load plugin modules by name; KOReader modules they need (such as `gettext`) are stubbed in [`spec/helper.lua`](spec/helper.lua).
