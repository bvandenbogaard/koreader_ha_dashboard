#!/usr/bin/env python3
"""Build the mock Home Assistant's icon data.

data/entity_icons.json: Home Assistant's rules for the icon of an entity without
one of its own (per domain and device class, by state), as its WebSocket command
frontend/get_icons gives them. Taken from the "entity_component" part of each
demo domain's icons.json in Home Assistant's source (Apache-2.0,
https://github.com/home-assistant/core), which this script downloads.

data/icons.json: a curated set of Material Design Icons, in the form Home
Assistant's frontend serves them: every icon the plugin uses for a domain, every
icon those rules, the demo entities and the demo dashboards use, and some extras. The
path data comes from the official @mdi/svg package (Apache-2.0,
https://pictogrammers.com), which this script reads but doesn't download. Get and
unpack it first:

    npm pack @mdi/svg              # in an empty folder
    tar -xzf mdi-svg-*.tgz         # gives a package/ folder

    python3 scripts/mock_ha/build_icons.py path/to/package
"""

import json
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
HA_CORE = "https://raw.githubusercontent.com/home-assistant/core/dev/homeassistant/components"

# Icons for trying out cards in data/dashboards.json, besides those in use, and
# the ones the dashboard shows for buttons without an entity.
EXTRA_ICONS = """
    arrow-right-circle gesture-tap-button
    lamp floor-lamp desk-lamp lightbulb-outline lightbulb-group lightbulb-off
    ceiling-light ceiling-fan chandelier wall-sconce outdoor-lamp led-strip
    fan-off door-open door-closed garage-open lock-open blinds-open curtains
    window-shutter window-open power-plug power-socket-eu television
    washing-machine dishwasher fridge stove kettle radiator air-conditioner
    home sofa-outline thermometer-lines water fire bell battery wifi
    weather-sunny weather-rainy snowflake music play-pause speaker-off
    power skip-previous skip-next pause arrow-up arrow-down brightness-6 creation
""".split()


def icons_in_use():
    """Icon names from domain_icons.lua and the demo entities, without "mdi:"."""
    domain_icons = (REPO / "ha_dashboard.koplugin" / "domain_icons.lua").read_text(encoding="utf-8")
    names = set(re.findall(r'=\s*"mdi:([a-z0-9-]+)"', domain_icons))
    entities = json.loads((HERE / "data" / "entities.json").read_text(encoding="utf-8"))
    for entity in entities:
        icon = entity.get("attributes", {}).get("icon", "")
        if icon.startswith("mdi:"):
            names.add(icon[4:])
    # Icons set on the mock's dashboard cards.
    dashboards = (HERE / "data" / "dashboards.json").read_text(encoding="utf-8")
    names.update(re.findall(r'"mdi:([a-z0-9-]+)"', dashboards))
    return names


def build_entity_icons():
    """Fetch Home Assistant's icon rules for the demo's domains; return the icons they use."""
    entities = json.loads((HERE / "data" / "entities.json").read_text(encoding="utf-8"))
    domains = sorted({e["entity_id"].split(".", 1)[0] for e in entities})
    rules = {}
    for domain in domains:
        try:
            with urllib.request.urlopen(f"{HA_CORE}/{domain}/icons.json", timeout=30) as resp:
                component = json.load(resp).get("entity_component")
        except urllib.error.HTTPError:
            component = None  # the domain has no icons.json
        if component:
            # Only what the plugin uses: the default and per-state icons.
            rules[domain] = {
                key: {k: v for k, v in rule.items() if k in ("default", "state")}
                for key, rule in component.items()
            }
        else:
            print(f"no icon rules for {domain}", file=sys.stderr)
    out = HERE / "data" / "entity_icons.json"
    out.write_text(json.dumps(rules, indent=1, sort_keys=True) + "\n", encoding="utf-8", newline="\n")
    print(f"wrote icon rules for {len(rules)} domains to {out.relative_to(REPO)}")
    return set(re.findall(r'"mdi:([a-z0-9-]+)"', json.dumps(rules)))


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    package = Path(sys.argv[1])
    version = json.loads((package / "package.json").read_text(encoding="utf-8"))["version"]
    meta = {m["name"]: m for m in json.loads((package / "meta.json").read_text(encoding="utf-8"))}
    rule_icons = build_entity_icons()

    icons = []
    for name in sorted(icons_in_use() | rule_icons | set(EXTRA_ICONS)):
        if name not in meta:
            print(f"skipped {name}: not in MDI {version}", file=sys.stderr)
            continue
        svg = (package / "svg" / f"{name}.svg").read_text(encoding="utf-8")
        path = re.search(r'\bd="([^"]+)"', svg).group(1)
        # Like Home Assistant's iconList: aliases, plus the tags as search words.
        keywords = list(meta[name].get("aliases", []))
        for tag in meta[name].get("tags", []):
            keywords += [w.lower() for w in re.split(r"[^A-Za-z]+", tag) if len(w) > 2]
        icons.append({"name": name, "path": path, "keywords": sorted(set(keywords))})

    out = HERE / "data" / "icons.json"
    # One icon per line, so changes to the set read well in a diff.
    lines = ",\n".join(json.dumps(icon, ensure_ascii=False) for icon in icons)
    out.write_text(
        f'{{"version": "{version}", "source": "@mdi/svg (Apache-2.0)", "icons": [\n{lines}\n]}}\n',
        encoding="utf-8",
        newline="\n",
    )
    # The icons' license travels with them.
    license_text = (package / "LICENSE").read_text(encoding="utf-8")
    (HERE / "data" / "MDI-LICENSE").write_text(license_text, encoding="utf-8", newline="\n")
    print(f"wrote {len(icons)} icons to {out.relative_to(REPO)}")


if __name__ == "__main__":
    main()
