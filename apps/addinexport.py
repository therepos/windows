#!/usr/bin/env python3
# Purpose: Export VBA modules, ribbon XML and the .xlam from an Excel add-in
# =============================================================================
# Note:
#   Double-click to run. Scans installed add-in paths and the script's own folder
#   Bypasses the Excel trust setting
# =============================================================================

import importlib
import io
import os
import re
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path


def pause():
    print()
    print("Press any key to close")
    try:
        import msvcrt
        msvcrt.getch()
    except ImportError:
        input()


def ensure_oletools():
    """Import oletools, installing it with pip only after the user says yes."""
    try:
        import oletools.olevba  # noqa: F401
        return
    except ImportError:
        pass
    print("\nThis tool needs the Python package oletools, which is not installed.")
    answer = input("Install oletools now with pip? [y/N]: ").strip().lower()
    if answer not in ("y", "yes"):
        print("Not installed. To install it by hand: python -m pip install oletools")
        pause()
        sys.exit(1)
    try:
        subprocess.check_call([sys.executable, "-m", "pip", "install", "oletools", "--quiet"])
    except (subprocess.CalledProcessError, OSError) as e:
        print(f"Could not install oletools: {e}")
        pause()
        sys.exit(1)
    importlib.invalidate_caches()
    import oletools.olevba  # noqa: F401
    print("oletools installed.\n")


# =============================================================================
# CONFIGURATION: add or remove scan paths as needed
# =============================================================================

APPDATA = os.environ.get("APPDATA", "")

SCAN_PATHS = [
    (Path(APPDATA) / "Microsoft" / "AddIns",            [".xlam", ".ppam"]),
    (Path(APPDATA) / "Microsoft" / "Word" / "STARTUP",  [".dotm"]),
    (Path(APPDATA) / "Microsoft" / "PowerPoint" / "AddIns", [".ppam"]),
]

ADDIN_EXTENSIONS = [".xlam", ".xla", ".ppam", ".ppa", ".dotm", ".dot"]

# =============================================================================


APP_LABELS = {
    ".xlam": "Excel",
    ".xla":  "Excel",
    ".dotm": "Word",
    ".dot":  "Word",
    ".ppam": "PowerPoint",
    ".ppa":  "PowerPoint",
}


def script_dir() -> Path:
    return Path(__file__).resolve().parent


def scan_addins() -> list[dict]:
    """Scan installed paths and script's own folder for Office add-in files."""
    found = []
    seen = set()

    # Scan installed add-in paths
    for folder, extensions in SCAN_PATHS:
        if not folder.exists():
            continue
        for f in folder.iterdir():
            if f.is_file() and f.suffix.lower() in extensions and f.resolve() not in seen:
                seen.add(f.resolve())
                found.append({
                    "path": f,
                    "name": f.stem,
                    "ext": f.suffix.lower(),
                    "app": APP_LABELS.get(f.suffix.lower(), "Office"),
                    "tag": APP_LABELS.get(f.suffix.lower(), "Office"),
                })

    # Scan local folder (where this script lives)
    local = script_dir()
    for f in local.iterdir():
        if f.is_file() and f.suffix.lower() in ADDIN_EXTENSIONS and f.resolve() not in seen:
            seen.add(f.resolve())
            found.append({
                "path": f,
                "name": f.stem,
                "ext": f.suffix.lower(),
                "app": APP_LABELS.get(f.suffix.lower(), "Office"),
                "tag": APP_LABELS.get(f.suffix.lower(), "Office") + " / local",
            })

    # Sort by app type then name
    found.sort(key=lambda x: (x["app"], x["name"].lower()))
    return found


def extract_xml(addin_path: Path, output_dir: Path) -> bool:
    print("\n[1/3] Extracting ribbon XML...")

    candidates = [
        "customUI/customUI14.xml",
        "customUI/customUI.xml",
        "customUI14/customUI14.xml",
    ]

    try:
        with zipfile.ZipFile(addin_path, "r") as zf:
            for candidate in candidates:
                if candidate in zf.namelist():
                    output_dir.mkdir(parents=True, exist_ok=True)
                    dest = output_dir / (addin_path.stem + ".xml")
                    with zf.open(candidate) as src, open(dest, "wb") as dst:
                        dst.write(src.read())
                    print(f"  -> {dest}")
                    return True
    except zipfile.BadZipFile:
        print("  -> WARNING: File is not a valid ZIP/Office archive")
        return False

    print("  -> No customUI XML found (skipped)")
    return False


# Default names of document modules (the workbook, sheets, charts, the document): used when the
# project's own list cannot be read
DEFAULT_DOC_MODULE = re.compile(r"^(ThisWorkbook|ThisDocument|Sheet\d+|Chart\d+)$", re.IGNORECASE)

# VBE writes this header above a class module's code; without it File > Import makes a standard module
CLASS_HEADER = "VERSION 1.0 CLASS\nBEGIN\n  MultiUse = -1  'True\nEND\n"


