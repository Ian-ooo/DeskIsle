# ADR-005 一致性验证

可跨端定义的结果用同一组 Fixtures 比较：布局、排序、状态转换、配置迁移。窗口动画、通知样式、标题栏像素不参与对拍。

对拍脚本在 `tools/crosscheck`。两端的 `Tools/crosscheck/run.sh` 只负责转到这一份。契约样例由 `tools/schema-validator` 检查形状，不替代行为对拍。
