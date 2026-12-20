#!/usr/bin/env python3
"""Add missing translation keys from en.json to all other .json locale files.

Values are copied verbatim from en.json (English text), untranslated.
Existing keys/translations are never overwritten.

Usage:
    python fill_missing_translations.py                  # uses ./assets/translations
    python fill_missing_translations.py path/to/folder   # explicit folder
    python fill_missing_translations.py --dry-run        # report, write nothing
    python fill_missing_translations.py --no-sort        # keep existing key order

Output format matches the repo: 2-space indent, UTF-8, non-ASCII preserved.
Keys are kept alphabetically sorted (case-insensitive) by default, matching
the format of en.json.
"""

import argparse
import json
import sys
from pathlib import Path

SOURCE_NAME = "en.json"


def sort_recursive(obj):
    """Return a copy of obj with dict keys sorted (case-insensitive)."""
    if isinstance(obj, dict):
        return {
            k: sort_recursive(obj[k])
            for k in sorted(obj.keys(), key=lambda s: s.casefold())
        }
    if isinstance(obj, list):
        return [sort_recursive(v) for v in obj]
    return obj


def add_missing(target, source):
    """Recursively copy keys from source into target where absent.

    Returns the number of keys added. Nested dicts are merged.
    """
    added = 0
    for key, value in source.items():
        if key in target:
            if isinstance(value, dict) and isinstance(target[key], dict):
                added += add_missing(target[key], value)
            # otherwise keep the existing translation untouched
        else:
            target[key] = value
            added += 1
    return added


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "folder",
        nargs="?",
        default="assets/translations",
        help="Folder containing the translation JSON files "
             "(default: assets/translations)",
    )
    parser.add_argument("--dry-run", action="store_true",
                        help="Show what would change, but write nothing.")
    parser.add_argument("--no-sort", action="store_true",
                        help="Do not re-sort keys alphabetically.")
    args = parser.parse_args()

    folder = Path(args.folder)
    if not folder.is_dir():
        sys.exit(f"Error: '{folder}' is not a directory.")

    source_path = folder / SOURCE_NAME
    if not source_path.is_file():
        sys.exit(f"Error: source file '{source_path}' not found.")

    try:
        source = json.loads(source_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as e:
        sys.exit(f"Error: '{source_path}' is invalid JSON ({e}).")
    if not isinstance(source, dict):
        sys.exit(f"Error: '{source_path}' top level is not a JSON object.")

    files = sorted(
        p for p in folder.glob("*.json") if p.name != SOURCE_NAME
    )
    if not files:
        sys.exit(f"Error: no other .json files found in '{folder}'.")

    total_added_files = 0
    for path in files:
        raw = path.read_text(encoding="utf-8")
        if not raw.strip():          # e.g. empty stub files
            data = {}
        else:
            try:
                data = json.loads(raw)
            except json.JSONDecodeError as e:
                print(f"ERROR  {path.name}: invalid JSON ({e}), skipped")
                continue
            if not isinstance(data, dict):
                print(f"skip   {path.name} (top level is not an object)")
                continue

        added = add_missing(data, source)
        if added == 0:
            print(f"ok     {path.name} (no missing keys)")
            continue

        total_added_files += 1
        if args.dry_run:
            print(f"would add {added:4d} key(s) to {path.name} (dry run)")
            continue

        out_data = data if args.no_sort else sort_recursive(data)
        output = json.dumps(out_data, ensure_ascii=False, indent=2) + "\n"
        path.write_text(output, encoding="utf-8")
        print(f"added  {added:4d} key(s) to {path.name}")

    verb = "would be updated" if args.dry_run else "updated"
    print(f"\nDone: {total_added_files} of {len(files)} file(s) {verb}.")


if __name__ == "__main__":
    main()
