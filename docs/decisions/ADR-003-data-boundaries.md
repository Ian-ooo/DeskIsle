# ADR-003 数据边界

配置和业务按四类分开看：Product Data、Device Data、Platform Data、User Files。定义见 `docs/architecture/overview.md`。

窗口坐标、显示器稳定键是设备数据，不写进鸿蒙移动端模型。用户文件留在磁盘上，配置里只保存路径引用。PIN 明文只进钥匙串或 DPAPI，配置里只存 `passcodeHash`。
