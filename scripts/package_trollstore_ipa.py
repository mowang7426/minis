#!/usr/bin/env python3
"""Create a TrollStore-ready fake-signed IPA with declared target entitlements."""
from __future__ import annotations
import argparse
import plistlib
import shutil
import subprocess
import tempfile
import zipfile
from pathlib import Path

MAGICS = {bytes.fromhex(x) for x in (
    "cffaedfe", "feedfacf", "cefaedfe", "feedface", "cafebabe", "bebafeca", "cafebabf", "bfbafeca"
)}
GROUP = "group.com.openminis.app"
BUNDLES = {
    "": "src/ios/Minis.entitlements",
    "PlugIns/MinisShare.appex": "src/ios/ShareExtension/ShareExtension.entitlements",
    "PlugIns/AgentWidgetExtension.appex": "src/ios/AgentWidget/AgentWidget.entitlements",
    "PlugIns/MinisFileProvider.appex": "src/ios/FileProvider/FileProvider.entitlements",
}

def run(args: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(args, check=True, text=True, capture_output=True)

def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--dist", type=Path, required=True)
    parser.add_argument("--sha", required=True)
    args = parser.parse_args()
    app, dist = args.app.resolve(), args.dist.resolve()
    assert app.is_dir() and app.name == "Minis.app", f"Not a Minis.app: {app}"
    dist.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="minis-trollstore-") as temp:
        payload = Path(temp) / "Payload"
        staged = payload / "Minis.app"
        shutil.copytree(app, staged, symlinks=True)
        staged = staged.resolve()  # macOS resolves /var via /private/var on runner images.
        entitlements: dict[Path, Path] = {}
        group_binaries: list[tuple[Path, Path]] = []
        for rel, ent_rel in BUNDLES.items():
            bundle = staged / rel
            info = plistlib.loads((bundle / "Info.plist").read_bytes())
            binary = bundle / info["CFBundleExecutable"]
            ent_file = (Path.cwd() / ent_rel).resolve()
            values = plistlib.loads(ent_file.read_bytes())
            groups = values.get("com.apple.security.application-groups", [])
            assert GROUP in groups, f"{ent_file} does not declare {GROUP}"
            assert binary.is_file() and binary.resolve().is_relative_to(staged), f"Invalid executable: {binary}"
            entitlements[binary.resolve()] = ent_file
            group_binaries.append((binary.resolve(), ent_file))

        macho_count = 0
        seen: set[Path] = set()
        for path in staged.rglob("*"):
            assert path.resolve().is_relative_to(staged), f"Symlink escapes app: {path}"
            if not path.is_file() or path.is_symlink():
                continue
            resolved = path.resolve()
            if resolved in seen:
                continue
            seen.add(resolved)
            with path.open("rb") as stream:
                if stream.read(4) not in MAGICS:
                    continue
            macho_count += 1
            ent_file = entitlements.get(resolved)
            if ent_file:
                run(["ldid", f"-S{ent_file}", str(path)])
            else:
                run(["ldid", "-S", str(path)])
        assert macho_count > len(BUNDLES), f"Unexpectedly few Mach-O files signed: {macho_count}"

        for binary, ent_file in group_binaries:
            actual = plistlib.loads(run(["ldid", "-e", str(binary)]).stdout.encode())
            assert GROUP in actual.get("com.apple.security.application-groups", []), (
                f"Signed entitlements missing {GROUP}: {binary}"
            )
        output = dist / f"Minis-wallpaper-TrollStore-{args.sha}.ipa"
        run(["ditto", "-c", "-k", "--norsrc", "--keepParent", str(payload), str(output)])
        with zipfile.ZipFile(output) as archive:
            assert archive.testzip() is None, "Corrupt TrollStore IPA"
            names = archive.namelist()
            assert "Payload/Minis.app/Info.plist" in names
            assert not any(name.endswith("embedded.mobileprovision") for name in names)
        print(f"PASS: {macho_count} Mach-O files fake-signed; App Group entitlements verified on all {len(BUNDLES)} bundles")
        print(f"TrollStore IPA: {output} ({output.stat().st_size} bytes)")

if __name__ == "__main__":
    main()
