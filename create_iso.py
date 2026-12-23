#!/usr/bin/env python3
"""Create the unattended-install ISO.

    python create_iso.py configs/unattend.toml configs/flare-config-workshop.xml unattend.iso

Stages the ISO in ./tmp: scripts/ as is, templates/*.template filled in from the TOML,
and the FLARE-VM config. Writes the ISO with pycdlib, then removes ./tmp.
Needs Python >= 3.11 and requirements.txt.
"""
import argparse
import re
import shutil
import sys
import tomllib
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import NoReturn
from xml.sax.saxutils import escape

try:
    import pycdlib
except ImportError:
    sys.exit("error: pycdlib is missing: pip install -r requirements.txt")

ROOT = Path(__file__).resolve().parent
SCRIPTS = ROOT / "scripts"
TEMPLATES = ROOT / "templates"
WORK = ROOT / "tmp"
# template -> path on the ISO
TEMPLATE_TARGETS = {
    "autounattend.xml.template": "autounattend.xml",
    "common.ps1.template": "scripts/common.ps1",
}
VOLUME_LABEL = "UNATTEND"

# All entries are required
SCHEMA = {
    "account": ("username", "password"),
    "windows": ("firmware", "product_key", "edition", "timezone",
                "ui_language", "system_locale", "user_locale", "input_locale"),
}

FIRMWARES = ("bios", "efi")

PLACEHOLDER = re.compile(r"\{\{\s*([A-Za-z_]\w*)\s*\}\}")
# Whole-line block "<!-- if KEY = VALUE --> ... <!-- end if -->", kept only if the TOML matches
IF_BLOCK = re.compile(r"^[ \t]*<!-- if (\w+) = (\w+) -->\n(.*?)^[ \t]*<!-- end if -->\n", re.M | re.S)
IF_MARKER = re.compile(r"<!--\s*(end\s+)?if\b")
LANG_TAG = re.compile(r"[a-z]{2,3}(-[A-Za-z0-9]{2,8})*")
INPUT_ID = re.compile(r"[0-9A-Fa-f]{4}:([0-9A-Fa-f]{8}|\{[0-9A-Fa-f-]{36}\}\{[0-9A-Fa-f-]{36}\})")
PRODUCT_KEY = re.compile(r"[A-Z0-9]{5}(-[A-Z0-9]{5}){4}")
BAD_USER_CHARS = re.compile(r'[\s"/\\\[\]:;|=,+*?<>@]')


def die(msg: str) -> NoReturn:
    sys.exit(f"error: {msg}")


def load_config(path: Path) -> dict:
    """Read the TOML and report all missing, unknown or mistyped entries at once."""
    try:
        cfg = tomllib.loads(path.read_text(encoding="utf-8"))
    except (OSError, tomllib.TOMLDecodeError) as e:
        die(f"{path}: {e}")
    errors = []
    for section in cfg.keys() - SCHEMA.keys():
        errors.append(f"unknown section [{section}]")
    for section, keys in SCHEMA.items():
        given = cfg.get(section)
        if not isinstance(given, dict):
            errors.append(f"missing section [{section}]")
            continue
        errors += [f"[{section}] unknown key: {k}" for k in sorted(given.keys() - set(keys))]
        errors += [f"[{section}] missing key: {k}" for k in keys if k not in given]
        errors += [f"[{section}] {k}: must be a string" for k in keys
                   if k in given and k != "input_locale" and not isinstance(given[k], str)]
    if errors:
        die(f"{path}:\n  " + "\n  ".join(errors))
    return cfg


def lang(value: str, key: str) -> str:
    if not LANG_TAG.fullmatch(value):
        die(f"[windows] {key}: '{value}' is not a language tag like en-US")
    return value


