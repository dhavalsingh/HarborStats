"""Reject extra files, symlinks, copied user data and local build paths."""
from pathlib import Path
import sys

root = Path(sys.argv[1]) / "Contents"
resources = ("App.icns", "probe.py", "storage.py", "gguf.py", "lab_probe.py")
expected = {root / "Resources" / name: Path(name) for name in resources}
expected[root / "Info.plist"] = Path("Info.plist")
expected[root / "Resources/SwiftTerm-LICENSE"] = Path(".build/checkouts/SwiftTerm/LICENSE")
binary = root / "MacOS/HarborStats"
allowed = set(expected) | {binary, root / "_CodeSignature/CodeResources"}
files = set()
for path in root.parent.rglob("*"):
    if path.is_symlink():
        sys.exit("Unexpected symlink in app")
    if not path.is_dir():
        files.add(path)
if files != allowed:
    sys.exit("Unexpected app bundle layout")
for target, source in expected.items():
    if target.read_bytes() != source.read_bytes():
        sys.exit("Resource differs from source: " + source.name)
data = binary.read_bytes()
for value in (str(Path.home()), str(Path.cwd()), "/Users/", "/Volumes/", "BEGIN OPENSSH PRIVATE KEY"):
    for encoding in ("utf-8", "utf-16le", "utf-16be"):
        if value.encode(encoding) in data:
            sys.exit("Found a private key marker or local build path")
print("Verified app file list, resources and executable paths")
