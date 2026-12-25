#!/usr/bin/python3 -I
"""Write Finder's layout directly on the mounted Mino image, without Apple Events."""

import hashlib
import os
from pathlib import Path
import sys
import tempfile
import unicodedata
from urllib.request import urlopen


def load_wheel(path, digest):
    """Cache pure-Python build tools locally. Verify before every import."""
    default = Path(__file__).resolve().parents[1] / ".build" / "dmg-layout"
    cache = Path(os.getenv("MINO_DMG_CACHE", default))
    cache.mkdir(parents=True, exist_ok=True)
    wheel = cache / Path(path).name
    if not wheel.exists() or hashlib.sha256(wheel.read_bytes()).hexdigest() != digest:
        with urlopen("https://files.pythonhosted.org/packages/" + path, timeout=30) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != digest:
            sys.exit(f"DMG 工具校验失败：{wheel.name}")
        with tempfile.NamedTemporaryFile(dir=cache, delete=False) as pending:
            pending.write(data)
        os.replace(pending.name, wheel)
    sys.path.insert(0, str(wheel))


def write_layout(root):
    background = root / ".background" / "mino.tiff"
    if not (root.is_mount() and background.is_file() and (root / "Mino.app").is_dir()
            and (root / "Applications").is_symlink()
            and os.readlink(root / "Applications") == "/Applications"):
        sys.exit("请指定已挂载、包含 Mino.app、Applications 链接和背景图的磁盘映像根目录。")

    # MIT-licensed ds_store and mac_alias (https://github.com/dmgbuild).
    load_wheel(
        "47/bf/b1c10362a0d670ee8ae086d92c3ab795fca2a927e4ff25e7cd15224d3863/"
        "ds_store-1.3.1-py3-none-any.whl",
        "fbacbb0bd5193ab3e66e5a47fff63619f15e374ffbec8ae29744251a6c8f05b5",
    )
    load_wheel(
        "39/a1/4136777ed6a56df83e7c748ad28892f0672cbbcdc3b3d15a57df6ba72443/"
        "mac_alias-2.2.2-py3-none-any.whl",
        "504ab8ac546f35bbd75ad014d6ad977c426660aa721f2cd3acf3dc2f664141bd",
    )
    from ds_store import DSStore
    from mac_alias import Alias

    # Preserve the on-disk IDs, but never embed the builder's temporary mount path.
    alias = Alias.for_file(unicodedata.normalize("NFC", str(background)))
    if alias.target.posix_path != b"/.background/mino.tiff":
        sys.exit("无法为安装背景建立卷内别名。")
    alias.volume.posix_path = b"/Volumes/" + alias.volume.name

    with DSStore.open(str(root / ".DS_Store"), "w+") as store:
        folder = store["."]
        folder["vSrn"] = ("long", 1)
        folder["icvl"] = ("type", b"icnv")
        folder["bwsp"] = {
            "WindowBounds": "{{180, 130}, {700, 440}}",
            "ShowToolbar": False,
            "ShowSidebar": False,
            "ContainerShowSidebar": False,
            "SidebarWidth": 180,
            "ShowStatusBar": False,
            "ShowPathbar": False,
            "ShowTabView": False,
            "PreviewPaneVisibility": False,
        }
        folder["icvp"] = {
            "viewOptionsVersion": 1,
            "backgroundType": 2,
            # Finder validates all three color fields even in picture mode.
            "backgroundColorRed": 1.0,
            "backgroundColorGreen": 1.0,
            "backgroundColorBlue": 1.0,
            "backgroundImageAlias": alias.to_bytes(),
            "arrangeBy": "none",
            "gridSpacing": 100.0,
            "gridOffsetX": 0.0,
            "gridOffsetY": 0.0,
            "scrollPositionX": 0.0,
            "scrollPositionY": 0.0,
            "iconSize": 116.0,
            "textSize": 14.0,
            "labelOnBottom": True,
            "showIconPreview": False,
            "showItemInfo": False,
        }
        store["Mino.app"]["Iloc"] = (173, 213)
        store["Applications"]["Iloc"] = (527, 213)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("用法：./Scripts/dmg-layout.py 磁盘映像挂载点")
    write_layout(Path(sys.argv[1]).resolve())