def document_modules(addin_path: Path) -> set:
    """Names (lowercase) of the project's document modules, read from its PROJECT stream."""
    import olefile
    names = set()
    try:
        data = None
        if zipfile.is_zipfile(addin_path):
            with zipfile.ZipFile(addin_path, "r") as zf:
                for n in zf.namelist():
                    if n.lower().endswith("vbaproject.bin"):
                        data = zf.read(n)
                        break
        else:
            data = addin_path.read_bytes()
        if not data:
            return names
        ole = olefile.OleFileIO(io.BytesIO(data))
        try:
            for entry in ole.listdir():
                if entry[-1].upper() != "PROJECT":
                    continue
                for line in ole.openstream(entry).read().splitlines():
                    line = line.decode("latin-1", "replace").strip()
                    if line.startswith("Document="):
                        names.add(line[len("Document="):].split("/", 1)[0].lower())
        finally:
            ole.close()
    except Exception:
        pass
    return names


def is_empty_module(code: str) -> bool:
    return all(not ln.strip() or ln.startswith("Attribute ") for ln in code.split("\n"))


def write_module(dest: Path, code: str):
    # VBE imports files in the Windows ANSI code page with CRLF line endings
    encoding = "mbcs" if os.name == "nt" else "utf-8"
    with open(dest, "w", encoding=encoding, errors="replace", newline="\r\n") as f:
        f.write(code.rstrip("\n") + "\n")


def extract_vba(addin_path: Path, output_dir: Path) -> bool:
    print("\n[2/3] Extracting VBA modules (.bas, .cls)...")

    from oletools.olevba import VBA_Parser

    try:
        vp = VBA_Parser(str(addin_path))
    except Exception as e:
        print(f"  -> WARNING: cannot read the VBA project ({e})")
        return False

    exported = 0
    skipped = []
    try:
        if not vp.detect_vba_macros():
            print("  -> No VBA project found (skipped)")
            return False
        doc_names = document_modules(addin_path)
        for _, _, vba_filename, code in vp.extract_macros():
            name, ext = os.path.splitext(os.path.basename(str(vba_filename)))
            ext = ext.lower()
            if ext not in (".bas", ".cls", ".frm"):
                continue   # olevba's extra entries (XLM macros, P-code), not modules
            if isinstance(code, bytes):
                code = code.decode("cp1252", "replace")
            code = (code or "").replace("\r\n", "\n").replace("\r", "\n")
            is_doc = (name.lower() in doc_names) if doc_names else bool(DEFAULT_DOC_MODULE.match(name))
            if ext == ".cls" and is_doc:
                continue   # workbook, sheet and document modules belong to the file itself
            if is_empty_module(code):
                continue
            output_dir.mkdir(parents=True, exist_ok=True)
            if ext == ".frm":
                # Only the form's code can be read; its layout (.frx) needs Excel's VBA editor (File > Export)
                dest = output_dir / (name + ".frm.txt")
                write_module(dest, code)
                print(f"  -> {dest}  (form code only)")
                skipped.append(f"{name} (form layout)")
                continue
            dest = output_dir / (name + ext)
            write_module(dest, (CLASS_HEADER + code) if ext == ".cls" else code)
            print(f"  -> {dest}")
            exported += 1
    finally:
        vp.close()

    if skipped:
        print("  -> Not exported: " + ", ".join(skipped) + ". Use File > Export in the VBA editor for those.")
    if exported == 0:
        print("  -> No standard or class modules found")
        return False

    print(f"  -> {exported} module(s) exported")
    return True


def copy_addin(addin_path: Path, output_dir: Path) -> bool:
    print("\n[3/3] Copying add-in file...")

    output_dir.mkdir(parents=True, exist_ok=True)
    dest = output_dir / addin_path.name

    shutil.copy2(addin_path, dest)
    print(f"  -> {dest}")
    return True


def main():
    print()
    print("=" * 40)
    print("  Office Add-in Export")
    print("=" * 40)

    ensure_oletools()
    addins = scan_addins()

    if not addins:
        print("\nNo add-ins found in installed paths or script folder.")
        pause()
        return

    print("\nFound add-ins:\n")
    for idx, a in enumerate(addins, 1):
        print(f"  [{idx}] {a['name']}{a['ext']}  ({a['tag']})")

    print()
    choice = input("Enter number to export (or q to quit): ").strip()

    if choice.lower() == "q" or choice == "":
        print("Cancelled.")
        pause()
        return

    try:
        idx = int(choice) - 1
        if idx < 0 or idx >= len(addins):
            raise ValueError
    except ValueError:
        print("Invalid selection.")
        pause()
        return

    selected = addins[idx]
    addin_path = selected["path"]
    root = script_dir()
    output_dir = root / selected["name"]

    print()
    print(f"  Exporting: {selected['name']}{selected['ext']}  ({selected['tag']})")
    print(f"  From:      {addin_path}")
    print(f"  To:        {output_dir}")

    extract_xml(addin_path, output_dir)
    extract_vba(addin_path, output_dir)
    copy_addin(addin_path, output_dir)

    print()
    print("=" * 40)
    print("  Completed: add-in file copied, other parts as listed above")
    print("=" * 40)
    pause()


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        print(f"\nError: {e}")
        pause()
