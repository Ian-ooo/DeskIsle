# Windows 与 Mac 读同一份配置

两端都按 [Schema v1](../schema/v1.md) 读写。Windows 的 `CurrentSchemaVersion` 也是 `1`，写在 JSON 顶层。

- `screenKey`、`createdScreenKey` 是分区上的普通字段，不是附加透传。
- `screenId` 在 Mac 上是数字，在 Windows 上是 `\\.\DISPLAYn`，读取时两种都认。
- 还没建模的字段留在扩展数据里，写回时原样带上。

样例在 `contracts/fixtures/`，由 `tools/schema-validator/validate.py` 检查形状。行为对拍走 `tools/crosscheck`。
