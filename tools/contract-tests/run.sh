#!/usr/bin/env bash
# 契约样例校验。布局行为对拍见 tools/crosscheck/run.sh。
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
python3 "$ROOT/tools/schema-validator/validate.py"
