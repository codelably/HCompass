# HCompass Harness 本地客户端

开发机使用 Node.js 24，包内只依赖 Node 内置模块。用 `npm pack` 生成本地 tgz，在独立工程通过 `npm install --offline --ignore-scripts <tgz 路径>` 安装。没有发布到公共仓库。

在宿主仓库启动 `node tools/harness-sdk.cjs --local`。它只提供离线回放。连接串具备控制权限，请勿粘贴到日志、源码或命令行参数。将它作为一行标准输入交给 `node node_modules/@codelably/harness-client/sample.cjs`。默认拒绝审批。

`AgentClient.connect(endpoint)` 完成握手。使用 `create(cwd)`、`prompt(id, text)`、`cancel(id)`。重连原宿主后调用 `load(id, cwd)` 回放对话，再用 `follow(id, lastSeq, receive)` 先补读后跟随。按会话保存最后处理完成的事件序号，不能跨会话复用。回调应同步完成。结束后调用 `close()`。宿主退出时内存历史失效。
