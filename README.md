<!--p align="center">
  <img alt="HCompass Logo" src="https://hcompass.codelably.com/storecache_/hcompass/assets/images/logo.svg" width="100">
</p-->

<div align="center">
    <img alt="HCompass Logo" src="https://hcompass.codelably.com/storecache_/hcompass/assets/images/hcompass.svg" alt="HCompass" width="350">
</div>
<div align="center">
  <a href="https://gitcode.com/codelably/HCompass"><img alt="AtomGit G-Star" src="https://gitcode.com/codelably/HCompass/star/new_badge.svg"></a>
</div>

<p align="center">
  模块化、可复用的 HarmonyOS 快速开发框架
</p>

<p align="center">
  像搭积木一样快速构建鸿蒙应用
</p>

<p align="center">
  <a href="https://github.com/codelably/HCompass">GitHub</a> |
  <a href="https://atomgit.com/codelably/HCompass">AtomGit</a> |
  <a href="https://hcompass.codelably.com">文档</a>
</p>

---

## 介绍

HCompass 是一个基于 **HarmonyOS NEXT / ArkTS / ArkUI** 的快速开发框架，设计初衷是打造一个"模块化、可复用、开源"的开发生态。

- **模块化**：以"功能包"为核心单元，每个功能包都是一个独立的业务模块，可以单独开发、测试和复用。
- **可复用**：通过封装通用组件、工具或页面等模块，让研发人员无需深入了解细节，即可专注于上层业务的开发。
- **开源生态**：鼓励开发者贡献开源功能包，不断积累迭代通用的核心模块，形成共享生态，减少重复劳动。

