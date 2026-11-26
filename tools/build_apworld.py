"""Builds idols_of_ash.apworld from the apworld/idols_of_ash folder.

Usage:  python tools/build_apworld.py [output_folder]     (default output folder: dist)

An .apworld file is a plain zip archive whose single top-level folder has the
name of the world (here "idols_of_ash"). The manifest archipelago.json must sit
next to __init__.py inside that folder (it is required by Archipelago 0.6.4+
for zipped worlds and it will be mandatory in 0.7.0).

The archive is built deterministically (sorted entries, fixed timestamps), so
building twice from the same sources gives byte-identical files.
"""
import json
import pathlib
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
WORLD_DIR = ROOT / "apworld" / "idols_of_ash"
OUT_DIR = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "dist"
FIXED_TIME = (2026, 1, 1, 0, 0, 0)


def main() -> int:
    manifest_path = WORLD_DIR / "archipelago.json"
    if not manifest_path.is_file():
        print(f"ERROR: manifest not found: {manifest_path}")
        return 1
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    for key in ("game", "world_version", "minimum_ap_version", "version", "compatible_version"):
        if key not in manifest:
            print(f"ERROR: archipelago.json is missing the key '{key}'")
            return 1

    files = sorted(
        p for p in WORLD_DIR.rglob("*")
        if p.is_file() and "__pycache__" not in p.parts and p.suffix != ".pyc"
    )
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    out = OUT_DIR / "idols_of_ash.apworld"
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as zf:
        for p in files:
            info = zipfile.ZipInfo(f"{WORLD_DIR.name}/{p.relative_to(WORLD_DIR).as_posix()}", FIXED_TIME)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            zf.writestr(info, p.read_bytes())
    print(f"built {out} ({out.stat().st_size} bytes, {len(files)} files, world_version {manifest['world_version']})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
