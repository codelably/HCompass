# HCompass 2.2.0 发布检查

本次候选覆盖 [Framework、Kits 与 Harness](README.md)。[更新日志](CHANGELOG.md)记录面向开发者的变化。应用示例采用 2.2.0，新建工程从 1.0.0 开始，各 HAR 独立管理版本。

## 发布顺序

| 顺序 | OHPM 包 | 版本 | 前置条件 |
| --- | --- | --- | --- |
| 1 | `@codelably/cordis` | 1.0.0 | 无外部依赖 |
| 1 | `@codelably/harness-llm` | 1.0.0 | 无外部依赖 |
| 1 | `@codelably/harness-ui` | 1.0.0 | `@ibestservices/ibest-ui-v2` 1.1.1 |
| 2 | `@codelably/harness` | 1.0.0 | Cordis 和 Harness LLM 1.0.0 均可安装 |
| 2 | `@codelably/harness-computer` | 0.1.0 | Harness LLM 1.0.0 可安装，包内包含 ARM64 和 x86_64 原生库 |

HCastHub 1.0.0 已上架。本轮只做构建与兼容性检查，保留 GPL-3.0 许可和第三方声明。后续如需更新中心仓中的文件，应另行递增版本。

## 代码与文档

在干净的源码工作区使用 Node.js 24、API 23 SDK 和配套 Native 工具链。将 `ohpm`、`hvigorw` 加入 PATH。系统智能体模板另需 API 24。完整本机回归可通过 `HCOMPASS_TYPESCRIPT` 指向 SDK 中的 `typescript.js`，通过 `HCOMPASS_PTY` 指向可加载的 `node-pty` 包目录。核对测试摘要中的跳过项。

```sh
node tools/hcompass.cjs check
node scripts/check-kits.cjs
node tools/harness-registry.cjs check
node tools/harness-native.cjs check
node --test tests/*.test.cjs
ohpm install --all
hvigorw --mode module -p module=module@default -p product=default test
```

文档在[独立仓库](https://github.com/codelably/hcompass-docs)维护。在文档仓库根目录执行 `npm ci` 和 `npm run docs:check`。检查首页的三个产品入口、[Kits 目录](https://hcompass.codelably.com/kits/)、六个库的主页和教程截图。文档上线后，从站外逐个访问清单中的 `homepage`，确认内容与候选版本相符。

## 构建并检查 HAR

在源码根目录执行以下 PowerShell 命令。每次从同一份候选源码重新构建，避免混用历史调试包。

```powershell
foreach ($kit in 'cordis','harness_llm','harness_ui','harness','harness_computer','hcasthub') {
  hvigorw --mode module -p "module=codelably_${kit}@default" -p product=default -p buildMode=release assembleHar
  if ($LASTEXITCODE) { throw "构建失败 $kit" }
}
node scripts/check-kits.cjs --archives .
```

产物位于各模块的 `build/default/outputs/default/`。在隔离工程构建时，把最后的 `.` 替换为含 `kits/` 的构建工程根目录。保存输出的 SHA-256，与待提交文件逐个核对。检查脚本覆盖清单、作者联系方式、主页、版本说明、入口、包内链接和原生库架构。提交到 OHPM 时逐个选用表中的 HAR。

- 在无 HCompass 源码的新宿主中，使用本地 HAR 验证插件启停、流式模型接口、离线任务、界面编译与设备能力判断。按各库 README 为本地间接依赖配置根工程 `overrides`。跨库依赖在 HAR 内应保留发布版本。
- 按[模板说明](https://hcompass.codelably.com/framework/intro/scaffold.html)生成六个工程。检查双 HAP 的两个入口、模板签名隔离和普通模板的依赖裁剪。按[测量说明](packages/harness-workbench/README.md#复测工作台包体)复测工作台体积。
- 手机验证首次配置和图文会话。PC 验证任务授权、应用中心当前可见页、跨窗口核对、停止及拒绝授权。使用测试内容，禁止将真实密钥、用户画面或私有工作区带入示例。A2A 联调暂不列为本版交付能力。

## 正式发布前

- [ ] 分别复核源码仓和文档仓的提交清单，排除缓存、日志、自动生成的构建文件与本机配置。核实历史测试签名的用途。正式签名和发布密钥必须独立保管，如曾公开有效凭据，应先撤销或轮换。
- [ ] 复核许可、第三方声明与版本。完成签名和实机验证后再分发应用。记录源码与文档两边的提交号，以及最终产物的校验值。
- [x] 部署文档并核验公网链接。源码 `ea6857d` 引用的 39 个文档页面均返回 HTTP 200，38 个不同的章节锚点均可定位。六个 HAR 的 `homepage` 均指向对应能力库，五个待上架 HAR 中的主页和 README 与源码一致。
  - 对照文档仓 `b44d822` 验证了三个产品入口、两部视频的分段加载和字幕。横版使用指南可在线播放，章节菜单共 16 项。
- [ ] 按依赖顺序提交 HAR。每批审核通过后，在不含本地覆盖的空项目中从 OHPM 安装对应版本，验证间接依赖、编译和运行。
- [ ] 更新各处的可安装状态、版本日期和发行说明，确认对应 Git 标签。出现问题时暂停依赖包的提交，修复后用新版本重新验证。
