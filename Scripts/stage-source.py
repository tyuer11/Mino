#!/usr/bin/python3 -I
"""Export only public project files into an empty, disposable checkout."""

from pathlib import Path
import shutil
import sys

root = Path(__file__).resolve().parents[1]
files = [
    ".gitignore", "Package.swift", "Package.resolved", "Resources/Info.plist",
    "README.md", "LICENSE", "发布 Mino.command", "Mino-v1.0-交互原型.html",
    "docs/Guide.md",
]
patterns = [
    "Sources/**/*.swift", "Tests/**/*.swift", "ReleaseNotes/*.md",
    "Scripts/*.swift", "Scripts/*.sh", "Scripts/*.py",
    "assets/*.png", "assets/*.webp", "assets/*.gif",
]
if len(sys.argv) != 2:
    sys.exit("用法：./Scripts/stage-source.py 空目录")
out = Path(sys.argv[1]).resolve()
out.mkdir(exist_ok=False)
paths = {root / name for name in files}
for pattern in patterns:
    paths.update(root.glob(pattern))
for path in sorted(paths):
    name = path.relative_to(root)
    if any(part.startswith(".") for part in name.parts) and name.as_posix() != ".gitignore":
        continue
    if path.is_symlink() or path.resolve() != path or not path.is_file():
        sys.exit(f"请检查源码清单，文件缺失或为链接：{name}")
    target = out / name
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(path, target)
    target.chmod(0o755 if path.stat().st_mode & 0o111 else 0o644)
