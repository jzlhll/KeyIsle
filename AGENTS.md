# 键屿 KeyIsle

- 每次修改应用代码、资源或工程配置后，主动编译 Release 版，替换安装到 `/Applications/键屿 KeyIsle.app` 并启动。仅检查、讨论或修改文档时无需安装。
- 使用 `KeyIsle.xcodeproj` 的 `KeyIsle` scheme。保留 Bundle ID `io.github.jzlhll.TapDeckMac`，沿用本机已安装版本的固定自签证书。用 `codesign -dr -` 核对签名要求，禁止回退到临时签名。
- 先验证新应用的签名及身份，再退出旧版并替换。保留布局和辅助功能授权，确认新版已启动。替换或启动失败时恢复原应用。
