# XcodeZH

面向 Xcode 27 与 Beta 的实验性简体中文工具。原版 Xcode 永远不修改；所有变化只发生在 APFS 克隆中。

当前版本：`1.0.5-experimental`。

## 三种模式

1. **安全资源汉化**：复制英文 `.lproj` 为 `zh-Hans.lproj`，翻译可解析的 `.strings/.stringsdict`；另外只修改经过审校的插件显示字段和项目模板显示字段。
2. **实验运行时汉化**：通过专用启动器加载本地动态库，翻译菜单、非编辑控件和经过探针验证的 SwiftUI 字面量。普通 Finder 启动不会加载。
3. **只读研究扫描**：统计语言资源、可解析文件、词典命中、编译 NIB 和 `NULLcanary`，不修改应用。

工具不会修改文本或二进制 `.xcspec`、编译 NIB、`NULLcanary`、SDK 运行时、用户项目或原版可执行文件；不会关闭或指导关闭 SIP。`TemplateInfo.plist` 只允许修改 `Name`、`Summary`、`Description`、选项显示名称/说明和 `ValueTitles`，标识符、默认值、节点与定义保持原样。

## 安装与使用

### 一条命令安装并启动

打开“终端”，粘贴下面这条命令并回车：

```bash
/bin/bash -c "$(/usr/bin/curl -fsSL https://raw.githubusercontent.com/brucewong666/Xcode-zh/main/install.sh)"
```

安装脚本会下载 `1.0.5-experimental` Release、核对 SHA-256，将完整工具安装到 `~/Applications/XcodeZH`，然后直接打开操作菜单。若该目录已有旧版本，脚本会先将旧目录改名备份，不会直接删除。

