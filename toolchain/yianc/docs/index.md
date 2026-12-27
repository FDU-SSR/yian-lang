# yianc 文档索引

`yianc` 是以 YIAN 编写的原生编译器，负责源码准备、语义分析、HIR 到 CFG 的下降、LLVM 代码生成和原生链接。编译器源码与 C 辅助代码位于 `toolchain/yianc/`。

命令行用法见 [yianc 命令行使用文档](../README.md)。本文档索引编译器实现说明；工具链构建、刷新和安装见[自举编译器与原生工具链](21.bootstrap.md)。

## 编译管线

| 章 | 标题 | 对应源文件 |
|----|------|-----------|
| [01](01.pipeline.md) | 编译管线概览 | `toolchain/yianc/src/main.an`、`toolchain/yianc/src/{frontend,analysis,codegen}/driver.an` |
| [02](02.frontend.md) | 前端 | `toolchain/yianc/src/frontend/`（含 `driver.an`、`dump.an`） |
| [04](04.resolve.md) | 全局符号解析 | `toolchain/yianc/src/analysis/resolution/` |

## 类型、Lowering 与 HIR

| 章 | 标题 | 对应源文件 |
|----|------|-----------|
| [05](05.type_system.md) | 类型系统 | `toolchain/yianc/src/types/`、`toolchain/yianc/src/analysis/ty/` |
| [06](06.lower_expr.md) | 表达式 Lowering | `toolchain/yianc/src/analysis/lowering/` |
| [07](07.lower_call.md) | 调用 Lowering | `toolchain/yianc/src/analysis/lowering/calls.an`、`methods.an` |
| [08](08.hir.md) | HIR IR | `toolchain/yianc/src/analysis/hir/` |
| [09](09.type_check.md) | 类型检查 | `toolchain/yianc/src/analysis/passes/type_check.an` |

## CFG 与 LLVM

| 章 | 标题 | 对应源文件 |
|----|------|-----------|
| [10](10.cfg_ir.md) | CFG IR | `toolchain/yianc/src/codegen/cfg/model.an` |
| [11](11.cfg_builder.md) | CFG 构建 | `toolchain/yianc/src/codegen/lowering/`、`toolchain/yianc/src/codegen/cfg/passes/` |
| [12](12.llvm_codegen.md) | LLVM 代码生成 | `toolchain/yianc/src/codegen/llvm/` |

## 构建、日志与诊断

| 章 | 标题 | 对应源文件 |
|----|------|-----------|
| [13](13.log.md) | 日志系统 | `toolchain/yianc/src/telemetry/` |
| [14](14.cli_build.md) | CLI 与构建 | `toolchain/yianc/src/main.an`、`toolchain/yianc/src/config.an` |
| [15](15.stdlib.md) | 标准库架构 | `toolchain/lib/` |
| [16](16.assign_semantics.md) | 赋值语义实现 | `toolchain/yianc/src/analysis/lowering/operations.an` |
| [17](17.impl_registry.md) | Impl 注册与查找 | `toolchain/yianc/src/analysis/ty/impl_registry.an` |
| [18](18.error_handling.md) | 错误处理 | `toolchain/yianc/src/diagnostics/` |

## 分析接口、FFI 与自举

| 章 | 标题 | 对应源文件 |
|----|------|-----------|
| [19](19.analysis_interface.md) | 分析接口 | `toolchain/yianc/src/analysis/session/`、`toolchain/lsp/src/analysis/` |
| [20](20.ffi.md) | FFI 编译与链接 | `toolchain/yianc/src/package/`、`toolchain/yianc/src/codegen/native.an` |
| [21](21.bootstrap.md) | 自举编译器与原生工具链 | `toolchain/yianc/`、`toolchain/anx/`、`toolchain/third_party/` |

## 相关文档

- [项目总览](../../../README.md)
- [语言参考](../../../docs/grammar/index.md)
- [anx 文档](../../anx/docs/index.md)
- [anx、语言服务器与格式化器开发文档](../../../docs/manual/index.md)
- [语言服务器](../../../docs/manual/27.language_server.md)
- [格式化器](../../../docs/manual/28.formatter.md)
- [anx 依赖图与编译器交接](../../anx/docs/04.graph.md)
- [内存安全机制概述](../../../docs/security.md)
