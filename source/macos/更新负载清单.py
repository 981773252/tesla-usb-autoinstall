#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""更新负载清单 payload_manifest.json。

改了 payload/ 里的文件（比如 tesla-autoinstall/config 打开 SR 显示增强、换车型）后，
双击运行本脚本（或终端执行 python3 更新负载清单.py）重新生成清单，
制作工具会按新清单逐文件校验。
"""
import hashlib
import json
import time
from pathlib import Path

BASE = Path(__file__).resolve().parent
PAYLOAD_DIR = BASE / "payload"
MANIFEST_PATH = BASE / "payload_manifest.json"


def main():
    if not PAYLOAD_DIR.is_dir():
        print("缺少 payload 目录：", PAYLOAD_DIR)
        return 1
    files = {}
    total = 0
    for p in sorted(PAYLOAD_DIR.rglob("*")):
        if not p.is_file() or p.name.startswith("._") or p.name == ".DS_Store":
            continue
        rel = p.relative_to(PAYLOAD_DIR).as_posix()
        h = hashlib.sha256()
        with open(p, "rb") as f:
            for chunk in iter(lambda: f.read(1 << 20), b""):
                h.update(chunk)
        size = p.stat().st_size
        files[rel] = {"size": size, "sha256": h.hexdigest()}
        total += size
    manifest = {
        "version": 1,
        "created_at": time.strftime("%Y-%m-%d %H:%M:%S"),
        "total_bytes": total,
        "files": files,
    }
    MANIFEST_PATH.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"已更新负载清单：{len(files)} 个文件，共 {total / 1048576:.1f} MB -> {MANIFEST_PATH.name}")
    for rel, meta in files.items():
        print(f"  {rel}  ({meta['size']} B)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
