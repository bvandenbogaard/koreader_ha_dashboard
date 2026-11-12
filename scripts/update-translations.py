#!/usr/bin/env python3
"""Keep the plugin's translations in step with its code.

Extracts every _("...") text from the plugin's Lua files that use ha_gettext,
leaves out texts KOReader already translates itself, and writes them to
ha_dashboard.koplugin/l10n/ha_dashboard.pot. Each l10n/<language>.po is then
updated to match: new texts are added untranslated, removed ones dropped, and
existing translations kept. Finally every translation is checked: it must keep
the same %1/%2 placeholders and line breaks as the English text.

Needs only Python 3. Run from anywhere:
    python3 scripts/update-translations.py              update and check
    python3 scripts/update-translations.py --check      only check, change nothing
    python3 scripts/update-translations.py --koreader-l10n /usr/lib/koreader/l10n

Texts KOReader translates itself are found in its l10n folder (the default is
the KOReader .deb's location); without it, all texts are kept.
"""
import argparse
import gettext
import pathlib
import re
import sys

REPO = pathlib.Path(__file__).resolve().parent.parent
PLUGIN = REPO / "ha_dashboard.koplugin"
L10N = PLUGIN / "l10n"
POT = L10N / "ha_dashboard.pot"

STRING = re.compile(r'_\(\s*"((?:[^"\\\n]|\\.)*)"\s*\)')
PLACEHOLDER = re.compile(r"%\d")

HEADER = """\
msgid ""
msgstr ""
"Project-Id-Version: ha_dashboard\\n"
"Language: {lang}\\n"
"MIME-Version: 1.0\\n"
"Content-Type: text/plain; charset=UTF-8\\n"
"Content-Transfer-Encoding: 8bit\\n"
"""


def lua_unescape(text):
    return re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), text)


def po_quote(text):
    """A PO string, split after line breaks like gettext's own tools do."""
    escaped = text.replace("\\", "\\\\").replace('"', '\\"').replace("\t", "\\t")
    parts = escaped.split("\n")
    lines = [part + "\\n" for part in parts[:-1]] + ([parts[-1]] if parts[-1] else [])
    if len(lines) <= 1:
        return '"' + (lines[0] if lines else "") + '"'
    return '""\n' + "\n".join('"' + line + '"' for line in lines)


def po_unquote(text):
    return re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), text)


def koreader_texts(l10n_dir):
    """Every text KOReader's catalogs know, so the plugin needn't translate it again."""
    texts = set()
    for mo in pathlib.Path(l10n_dir).glob("*/koreader.mo"):
        with open(mo, "rb") as file:
            texts.update(k for k in gettext.GNUTranslations(file)._catalog if isinstance(k, str))
    return texts


def extract(skip):
    """Texts in the plugin's code, in order of first appearance, with where they're used."""
    texts = {}
    for path in sorted(PLUGIN.glob("*.lua")):
        source = path.read_text(encoding="utf-8")
        if "ha_gettext" not in source or path.name == "ha_gettext.lua":
            continue  # files that don't use the plugin's translations
        for match in STRING.finditer(source):
            text = lua_unescape(match.group(1))
            if text and text not in skip:
                line = source.count("\n", 0, match.start()) + 1
                texts.setdefault(text, []).append(f"{path.name}:{line}")
    return texts


def read_po(path):
    """(header comments, {msgid: (msgstr, flags)}) from a .po file."""
    comments, entries = [], {}
    entry, field, at_top = {}, None, True

    def finish():
        if "msgid" in entry and entry["msgid"]:
            entries[entry["msgid"]] = (entry.get("msgstr", ""), entry.get("flags", ""))
        entry.clear()

    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            finish()
            field = None
            continue
        if line.startswith("#,"):
            entry["flags"] = line
        elif line.startswith("#"):
            if at_top and not entry:
                comments.append(line)
        else:
            at_top = False
            match = re.match(r'^(msgid|msgstr)\s+"(.*)"\s*$', line)
            if match:
                if match.group(1) == "msgid" and "msgid" in entry:
                    finish()
                field = match.group(1)
                entry[field] = po_unquote(match.group(2))
            elif field:
                continued = re.match(r'^\s*"(.*)"\s*$', line)
                if continued:
                    entry[field] += po_unquote(continued.group(1))
    finish()
    return comments, entries


def write_po(path, lang, texts, translations, comments=()):
    out = list(comments) + [HEADER.format(lang=lang)]
    for msgid, where in texts.items():
        msgstr, flags = translations.get(msgid, ("", ""))
        out.append("#: " + " ".join(where))
        if flags:
            out.append(flags)
        out.append("msgid " + po_quote(msgid))
        out.append("msgstr " + po_quote(msgstr) + "\n")
    path.write_text("\n".join(out), encoding="utf-8", newline="\n")


def check(texts, lang, translations):
    """Problems with one language's translations, as messages."""
    problems = []
    for msgid, (msgstr, flags) in translations.items():
        if msgid not in texts or not msgstr or "fuzzy" in flags:
            continue
        if sorted(PLACEHOLDER.findall(msgid)) != sorted(PLACEHOLDER.findall(msgstr)):
            problems.append(f"{lang}: placeholders differ in {msgid!r} -> {msgstr!r}")
        if msgid.count("\n") != msgstr.count("\n"):
            problems.append(f"{lang}: line breaks differ in {msgid!r} -> {msgstr!r}")
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--check", action="store_true", help="only check, change nothing")
    parser.add_argument("--koreader-l10n", default="/usr/lib/koreader/l10n",
                        help="KOReader's l10n folder, to leave out texts it translates itself")
    args = parser.parse_args()

    shared = koreader_texts(args.koreader_l10n) if pathlib.Path(args.koreader_l10n).is_dir() else set()
    if not shared:
        print(f"note: no KOReader catalogs in {args.koreader_l10n}; keeping all texts", file=sys.stderr)
    texts = extract(shared)

    problems = []
    stale = not POT.exists() or read_po(POT)[1].keys() != texts.keys()
    if not args.check:
        L10N.mkdir(exist_ok=True)
        write_po(POT, "", texts, {})
    print(f"{len(texts)} texts to translate")

    for po in sorted(L10N.glob("*.po")):
        lang = po.stem
        comments, translations = read_po(po)
        if not args.check:
            write_po(po, lang, texts, translations, comments)
        done = sum(1 for msgid in texts if translations.get(msgid, ("", ""))[0]
                   and "fuzzy" not in translations[msgid][1])
        print(f"  {lang:8} {done}/{len(texts)} translated")
        problems += check(texts, lang, translations)

    for problem in problems:
        print("error: " + problem, file=sys.stderr)
    if args.check and stale:
        print("error: the template is out of date; run without --check", file=sys.stderr)
    return 1 if problems or (args.check and stale) else 0


if __name__ == "__main__":
    sys.exit(main())