不想直接运行网络脚本时，可以先[查看 `install.sh`](https://github.com/brucewong666/Xcode-zh/blob/main/install.sh)，确认内容后再执行；也可以使用下面的手动方式。

### 手动安装

1. 解压完整的 `XcodeZH` 文件夹到 Mac，不能只复制 `.command`。
2. 在终端执行：

   ```bash
   chmod +x /你的路径/XcodeZH/XcodeZH.command
   ```

3. 双击 `XcodeZH.command`，选择操作，再选择 Beta 或正式版。

默认路径：

| 版本 | 原版 | 汉化副本 |
|---|---|---|
| Beta | `/Applications/Xcode-beta.app` | `/Applications/Xcode-beta-ZH.app` |
| 正式版 | `/Applications/Xcode.app` | `/Applications/Xcode-ZH.app` |

也可以使用命令行：

```bash
./XcodeZH.command --install beta
./XcodeZH.command --safe beta
./XcodeZH.command --experimental beta
./XcodeZH.command --scan beta
./XcodeZH.command --status beta
./XcodeZH.command --restore beta
./XcodeZH.command --remove beta
```

第二个参数可替换为 `stable`。

## 实验模式的边界

- 首次运行会用本机 `clang` 与 `swiftc` 编译运行时层，并对汉化副本应用允许本地动态库加载的最小 entitlement。
- 启动器先运行 SwiftUI ABI/内存探针和菜单探针；全部通过后才启动完整运行时层。
- 动态库加载后会立即清除当前进程的 `DYLD_*` 注入变量，避免 Xcode 的 `arm64e` 辅助进程继承不兼容的动态库。
- 运行时只做 `translations.json` 中的精确匹配，不调用网络翻译。
- 不修改源代码编辑器、控制台或用户输入；构建设置大纲中未进入编辑状态的、词典精确命中的系统行标题会仅在界面层显示中文。
- 未命中文字保留英文；过滤后的候选词仅写入本机 `~/Library/Application Support/XcodeZH/`。
- 如果 macOS/SIP阻止加载，工具停止并保留日志，不降低整机安全。
- 实验 Xcode 运行期间终端会保持打开；正常退出或终端收到中断信号后，工具会恢复实验前的 entitlement 和安全签名。每次实验前也会先重建安全签名基线，避免失败重试残留实验权限。若电脑异常断电，使用“恢复干净克隆”。
- 顶部菜单、欢迎页和设置页是当前重点覆盖区域；由私有框架动态生成、未经过词典审校或不是字面量的文本仍可能保持英文。

## 1.0.5 修复与覆盖

- 审校词典扩充到 1419 条，继续覆盖菜单、导航器空状态、设置提示、快捷键命令、项目配置、软件包依赖、文件模板、预览和源代码管理流程。
- 将旧版每 2 秒轮询升级为 AppKit 控件创建、窗口更新和窗口激活事件触发的合并扫描；0.5 秒低频定时器只作为私有 SwiftUI 重建漏报时的兜底。
- 为 `AttributedString` 与 `Text(AttributedString)` 增加调用方受限的精确钩子，保留原有字体、颜色和链接属性，补齐 SwiftUI 富文本提示。
- 构建设置大纲中的系统行标题采用“限定大纲 + 精确词典 + 非编辑状态”规则显示中文，不改写构建值、项目文件或正在编辑的字段。
- 对快捷键标题增加 IDEKit 私有模型的精确词典读取钩子；专有名词、用户名称和未审校文本保持原样。
- 增加 `LocalizedStringKey` 与 `LocalizedStringResource` 字面量拦截；欢迎页的打开、克隆、新建项目和空列表提示可显示中文。
- 设置侧栏的 8 个 SwiftUI 内置标题使用调用方范围校验的精确拦截，避免同名字符串影响项目内容或其他界面。
- 对欢迎页、设置面板和新建项目助手增加严格的 ID + 预期英文值元数据覆盖；Xcode 内容变化时会跳过，不做猜测写入。
- 对 457 个内置 `TemplateInfo.plist` 从原版重新建立基线，只翻译显示白名单字段，并检查模板占位符与所有非显示字段完全不变。
- 补充资源采用确定性管理：删除词典中的托管键会恢复英文基线或移除，不会残留旧翻译。
- 增加符号链接逃逸、硬链接覆盖、Swift ABI 所有权、25 万次初始化内存上限、日志去重和异常清理测试。
- 退出、中断或启动失败后必须恢复安全签名并验证实验 entitlement 已清除；无法确认时会停止并警告不要启动副本。

## 旧版本恢复

v0.3 曾修改文本 `.xcspec`，但实测 Xcode 27 不读取这些文本镜像。新版每次执行安全汉化都会先从相同 Build 的原版恢复全部 `.xcspec`。如果原版和副本 Build 不同，工具拒绝增量操作，必须选择“恢复干净克隆”。

## 日志与状态

- 工具日志：`~/Library/Logs/XcodeZH/`
- 运行时命中与未命中：`~/Library/Application Support/XcodeZH/<beta|stable>/`
- 管理标记：汉化副本的 `Contents/Resources/.xcodezh-managed`

“检查状态”会显示版本、Build、当前模式、翻译数量、签名、运行状态和运行时统计。

## 实机验收

在发布或上传 GitHub 前必须在目标 Mac 上完成：

1. 安全模式和实验模式均能启动，SwiftUI 与菜单探针均通过。
2. 实验模式顶部 `File/Edit/View/Product/Debug/Window/Help` 出现中文。
3. 项目名、代码、控制台和路径保持原样。
4. 新建项目、Build、Run、Test、断点、Git和设置窗口正常。
5. 原版 Xcode 独立启动不加载翻译层。
6. 恢复与删除只影响带管理标记的汉化副本。

已在 Apple Silicon、Xcode 27.0 beta 4（Build `25183.64.12`）上完成以下验证：

- 注入探针通过，完整运行时层成功加载。
- 顶部 `File/Edit/View/Find/Navigate/Editor/Product/Debug/Integrate/Window/Help` 均显示中文。
- 展开“文件”菜单后，常用命令与多级子菜单显示中文。
- 欢迎页的打开、克隆、新建项目和空列表提示均显示中文；设置侧栏 12 个项目全部显示中文，导航、位置、编辑、Apple 账户及快捷键主要内容已汉化。
- 已实测导航器连续切换与“导航 → 位置 → 导航”往返切换，空状态、导航选项和位置说明即时显示中文且未掉回英文。
- 运行时命中日志按来源与键去重，避免长期会话重复增长；日志中未再出现 `arm64e` 插入库架构错误。
- 退出实验进程后 entitlement 为空，`codesign --verify --deep --strict` 通过，状态恢复为 `safe`。

当前实机的 SIP 已由用户环境预先关闭，本工具没有更改该设置。因此，在 SIP 保持开启的机器上完成同样验证仍是正式发布前的门槛。

### 为什么有些内容仍需运行时层

Xcode 27 同时使用传统 `.strings/.stringsdict`、插件元数据、SwiftUI 字面量、富文本和私有模型动态生成界面。因此本工具是“静态 `zh-Hans` 资源 + 本地精确运行时补齐”的混合汉化包，不是联网实时翻译。可由资源系统提供的文字在启动前已经写入汉化副本；只有 Apple 未暴露本地化键的固定界面文字才在创建控件时由运行时词典替换。事件触发修复后通常应在首次显示时完成；若私有 SwiftUI 页面未发出可观察事件，0.5 秒兜底扫描可能仍造成一次短暂延迟。

本项目是非官方实验工具，与 Apple 无关。Xcode 是 Apple Inc. 的商标。
