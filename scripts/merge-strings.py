"""Combine Rectangle's and Maccy's `Localizable` tables into one string catalog.

Both apps look their strings up in the main bundle's default table, so one app can only ship one. Neither
is patched: Rectangle keys are English sentences and Maccy keys are snake_case, and a clash stops the build.
"""

import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
RECTANGLE = ROOT / "Vendor/Rectangle/Rectangle/Localizable.xcstrings"
MACCY = ROOT / "Vendor/Maccy/Maccy"
OUTPUT = ROOT / "build/generated/Localizable.xcstrings"


def read_strings(path: pathlib.Path) -> dict[str, str]:
    converted = subprocess.run(
        ["plutil", "-convert", "json", "-o", "-", str(path)], check=True, capture_output=True)
    return json.loads(converted.stdout)


def maccy_tables(root: pathlib.Path) -> dict[str, dict[str, str]]:
    files = sorted(root.glob("*.lproj/Localizable.strings"))
    return {file.parent.stem: read_strings(file) for file in files}


def merged(catalog: dict, tables: dict[str, dict[str, str]]) -> dict:
    keys = {key for table in tables.values() for key in table}
    clashes = keys & catalog["strings"].keys()
    if clashes:
        sys.exit(f"merge-strings: both apps define {sorted(clashes)}")
    added = {
        key: {"localizations": {
            language: {"stringUnit": {"state": "translated", "value": table[key]}}
            for language, table in tables.items() if key in table
        }}
        for key in sorted(keys)
    }
    return {**catalog, "strings": {**catalog["strings"], **added}}


def main() -> None:
    catalog = json.loads(RECTANGLE.read_text())
    tables = maccy_tables(MACCY)
    if not tables:
        sys.exit(f"merge-strings: no Maccy strings under {MACCY}; run git submodule update --init")
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(json.dumps(merged(catalog, tables), ensure_ascii=False, indent=2) + "\n")


if __name__ == "__main__":
    main()
