#!/bin/bash
# Tesla 离线安装盘制作工具 · macOS 启动器（双击运行）
cd "$(dirname "$0")" || exit 1

PY="$(command -v python3 || true)"
if [ -z "$PY" ] && [ -x /usr/bin/python3 ]; then PY=/usr/bin/python3; fi
if [ -z "$PY" ]; then
  echo "未找到 python3。请先安装 Python 3（https://www.python.org/downloads/ 或 xcode-select --install）。"
  read -r -p "按回车键退出…" _
  exit 1
fi

exec "$PY" maker_app.py "$@"