![手机端效果图](https://hcompass.codelably.com/storecache_/hcompass/assets/images/preview/mobile.png)

## 架构设计

HCompass 采用 **四层架构** 设计，从下到上依次为：

<div>
    <img alt="HCompass Logo" src="https://hcompass.codelably.com/storecache_/hcompass/assets/images/framework-structure.svg" width="800">
</div>

每一层的边界职责如下：

| 层级 | 职责 | 说明 |
|------|------|------|
| **Entry** | 应用入口 | 初始化框架、注册功能包、配置路由、启动应用 |
| **Packages** | 业务功能包 | 独立的业务模块，通过 DI 注入实现解耦 |
| **Shared** | 共享契约 | 定义功能包之间的服务接口、共享状态和类型 |
| **Core** | 框架核心 | 与业务无关的通用能力，可直接复用到其他项目 |

功能包内部采用 **MVVM** 架构，View 层仅负责渲染，所有业务逻辑封装在 ViewModel 中。

## 核心特性

- **依赖注入（DI）**：轻量级 DI 容器，支持单例模式、子容器和类型安全，实现模块间解耦
- **导航系统**：统一的页面路由管理，支持路由注册、参数传递、路由守卫和拦截器
- **网络请求**：基于 Axios 封装的 HTTP 客户端，支持拦截器链、统一错误处理和请求配置
- **基础父类**：提供 BaseViewModel、BaseNetWorkViewModel、BaseNetWorkListViewModel 等基类，内置 loading/error/success 状态管理和分页逻辑
- **设计系统**：内置布局百分比常量、间距组件、属性扩展和增强容器组件
- **模块管理**：功能包注册和生命周期管理，支持模块初始化、服务注册和路由注册
- **数据库**：基于 IBest ORM 的本地数据库封装
- **状态管理**：使用 V2 版本 API（@ObservedV2 / AppStorageV2 / PersistenceV2）
- **UI 组件库**：集成 IBest-UI-V2，提供丰富的开箱即用 UI 组件

## 项目结构

```
HCompass/
├── entry/                  # 应用入口模块
│   └── src/main/ets/
│       ├── entryability/   # EntryAbility 初始化
│       ├── navigation/     # 导航主机
│       └── view/           # 入口页面
│
├── core/                   # 框架核心层
│   ├── base/               # 基础父类（ViewModel 基类）
│   ├── common/             # 通用模块（常量、枚举）
│   ├── components/         # 通用 UI 组件
│   ├── database/           # 数据库封装（IBest ORM）
│   ├── designsystem/       # 设计系统（颜色、间距、字体）
│   ├── di/                 # 依赖注入容器
│   ├── ibestui/            # IBest-UI-V2 组件库封装
│   ├── layoutstate/        # 布局状态管理
│   ├── module/             # 模块注册和管理
│   ├── navigation/         # 导航系统（路由配置）
│   ├── network/            # 网络请求（Axios 封装）
│   └── util/               # 工具类（Logger、ContextUtil 等）
│
├── shared/                 # 共享契约层
│   ├── contracts/          # 契约定义（服务接口）
│   ├── state/              # 共享状态
│   └── types/              # 类型定义
│
├── kits/                   # 可独立使用的三方库能力
│   └── hcasthub/           # 局域网镜像接收端
│
├── packages/               # 业务功能包层
│   ├── auth/               # 认证功能包
│   ├── demo/               # 示例功能包
│   ├── main/               # 主页功能包
│   └── user/               # 用户功能包
│
└── README.md               
```

## 快速开始

### 环境要求

- HarmonyOS 6.1.0（API 23），兼容该 SDK 的 DevEco Studio 或 command-line-tools
- Node.js 24 用于脚手架验证和逻辑测试

### 创建 HCompass 项目

```bash
git clone https://github.com/codelably/HCompass.git
cd HCompass
node tools/hcompass.cjs init ../Shop minimal com.example.shop
cd ../Shop
node tools/hcompass.cjs add order service
node tools/hcompass.cjs add report route
node tools/hcompass.cjs check
ohpm install --all
hvigorw -p product=default assembleHap
```

将 minimal 换成 multi 可生成双 HAP 工程。full 包含五个示例包，no-demo 去掉演示包与相关卡片。请在完整源码仓库执行 init 并使用新目录，生成器不复制签名或本地 SDK 配置。打开新工程后为实际包名配置签名。

### 构建与回归

在框架根目录运行以下命令。Windows PowerShell 7 也可用 `./tools/build.ps1` 完成依赖检查、安装和打包。

```bash
node --test tests/*.test.cjs
ohpm install --all
hvigorw --mode module -p module=module@default -p product=default test
hvigorw --mode module -p module=entry@default -p product=default default@PackingCheck
```

使用兼容的 OpenHarmony 本地测试签名时，向构建脚本传入 `-SigningDir` 或设置 `HCOMPASS_SIGNING_DIR`。未配置时只打包。不要将凭据和签名输出提交到仓库。详见 [2.0 版本说明](CHANGELOG.md)。

## Kits 能力库

[HCastHub](kits/hcasthub/README.md) 提供局域网屏幕镜像接收、伴音和会话控制。可独立接入普通 HAP，已使用 HarmonyOS API 23 SDK 验证 ARM64 构建和接入。

四种脚手架模板均不包含 Kits。只在使用该能力的模块中引入依赖，按各 Kit 的说明配置权限并核对许可。

## 功能包开发

`FeatureModule` 只要求稳定的 moduleId。按需实现注册与生命周期方法，只有确实需要等待其他模块完成初始化时才声明 dependencies。新宿主使用 `ModuleHost`，先绑定导航栈，再注册和等待启动，最后在入口销毁时调用 destroy。完整示例保留原有的全局便捷访问方式，多入口模板把容器和路由表隔离在各自的宿主内。

参阅[模块运行时与启动诊断](core/module/README.md)。

## 技术栈

| 技术 | 版本    | 用途 |
|------|-------|------|
| HarmonyOS NEXT | -     | 开发平台 |
| ArkTS / ArkUI | -     | 开发语言与 UI 框架 |
| @ohos/axios | 2.2.7 | HTTP 请求 |
| @ibestservices/ibest-ui-v2 | 1.1.1 | UI 组件库 |
| @ibestservices/ibest-orm | 2.0.3 | 数据库 ORM |

## 致谢

本项目的灵感来源于 [HarmonyKit](https://gitee.com/Joker-x-dev/HarmonyKit) 开源项目，感谢其作者 **Joker.X** 在鸿蒙快速开发框架方面的探索与贡献。HCompass 在其基础上进一步发展，完善了四层架构设计、依赖注入机制和高内聚、低耦合的模块化体系。

同时感谢以下开源项目的支持：

- [IBest-UI-V2](https://github.com/ibestservices/ibest-ui-v2) - 鸿蒙 UI 组件库
- [IBest-ORM](https://github.com/nicest-org/ibest-orm) - 鸿蒙数据库 ORM
- [@ohos/axios](https://ohpm.openharmony.cn/#/cn/detail/@ohos%2Faxios) - HTTP 请求库

## 参与贡献

欢迎提交 Issue 和 Pull Request 参与项目建设。

## 许可证

HCompass 框架采用 MIT 许可。可选 Kit 以各自目录中的许可证为准。[HCastHub](kits/hcasthub/LICENSE) 使用 GPL-3.0，集成和分发前请核对相关要求。
