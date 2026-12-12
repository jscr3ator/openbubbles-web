"""Package a fresh build as a single Linux x86-64 executable shell archive."""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import subprocess
import sys
import tarfile
from urllib.parse import unquote, urlparse

output = Path(sys.argv[1])
sdk = Path(sys.argv[2]).resolve().parent.parent
payload = BytesIO()
with tarfile.open(mode="w:gz", fileobj=payload, compresslevel=6) as archive:
    def add(source, target):
        source = Path(source)
        if not source.is_file() or source.is_symlink():
            raise ValueError(source)
        info = tarfile.TarInfo("app/" + target)
        info.size = source.stat().st_size
        info.mode = 0o700 if target in ("start", ".runtime/obweb") else 0o600
        with source.open("rb") as stream:
            archive.addfile(info, stream)

    add("packaging/start", "start")
    add("packaging/arm64.sh", "arm64.sh")
    for name in ("obweb", "librust_lib_bluebubbles.so", "OPENBUBBLES-LICENSE"):
        add(".runtime/" + name, ".runtime/" + name)
    for asset in subprocess.check_output(["git", "ls-files", "web"], text=True).splitlines():
        add(asset, asset)
    add(sdk / "LICENSE", "licenses/dart.txt")
    for package in json.loads(Path(".dart_tool/package_config.json").read_text())["packages"]:
        if package["name"] != "obweb":
            root = Path(unquote(urlparse(package["rootUri"]).path))
            add(root / "LICENSE", "licenses/" + package["name"] + ".txt")

header = Path("packaging/install.sh").read_text()
header = header.replace("@LINE@", str(header.count("\n") + 1))
header = header.replace("@HASH@", sha256(payload.getbuffer()).hexdigest())
with output.open("wb") as installer:
    installer.write(header.encode())
    installer.write(payload.getbuffer())
output.chmod(0o755)
