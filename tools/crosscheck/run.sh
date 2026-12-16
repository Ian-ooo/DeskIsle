#!/usr/bin/env bash
#
# 一键交叉对拍：mac LayoutEngine（真实实现）对 Windows LayoutEngine.cs 的 Python 直译。
# 脚本只保留这一份。mac/Tools/crosscheck/run.sh 与 windows/Tools/crosscheck/run.sh 都转到这里。
#
# 改了 Windows 纯逻辑之后，必须同步本目录的 csharp-crosscheck.py。
# 对拍比的是这份直译，不是磁盘上的 C#。
#
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PYTHON_BIN="${PYTHON_BIN:-python3}"

echo "── 1/3  mac 真实实现（SwiftPM target: CrosscheckDump）──"
( cd "$ROOT/mac" && swift run --disable-sandbox CrosscheckDump ) > "$TMP/mac.json"
if [ ! -s "$TMP/mac.json" ]; then echo "✘ mac 侧跑失败（JSON 为空）"; exit 1; fi
echo "   已产出 $TMP/mac.json"

echo "── 2/3  Windows LayoutEngine.cs 的逐行直译 ──"
"$PYTHON_BIN" "$HERE/csharp-crosscheck.py" -o "$TMP/cs.json"
if [ $? -ne 0 ]; then echo "✘ C# 直译侧跑失败"; exit 1; fi

echo "── 3/3  逐点比对 ──"
"$PYTHON_BIN" "$HERE/compare.py" "$TMP/mac.json" "$TMP/cs.json"