def template_values(cfg: dict) -> tuple[dict[str, str], dict[str, tuple[str, tuple[str, ...]]]]:
    """Validate the config; return the placeholder values and the if-block conditions."""
    win, acc = cfg["windows"], cfg["account"]

    user = acc["username"]
    if not user or BAD_USER_CHARS.search(user) or len(user) > 20:
        die("[account] username: 1-20 characters, no spaces or \" / \\ [ ] : ; | = , + * ? < > @")

    key = win["product_key"].strip().upper()
    if not PRODUCT_KEY.fullmatch(key):
        die("[windows] product_key: expected XXXXX-XXXXX-XXXXX-XXXXX-XXXXX")

    if win["firmware"] not in FIRMWARES:
        die(f"[windows] firmware: '{win['firmware']}', expected {' or '.join(map(repr, FIRMWARES))}")

    inputs = win["input_locale"]
    if isinstance(inputs, str):
        inputs = [inputs]
    if not isinstance(inputs, list) or not inputs:
        die("[windows] input_locale: a non-empty list")
    for i in inputs:
        if not isinstance(i, str) or not (LANG_TAG.fullmatch(i) or INPUT_ID.fullmatch(i)):
            die(f"[windows] input_locale: '{i}' is neither a language tag (de-DE) nor LCID:layout (0407:00000407)")

    for k in ("edition", "timezone"):
        if not win[k].strip():
            die(f"[windows] {k}: must not be empty")

    values = {
        "USERNAME": user,
        "PASSWORD": acc["password"],
        "PRODUCT_KEY": key,
        "EDITION": win["edition"],
        "TIMEZONE": win["timezone"],
        "UI_LANGUAGE": lang(win["ui_language"], "ui_language"),
        "SYSTEM_LOCALE": lang(win["system_locale"], "system_locale"),
        "USER_LOCALE": lang(win["user_locale"], "user_locale"),
        "INPUT_LOCALE": ";".join(inputs),
    }
    # condition -> (selected value, allowed values)
    conditions = {"firmware": (win["firmware"], FIRMWARES)}
    return values, conditions


def quote(value: str, suffix: str) -> str:
    """Escape a value for the target file type."""
    if suffix == ".xml":
        return escape(value, {'"': "&quot;", "'": "&apos;"})
    if suffix == ".ps1":
        return value.replace("'", "''")  # placeholders sit in '...' strings
    return value


def select_blocks(text: str, name: str, conditions: dict, used: set[str]) -> str:
    """Keep the if-blocks whose condition matches, drop the others."""
    def keep(m: re.Match) -> str:
        key, value, body = m.groups()
        if key not in conditions or value not in conditions[key][1]:
            die(f"templates/{name}: unknown condition 'if {key} = {value}'")
        used.add(key)
        return body if conditions[key][0] == value else ""

    text = IF_BLOCK.sub(keep, text)
    if IF_MARKER.search(text):
        die(f"templates/{name}: unmatched or nested <!-- if --> / <!-- end if -->")
    return text


def render_templates(work: Path, values: dict[str, str], conditions: dict) -> None:
    """Fill in templates/*.template and write them to their path in work/."""
    found = {p.name for p in TEMPLATES.glob("*.template")}
    if found != set(TEMPLATE_TARGETS):
        die(f"templates/: expected {', '.join(sorted(TEMPLATE_TARGETS))}, found {', '.join(sorted(found)) or 'nothing'}")
    used: set[str] = set()
    used_conditions: set[str] = set()
    for name, target in TEMPLATE_TARGETS.items():
        tpl, f = TEMPLATES / name, work / target
        if f.exists():
            die(f"{target} exists in scripts/ and as templates/{name}")
        text = select_blocks(tpl.read_text(encoding="utf-8"), name, conditions, used_conditions)

        def sub(m: re.Match) -> str:
            key = m.group(1)
            if key not in values:
                die(f"templates/{name}: unknown placeholder {{{{{key}}}}}")
            used.add(key)
            return quote(values[key], f.suffix)

        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(PLACEHOLDER.sub(sub, text), encoding="utf-8")
    if unused := set(values) - used:
        die(f"templates: no placeholder for {', '.join(sorted(unused))}")
    if unused := set(conditions) - used_conditions:
        die(f"templates: no if-block for {', '.join(sorted(unused))}")


