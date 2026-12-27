# anx 文档

命令行选项、退出状态和产物见 [anx README](../README.md)。本索引汇总项目使用指南与 anx 内部实现说明。

## 项目使用指南

| 文档 | 内容 |
| --- | --- |
| [项目与清单](guide/01.project.md) | 项目目录、`package.anx` 字段和包种类 |
| [依赖](guide/02.dependencies.md) | 普通依赖、开发依赖、可见性和依赖关系 |
| [项目测试](guide/03.testing.md) | 测试文件、输入与期望输出 |
| [诊断目录](guide/04.diagnostics.md) | anx 项目诊断码及其与编译器诊断的边界 |
| [安装与环境](guide/05.install.md) | 工具链安装、刷新和共享资源 |

## 内部实现

| 章 | 主题 | 对应实现 |
| --- | --- | --- |
| [01](01.overview.md) | 架构概览 | `toolchain/anx/src/main.an`、各内部模块 |
| [02](02.manifest.md) | 清单解析 | `toolchain/anx/src/manifest/`、`diagnostics/model.an` |
| [03](03.project.md) | 项目模型与加载 | `toolchain/anx/src/project/model.an`、`project/load.an` |
| [04](04.graph.md) | 依赖图与编译器交接 | `toolchain/anx/src/project/graph.an`、`driver/build.an` |
| [05](05.cli_integration.md) | CLI 分发与资源定位 | `toolchain/anx/src/main.an`、`project/paths.an`、`driver/compiler.an` |
| [06](06.tests.md) | 测试实现与仓库 fixtures | `toolchain/anx/src/driver/test.an`、`scripts/run_tests.py` |

## 相关文档

- [yianc 开发文档](../../yianc/docs/index.md)
- [yianc 命令行使用文档](../../yianc/README.md)
- [YIAN 语法参考](../../../docs/grammar/index.md)
- [yian-lsp 开发文档](../../lsp/docs/index.md)
- [yian-fmt 开发文档](../../fmt/docs/index.md)
