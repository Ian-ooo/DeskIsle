#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""校验 contracts/fixtures 是否符合 Schema 读取约定。

不改用户配置，也不替代 tools/crosscheck 的行为对拍。
退出码 0 表示样例全部符合 manifest。
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT / "contracts" / "fixtures"
ALLOWED = {"portal", "notes", "todo", "invoice"}


def fail(msg):
    print(f"FAIL {msg}")
    return False


def as_int(value):
    if isinstance(value, bool) or not isinstance(value, int):
        return None
    return value


def version_of(doc):
    top = as_int(doc.get("schemaVersion"))
    if top is not None:
        return top, "top"
    return None, "missing"


def check(entry):
    path = FIXTURES / entry["file"]
    doc = json.loads(path.read_text(encoding="utf-8"))
    ok = True
    if not isinstance(doc, dict):
        return fail(f"{entry['file']}: 根必须是对象")
    if not isinstance(doc.get("partitions"), list):
        ok = fail(f"{entry['file']}: partitions 必须是数组") and ok
    ver, where = version_of(doc)
    if ver != entry["schemaVersion"] or where != entry["versionLocation"]:
        ok = fail(
            f"{entry['file']}: 版本期望 {entry['schemaVersion']}@{entry['versionLocation']}，"
            f"实际 {ver}@{where}"
        ) and ok
    for part in doc.get("partitions") or []:
        if not isinstance(part, dict):
            ok = fail(f"{entry['file']}: 分区不是对象") and ok
            continue
        if not part.get("id") or not isinstance(part.get("id"), str):
            ok = fail(f"{entry['file']}: 分区缺少 id") and ok
        kind = part.get("type")
        if kind not in ALLOWED:
            ok = fail(f"{entry['file']}: 未知类型 {kind}") and ok
        for key in entry.get("passthrough") or []:
            if key not in part:
                ok = fail(f"{entry['file']}: 分区 {part.get('id')} 缺少透传字段 {key}") and ok
    if ok:
        print(f"OK   {entry['file']}")
    return ok


def main():
    manifest = json.loads((FIXTURES / "manifest.json").read_text(encoding="utf-8"))
    results = [check(item) for item in manifest["fixtures"]]
    if not all(results):
        return 1
    print(f"共 {len(results)} 个契约样例")
    return 0


if __name__ == "__main__":
    sys.exit(main())
