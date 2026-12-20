# ZIP 压缩与解压动作

## 范围

- 只支持 ZIP 格式；压缩只处理单个文件夹，解压只处理单个 `.zip` 文件。
- 不创建加密 ZIP；解压加密或损坏的 ZIP 失败时给出提示。
- 不提供多选打包、解压到多个目标等扩展能力。

## 菜单显隐

- 只有对选中项目右键（`contextualMenuForItems`）时才考虑这些动作。
- 恰好选中一个文件夹：显示「Compress to ZIP」。
- 恰好选中一个 `.zip` 文件：显示「Extract Here」和「Extract to Folder…」。
- 多选、混合选择以及空白处、侧边栏、工具栏菜单都不显示 ZIP 动作。
- 共享的选中项规则在 `Shared/ActionSelectionRules.swift`；扩展用它过滤菜单，主程序在收到点击后再次校验。

## 行为

- **压缩**：用系统 `ditto -c -k --sequesterRsrc --keepParent` 把文件夹压成暂存 ZIP，成功后移动到文件夹所在目录，命名为 `<文件夹名>.zip`。同名文件已存在时自动使用 `Foo 2.zip` 这样的名字，不覆盖。
- **解压到当前目录**：解压到 ZIP 所在目录。分类时忽略隐藏项（如 `.DS_Store`）和 `__MACOSX`：如果只有一个可见顶层文件夹，就直接使用该文件夹；否则新建与 ZIP 同名的文件夹。隐藏元数据尽量搬到目标目录，不覆盖已有同名文件。
- **解压到指定文件夹**：用 `NSOpenPanel` 选择目标目录（可以新建），产物规则与「解压到当前目录」相同；选中的目录保存为 security-scoped bookmark。
- 压缩和解压都先写入目标目录内的隐藏暂存项，成功后再移动到唯一名称；如果在选名后被其他操作抢占，会重新选名重试，失败时清理暂存并提示。
- `ditto` 的 stderr 写入临时文件，进程退出后再读取；避免大量错误输出填满管道导致操作卡死。
- 完成后在 Finder 中选中产物；失败时显示通用错误提示并记录详细日志。

## 沙盒与权限

- 复用现有 bookmark 授权流程：首次操作某个目录时提示授权，之后不再提示。
- 不新增 entitlement；不绕过 App Sandbox。

## 相关代码与测试

- 执行：`RClick/Runtime/ZipService.swift`、`RClick/Runtime/ActionService.swift`
- 菜单显隐：`Shared/ActionSelectionRules.swift`、`FinderSyncExt/FinderSyncExt.swift`
- 动作定义与本地化：`Shared/RCBase.swift`、`RClick/Model/ActionEntity.swift`、`RClick/Localizable.xcstrings`
- 测试：`RClickTests/ZipServiceTests.swift`、`RClickTests/ActionSelectionRulesTests.swift`、`RClickTests/ActionBackfillTests.swift`
