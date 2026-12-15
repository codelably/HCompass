---
name: hcompass-package-create
description: "在 HCompass 2.0 标准入口中生成并注册功能包，校验依赖和模块生命周期。"
---

# 创建功能包

先检查项目的宿主和现有包名。标准工程使用 `node tools/hcompass.cjs add order service` 创建服务包，或用 `node tools/hcompass.cjs add report route` 创建路由包。将示例 ID 换为实际名称，已有目录不得覆盖。自定义入口先确认对应宿主，按 tools/templates 源文件手动接入。

- 服务注册使用 @core/di 的 Container。FeatureModule 和 RouteRegistry 来自 @core/module。
- 默认只填写 moduleId 和必要钩子。不要生成 moduleName、version、空 dependencies 或纯日志方法。
- 工厂注册具体实现。跨包接口和 Key 放在 Shared。初始化确有先后关系时才填写 dependencies。
- 自定义入口在首次 bootstrap 前注册模块，导航宿主先绑定导航。按实例注入服务，禁止从另一个入口的全局容器解析。
- 更新 build-profile.json5、入口 oh-package.json5、本包 Index.ets 和实际装配点。工具已自动更新的内容无需重复添加。
- 执行 node tools/hcompass.cjs check、ohpm install --all 和 hvigorw --mode module -p module=entry@default -p product=default default@PackingCheck。框架仓库另跑 node --test tests/*.test.cjs。验证服务解析或页面跳转，报告未执行的验证。
