# Yian 工具链开发文档

本目录收录语言服务器和格式化器的内部实现文档。`anx` 与 `yianc` 的开发文档分别位于
[toolchain/anx/docs](../../toolchain/anx/docs/index.md) 和
[toolchain/yianc/docs](../../toolchain/yianc/docs/index.md)。

- **语言服务器**（27）：`lsp/` 中的原生协议服务、调度与分发。
- **格式化器**（28）：独立 `yian-fmt` 命令的源码排版规则、注释与空行的恢复、五条不变式与三个入口。

## 目录 · 语言服务器与格式化器

| 章 | 标题 | 对应源文件 |
|----|------|-----------|
| [27](27.language_server.md) | 语言服务器 | `lsp/`、`ide-support/vscode/` |
| [28](28.formatter.md) | 格式化器 | `toolchain/fmt/`、`toolchain/anx/src/driver/formatter.an`、`toolchain/lsp/src/formatting.an` |

## 相关文档

- anx 开发文档：[toolchain/anx/docs](../../toolchain/anx/docs/index.md)
- anx 命令行使用文档：[toolchain/anx/README](../../toolchain/anx/README.md)
- yianc 开发文档：[toolchain/yianc/docs](../../toolchain/yianc/docs/index.md)
- yianc 命令行使用文档：[toolchain/yianc/README](../../toolchain/yianc/README.md)
- 语言语法与标准库：[语言参考](../grammar/index.md)
- 用户视角的包管理用法：[anx 文档](../../toolchain/anx/docs/index.md)
- 内存安全机制：[内存安全说明](../security.md)