def check_scripts() -> None:
    """scripts/ is copied verbatim, so it must not contain placeholders."""
    for f in SCRIPTS.rglob("*"):
        if f.is_file() and PLACEHOLDER.search(f.read_text(encoding="utf-8", errors="replace")):
            die(f"scripts/{f.relative_to(SCRIPTS)}: has a {{{{NAME}}}} placeholder; templates belong in templates/")


def check_xml(path: Path, root_tag: str) -> None:
    try:
        tag = ET.parse(path).getroot().tag
    except (OSError, ET.ParseError) as e:
        die(f"{path}: {e}")
    if tag.rsplit("}", 1)[-1] != root_tag:
        die(f"{path}: root element is <{tag}>, expected <{root_tag}>")


def iso9660_name(name: str, is_dir: bool, taken: set[str]) -> str:
    """Unique ISO 9660 level-1 name (8.3, A-Z 0-9 _); Joliet and Rock Ridge keep the real name."""
    base, _, ext = name.upper().rpartition(".") if not is_dir and "." in name else (name.upper(), "", "")
    base, ext = re.sub(r"[^A-Z0-9_]", "_", base), re.sub(r"[^A-Z0-9_]", "_", ext)[:3]
    for i in range(1000):
        stem = base[:8] if i == 0 else f"{base[:8 - len(str(i)) - 1]}_{i}"
        candidate = stem + (f".{ext}" if ext else "")
        if candidate not in taken:
            taken.add(candidate)
            return candidate
    die(f"too many files like {name}")


def write_iso(src: Path, out: Path) -> None:
    """Write src/ as an ISO with Joliet (Windows) and Rock Ridge (Linux) names."""
    iso = pycdlib.PyCdlib()
    iso.new(interchange_level=1, joliet=3, rock_ridge="1.09", vol_ident=VOLUME_LABEL)
    taken: dict[Path, set[str]] = {}
    iso_dir = {src: "/"}
    try:
        for path in sorted(src.rglob("*")):
            parent = iso_dir[path.parent]
            name = iso9660_name(path.name, path.is_dir(), taken.setdefault(path.parent, set()))
            iso_path = parent.rstrip("/") + "/" + name
            joliet = "/" + path.relative_to(src).as_posix()
            if path.is_dir():
                iso.add_directory(iso_path, rr_name=path.name, joliet_path=joliet)
                iso_dir[path] = iso_path
            else:
                iso.add_file(str(path), iso_path + ";1", rr_name=path.name, joliet_path=joliet)
        iso.write(str(out))
    finally:
        iso.close()


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("unattend_config", type=Path, help="Windows settings (TOML), e.g. configs/unattend.toml")
    ap.add_argument("flare_config", type=Path, help="FLARE-VM config (XML), e.g. configs/flare-config-workshop.xml")
    ap.add_argument("output", type=Path, help="ISO file to write, e.g. unattend.iso")
    args = ap.parse_args()

    cfg = load_config(args.unattend_config)
    values, conditions = template_values(cfg)

    flare = args.flare_config
    check_xml(flare, "config")
    check_scripts()

    out = args.output.resolve()
    if WORK.exists():
        shutil.rmtree(WORK)
    try:
        shutil.copytree(SCRIPTS, WORK / "scripts")
        render_templates(WORK, values, conditions)
        shutil.copyfile(flare, WORK / "flare-config.xml")
        check_xml(WORK / "autounattend.xml", "unattend")
        write_iso(WORK, out)
    finally:
        shutil.rmtree(WORK, ignore_errors=True)
    pkgs = len(ET.parse(flare).getroot().findall("./packages/package"))
    print(f"FLARE-VM config: {flare} ({pkgs} packages)")
    print(f"Built {out}")


if __name__ == "__main__":
    main()
