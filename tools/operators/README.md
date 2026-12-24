# HCompass Harness 工作站操作台

本目录是可选的 Node.js 24 工作站服务。应用通过本地 HAR 的 `operatorEndpoint` 接入。默认不启动监听，不向 OHPM 发布。只有 `harness` 和 `harness-agent` 模板带入本目录的源码。

## 首次验证

在本目录中执行 `npm ci --ignore-scripts` 和 `npm test`。网页测试默认使用 Windows 的 Edge，可用 `EDGE_PATH` 覆盖可执行文件。Windows 窗口测试需要桌面会话、WPF、UI Automation 与允许本地脚本的 PowerShell 环境。其他系统会跳过窗口测试。

为服务进程注入独立随机 `HCOMPASS_MCP_TOKEN`，再执行 `npm run demo`。默认仅监听 `http://127.0.0.1:17842/mcp`。与鸿蒙应用联调时同时设置私网 IPv4 `HCOMPASS_MCP_BIND`、匹配地址的证书文件路径 `HCOMPASS_MCP_CERT` 和私钥路径 `HCOMPASS_MCP_KEY`，使用 HTTPS。端口可通过 `HCOMPASS_OPERATOR_PORT` 变更。Ctrl+C 停止，示例工作簿与生成文件保留在控制台给出的临时目录。

演示使用临时 SSH 密钥和本机回环服务、算术函数、自动生成的工作簿、内置网页和独立测试窗口。请勿将其作为生产配置。服务端校验凭据、会话、请求编号和请求结构。任何持有凭据的客户端都能直接使用该端点已登记的资源。请按权限边界拆分端点，给每项服务配置独立的最小权限账号、文件权限、网络和资源限制。不要和工程构建服务共用令牌。

## 登记真实资源

在本目录创建由维护者管理的启动脚本，或从工作站的独立目录引用以下模块。业务脚本、私钥和输出目录应保存在仓库和模板源目录之外。只引入实际需要的提供方。

```js
const { start } = require('./server.cjs')
const { program } = require('./ptc.cjs')
const { document } = require('./document.cjs')
const { browser } = require('./browser.cjs')
const { ssh } = require('./ssh.cjs')
const { bindWindow } = require('./desktop.cjs')
const fs = require('node:fs/promises')

async function main() {
  const env = process.env
  const resources = [
    program({
      id: 'math', title: '计算',
      // 仅允许纯计算示例。接入其他绑定时，在这里核对每次调用的名称、输入和授权。
      approve: async (ticket, signal) => {
        signal.throwIfAborted()
        return ticket.name === 'sum'
      },
      bindings: {
        sum: async (values, signal) => {
          signal.throwIfAborted()
          if (!Array.isArray(values) || !values.every(Number.isFinite)) throw Error('Invalid numbers')
          return values.reduce((a, b) => a + b, 0)
        }
      },
      example: "return await tool('sum', [2, 3])"
    })
  ]
  if (env.REPORT_FILE) {
    resources.push(document({
      id: 'report', title: '月报', file: env.REPORT_FILE, directory: env.REPORT_OUTPUT
    }))
  }
  if (env.PREVIEW_URL) {
    resources.push(browser({
      id: 'preview', title: '受信预览', url: env.PREVIEW_URL, executablePath: env.EDGE_PATH,
      allow: ['/assets/preview.css'],
      controls: {
        heading: { mode: 'read', selector: 'h1', label: '读取标题' },
        text: { mode: 'fill', selector: '#query', label: '填写查询' },
        show: { mode: 'click', selector: '#preview', label: '点击预览' }
      }
    }))
  }
  if (env.REMOTE_HOST) {
    resources.push(ssh({
      id: 'project', title: '远端项目', host: env.REMOTE_HOST, username: env.REMOTE_USER,
      fingerprint: env.REMOTE_HOST_FINGERPRINT, privateKey: () => fs.readFile(env.REMOTE_KEY_FILE),
      root: '/srv/project', files: { note: 'README.txt' }, commands: { version: 'node --version' }
    }))
  }
  if (env.BOARD_PID) {
    resources.push(await bindWindow({
      id: 'board', title: '指定看板', pid: Number(env.BOARD_PID), caption: env.BOARD_TITLE,
      controls: {
        text: { mode: 'set', automationId: 'Message', label: '填写留言' },
        save: { mode: 'invoke', automationId: 'Save', label: '保存留言' },
        result: { mode: 'read', automationId: 'Result', label: '查看结果' }
      }
    }))
  }
  const server = start(resources)
  process.once('SIGINT', () => server.close())
}
main().catch(() => { console.error('Check resource configuration'); process.exitCode = 1 })
```

- 目录支持最多 48 个操作。资源和操作 ID 以英文字母开头，最多 48 个字符，仅允许字母、数字、下划线和连字符。客户端用 `operator_catalog` 枚举，按 `next` 传 `offset` 取下一页。
- `operator_ssh` 使用单独核实的 `SHA256:` 主机指纹、密钥回调和 POSIX 绝对路径。只读取登记目录中单个普通文件。仅在受控目录运行固定命令，禁止把模型文本插入命令。密钥回调接收包含 `credentialId`（默认资源 ID）、主机、指纹、用户与目录的只读参数，以及取消信号。命令前须通过 SFTP 核对目录。回执丢失后，先读 `status` 并由维护者[核对远端结果](https://hcompass.codelably.com/harness/operators.html#ssh)。若须限制目录外访问，应由 SSH 服务器实施账号隔离。
- `operator_ptc` 新建 Worker 和 QuickJS 环境。应只提供受限、无副作用的函数。每个绑定调用都需通过 `approve(ticket, signal)`，没有该回调时拒绝登记。`ticket` 包含 `session`、从 1 开始的 `index`、`name` 和原始 JSON 字符串 `input`。仅明确返回 true 才调度该次输入。可配置 `maxCalls`（1–16），用 `resource.status(session)` 检查运行中的阶段与计数。绝不能将通用派发器、宿主代码执行、凭据或任意网络接口作为绑定。虚拟机内存上限不包括宿主函数占用。
- `operator_document` 只登记审核过的 Office 文件和已存在的私有目录。服务读取快照，独立子进程转换，另存随机命名的产物。请核对字体、公式缓存和版式。文件大小和包结构检查不构成任意不可信文档的安全沙箱。
- `operator_browser` 每个会话独立启动无头 Chromium。请只登记受信页面和必要的同源 GET 资源。控件选择器须唯一，页面本身仍能执行脚本，需要独立网络策略。填入与点击操作先返回预览，再用 `confirm` 和本次 8 位确认码执行。可配置 `identitySelector` 核对当前身份文本。显式关闭浏览器或等待空闲回收。
- `operator_desktop` 使用已登记 PID、启动时间、标题、句柄与控件标识，读取只返回登记的读取控件内容。操作时窗口必须可见且具有焦点。宿主使用 `takeover()`、`await resume()`、`stop()` 和 `audit()` 管理授权与记录。停止后必须重新登记。避免登记能触发付款、对外发送或敏感数据读取的动作。

页面选择「智能体 → 服务 → 操作台」。所有输入都由维护者预先登记的动作解释。发生超时、断线或取消时先核对结果。停止会尝试发送绑定原会话和请求号的取消通知，已经发生的副作用无法自动撤销。
