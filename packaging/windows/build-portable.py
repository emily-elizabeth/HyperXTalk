"""Package the Windows engine with the IDE files needed outside a checkout."""

import argparse
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile


def build_archive(engine: Path, output: Path) -> None:
    repo = Path(__file__).resolve().parents[2]
    ide = repo / "ide"
    files = {}

    def add(source: Path, destination: str) -> None:
        if not source.is_file():
            raise FileNotFoundError(source)
        files[destination] = source

    def add_tree(source: Path, destination: str, skip: frozenset = frozenset()) -> None:
        for path in sorted(source.rglob("*")):
            rel = path.relative_to(source)
            if skip and any(part in skip or ".sync-conflict-" in part for part in rel.parts):
                continue
            if path.is_file():
                add(path, f"{destination}/{rel.as_posix()}")

    for path in sorted(engine.iterdir()):
        if path.suffix.lower() in {".exe", ".dll"}:
            add(path, path.name)
    for folder in ("lib", "modules", "packaged_extensions", "vlc-plugins"):
        add_tree(engine / folder, folder)

    for folder in ("Toolset", "Resources", "Documentation", "Plugins", "Externals"):
        add_tree(ide / folder, folder)
    # ide/Runtime is shared between the build machines with Syncthing, so on
    # the Windows box it also holds the Mac and Linux runtimes; bundle them
    # all so this IDE can cross-build standalones.  (On CI it only holds the
    # git-tracked templates, and the Windows runtime is added from the engine
    # build below either way.)
    add_tree(ide / "Runtime", "Runtime", skip=frozenset({
        ".stfolder", ".stignore", ".stversions", ".DS_Store", "Thumbs.db", "desktop.ini"}))
    for rt in ("Mac OS X/arm64", "Linux/x86-64", "Linux/arm64"):
        found = any(d.startswith(f"Runtime/{rt}/Standalone") for d in files)
        print(f"  {'bundled runtime' if found else 'WARNING: no runtime for'}: {rt}")
    for path in sorted((repo / "ide-support").glob("*.livecodescript")):
        add(path, f"Toolset/libraries/{path.name}")

    runtime = "Runtime/Windows/x86-64"
    add(engine / "standalone-community.exe", f"{runtime}/Standalone")
    for name in ("icudt58.dll", "icuin58.dll", "icutu58.dll", "icuuc58.dll"):
        add(engine / name, f"{runtime}/{name}")
    for name in ("revsecurity.dll", "revpdfprinter.dll"):
        if (engine / name).is_file():
            add(engine / name, f"{runtime}/Support/{name}")
    for name in ("revdb.dll", "revxml.dll", "revzip.dll", "revspeech.dll"):
        if (engine / name).is_file():
            add(engine / name, f"Externals/{name}")
            add(engine / name, f"{runtime}/Externals/{name}")
    drivers = "Externals/Database Drivers"
    for name in ("dbmysql.dll", "dbodbc.dll", "dbpostgresql.dll", "dbsqlite.dll", "libmysql.dll"):
        if (engine / name).is_file():
            add(engine / name, f"{drivers}/{name}")
            add(engine / name, f"{runtime}/{drivers}/{name}")
    for name in ("libcrypto-3-x64.dll", "libssl-3-x64.dll"):
        if (engine / name).is_file():
            add(engine / name, f"{runtime}/{drivers}/{name}")

    add(engine / "HyperXTalk.exe", "HyperXTalk.exe")
    add(ide / "Toolset" / "home.livecodescript", "Toolset/home.livecodescript")
    add(repo / "ide-support" / "revdocsparser.livecodescript",
        "Toolset/libraries/revdocsparser.livecodescript")

    output.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(output, "w", compression=ZIP_DEFLATED, compresslevel=6) as archive:
        for destination, source in sorted(files.items()):
            archive.write(source, destination)
        archive.writestr("Toolset/edition.txt", "community\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("engine", type=Path, help="Windows build output directory")
    parser.add_argument("output", type=Path, help="Path to the portable ZIP")
    args = parser.parse_args()
    build_archive(args.engine, args.output)
