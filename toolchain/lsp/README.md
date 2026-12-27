# yian-lsp 命令行使用文档

`yian-lsp` 是 YIAN 语言服务器。它通过标准输入和标准输出使用 stdio JSON-RPC；协议输出写入 stdout，日志写入 stderr。

```text
Usage: yian-lsp [--stdio] [--compiler-root PATH] [--raw-pointers] [--log-level LEVEL] [--log-file PATH] [--version]
```

| 选项 | 用途 |
| --- | --- |
| `--stdio` | 使用 stdio JSON-RPC 传输。 |
| `--compiler-root PATH` | 指定当前源码检出的资源根；安装后的工具链通常不需要此选项。 |
| `--raw-pointers` | 以 raw 指针模式分析源码；缺省使用 fat 模式。 |
| `--log-level LEVEL` | 设置 stderr 日志级别：`DEBUG`、`INFO`、`WARNING` 或 `ERROR`。 |
| `--log-file PATH` | 将日志追加到指定文件，同时仍写入 stderr。 |
| `-h`、`--help` | 打印用法。 |
| `--version` | 打印服务器版本。 |

参数错误和无效日志级别以状态 `2` 退出；`--help` 与 `--version` 以状态 `0` 退出。服务器运行后的状态由服务进程返回。

## 环境变量

| 变量 | 作用 |
| --- | --- |
| `YIAN_LSP_LOG` | 设置默认日志级别，缺省为 `INFO`；命令行 `--log-level` 覆盖它。 |
| `YIAN_LSP_LOG_FILE` | 设置默认日志文件；命令行 `--log-file` 覆盖它。 |
| `YIAN_LSP_TRACE_FILE` | 追加服务器与 worker 的 JSONL 事件记录。 |
| `YIAN_LSP_PROFILE_FILE` | `YIAN_LSP_TRACE_FILE` 未设置或为空时使用此事件记录路径。 |

VS Code 扩展默认启动 PATH 中的 `yian-lsp`，也可通过 `yian.languageServer.command` 和 `yian.languageServer.args` 指定程序及参数。扩展设置和编辑器使用方式见 [VS Code 扩展指南](../../ide-support/vscode/readme.md)。

完整工具链安装与刷新见[安装与环境指南](../anx/docs/guide/05.install.md)。检查安装结果：

```bash
yian-lsp --version
```

服务器功能、分析行为和协议探针见 [yian-lsp 开发文档](docs/index.md)。
