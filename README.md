# YIAN

本仓库是 YIAN 语言及相关工具链和测试套件的源代码。

YIAN 是一种静态类型语言，目标是成为面向系统软件开发的内存安全语言，具有以下特性：

1. 支持泛型、trait/impl、闭包和模式匹配等现代语言构造。
2. 编译器、包管理器等工具链以 YIAN 自举编写
3. 后端通过 LLVM 生成可执行文件/库。

## 目录

| 目录                        | 描述                |
| --------------------------- | ------------------- |
| `toolchain/yianc/`          | 编译器              |
| `toolchain/anx/`            | 包管理器            |
| `toolchain/lib/`            | 标准库              |
| `toolchain/runtime/`        | C 运行时            |
| `toolchain/fmt/`            | 格式化器            |
| `toolchain/lsp/`            | 语言服务器          |
| `toolchain/third_party/`    | YIAN 实现的第三方库 |
| `verification/language/`    | 功能测试            |
| `verification/performance/` | 性能测试            |
| `verification/security/`    | CVE 安全实验        |
| `proof/`                    | 内存安全证明        |
| `python/`                   | Python 恢复编译器   |

## 环境要求

- Linux x86-64。
- 初次构建编译器需要 Python 3.12+ 和 llvmlite 0.49+。
- 编译和链接需要 LLVM 22、clang 22、`llvm-config` 以及 C 工具链。

**全新开发环境**需要执行以下命令来安装必要的依赖：

```bash
# 可选: 推荐采用 conda 来管理 Python 依赖和虚拟环境
conda create -n yian-env python=3.12 -y
conda activate yian-env

# 安装依赖
python -m pip install -r python/requirements.txt

# 安装 LLVM 22 工具链
bash scripts/setup_llvm_toolchain.sh

export YIAN_CC=/usr/lib/llvm-22/bin/clang
```

## 安装工具链

构建并安装 YIAN 全套工具链：

```bash
# 可选: 启用此前创建的 conda 虚拟环境
conda activate yian-env

bash scripts/bootstrap_toolchain.sh
```

安装完成后，使用以下命令检查工具链是否可用：

```bash
yianc -h
anx -h
```

如果 `yianc` 和 `anx` 命令已可正常使用，可以在无 Python 的情况下使用[刷新脚本](scripts/refresh_toolchain.sh)刷新工具链。

使用[卸载脚本](scripts/uninstall.sh)可以删除工具链。

## 编译 YIAN 源文件

若要编译 YIAN 源文件，请使用 `yianc` 命令：

```bash
yianc path/to/source.an
```

生成的可执行文件为 `build/a.out`。

详细使用方式见[yianc文档](toolchain/yianc/README.md)。

## 使用 anx

`anx` 用于管理项目、本地依赖、构建、测试和格式化：

使用以下命令创建新项目：

```bash
anx new myapp
cd myapp
```

使用以下命令构建、运行和测试项目：

```bash
# 构建并运行
anx run
# 构建
anx build
# 类型检查
anx check
# 执行测试
anx test
# 格式化项目代码
anx fmt
```

YIAN 包通过 `package.anx` 中声明依赖并配置项目。

详细使用方式见[anx文档](toolchain/anx/README.md)。

## 文档

- [C 到 YIAN 的语法改写规则](docs/c-to-yian.md)
- [语言参考](docs/grammar/index.md)
- [anx 文档](toolchain/anx/docs/index.md)
- [编译器开发手册](toolchain/yianc/docs/index.md)
- [工具链开发手册](docs/manual/index.md)
- [语言服务器安装与手动验证](docs/manual/27.language_server.md)
- [快速入门](docs/grammar/00.quick_start.md)
- [内存安全模型](docs/security.md)
- [Lean 4 内存安全证明](proof/README.md)
