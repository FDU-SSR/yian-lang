# YIAN

本仓库是 YIAN 语言及相关工具链和测试套件的源代码。

YIAN 是一种静态类型语言，目标是成为面向系统软件开发的内存安全语言，具有以下特性：

1. 支持泛型、trait/impl、闭包和模式匹配等现代语言构造。
2. 编译器、包管理器等工具链以 YIAN 自举编写
3. 后端通过 LLVM 生成可执行文件/库。

## 目录

| 目录         | 描述                |
| ------------ | ------------------- |
| `toolchain/anx/`              | 包管理器            |
| `verification/performance/`   | 性能测试            |
| `toolchain/third_party/`      | YIAN 实现的第三方库 |
| `verification/security/`      | CVE 安全实验        |
| `toolchain/fmt/`              | 格式化器            |
| `toolchain/lib/`              | 标准库              |
| `toolchain/lsp/`              | 语言服务器          |
| `proof/`     | 内存安全证明        |
| `python/`    | Python 恢复编译器   |
| `toolchain/runtime/`          | C 运行时            |
| `verification/language/`      | 功能测试            |
| `yianc/`     | 编译器              |

## 环境要求

- Linux x86-64。
- 初次构建编译器需要 Python 3.12+ 和 llvmlite 0.49+。
- 编译和链接需要 LLVM 22、clang 22、`llvm-config` 以及 C 工具链。

全新开发环境需要执行以下命令来安装必要的依赖：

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

## 安装

构建并安装 YIAN 全套工具链：

```bash
# 可选: 启用此前创建的 conda 虚拟环境
conda activate yian-env

bash scripts/bootstrap_toolchain.sh
```

冷启动引导不会构建语言服务器。如果还需要 `yian-lsp`，使用刚安装的原生种子刷新完整工具链：

```bash
scripts/refresh_toolchain.sh --anx "$HOME/.local/bin/anx" \
  --yianc "$HOME/.local/bin/yianc" --prefix "$HOME/.local"
"$HOME/.local/bin/yian-lsp" --version
```

语言服务器默认以 fat 模式分析源码。在 VS Code 设置中将 `yian.languageServer.args` 设为 `["--raw-pointers"]`，可分析原始指针目标。

可以只卸载语言服务器并保留编译器工具和共享资源，也可以卸载完整的托管安装：

```bash
scripts/uninstall.sh --lsp-only --prefix "$HOME/.local"
scripts/uninstall.sh --prefix "$HOME/.local"
```

冷启动引导使用 Python 恢复编译器，根据固定源码依赖闭包构建 raw `yianc` 和 `anx`，再由暂存的 `anx` 构建 raw `yian-fmt`。它不会从 `PATH` 选择已安装的 `yianc`、`anx` 或 `yian-fmt`，也不会构建语言服务器。温启动刷新会冻结一对匹配的原生 `yianc`/`anx` 种子，使用该种子构建新的 raw/O2 `yianc` 和 `anx`，再用新的一对构建 raw/O2 `yian-fmt` 和 `yian-lsp`。它会针对暂存资源运行格式化器冒烟检查和 stdio 握手验证，并以事务方式发布整套工具。

如果 `yianc` 和 `anx` 原生命令已可正常使用，可以在不需要 Python 运行时的情况下刷新完整原生工具链，包括语言服务器：

```bash
scripts/refresh_toolchain.sh --anx "$HOME/.local/bin/anx" --yianc "$HOME/.local/bin/yianc" --prefix "$HOME/.local"
```

## 编译 YIAN 程序

`yianc` 编译一个 `.an` 文件，并从配置的资源根目录加入标准库。多文件项目使用
`anx build`。手动交接时，`--unit` 描述一个包的源码和依赖产物，`--link` 则将程序对象文件链接到选定产物：

```bash
yianc verification/language/basic/array/assign.an
yianc -t ll verification/language/basic/array/assign.an -o assign.ll
yianc --log --log-spec "main=DEBUG" verification/language/basic/array/assign.an
```

编译目标、单包描述符和链接描述符、分析与诊断见[编译器 CLI 指南](yianc/docs/compile_script.md)。

## 格式化源码

`yian-fmt` 使用原生前端格式化 `.an` 源码，无需标准库或包描述符输入：

```bash
yian-fmt src/main.an              # 输出一个格式化后的文件。
yian-fmt --write src              # 重写目录中的文件。
yian-fmt --check src              # 列出需要格式化的文件；有差异时退出码为 1。
yian-fmt --stdin --stdin-filepath src/main.an < src/main.an
```

退出码含义：`0` 表示成功，`1` 表示 `--check` 检测到格式差异，`2` 表示用法/I/O/运行时失败，`3` 表示词法或语法失败。`anx fmt` 和语言服务器通过子进程调用同一命令；它们依次通过非空的 `YIAN_FMT`、调用程序所在目录和 `PATH` 选择该命令。排版规则、已知限制和检查方式见[格式化器指南](docs/manual/28.formatter.md)。

## 使用 anx

`anx` 用于管理项目、本地依赖、构建、测试、格式化和包图：

```bash
anx new myapp
cd myapp
anx run
anx build --profile       # 将编译器阶段耗时保存到 build/profile/<run-id>/。
anx run --profile         # 构建、保存编译器统计信息并运行。
anx check
anx test
anx fmt --check
anx graph --json
```

包在 `package.anx` 中声明本地依赖，并通过包名导入。`anx build`、`run`、`check` 和 `test` 会复用 `<project>/build/.anx-cache/v1/` 下未变化的包产物，只重新编译受影响的包；`--log` 会绕过复用。详见 [anx 指南](docs/anx/index.md)。

## 运行检查

测试运行器使用已经安装的原生编译工具，不会构建或刷新工具。默认运行 fat 和 raw 两种目标模式；`--pointer-mode fat|raw` 可选择其中一种模式。安全套件会将 raw 用例报告为 N/A，因为 raw 指针不提供这些用例测试的运行时检查。选择原生/包套件前，应通过冷启动或温启动工具链入口显式准备当前安装：

以下示例会选择完整测试矩阵。在仓库工作中，运行广泛检查前应先检查套件选择和嵌套包测试的影响，并获得明确授权。LSP 的 `--mode check` 会在两种指针模式下运行默认协议场景；`--mode infrastructure` 会运行引导包测试、所有单元测试、格式化器检查和运行时普通/ASan/UBSan 检查，但不运行协议场景。

```bash
conda run --no-capture-output -n yian-env python scripts/run_tests.py --all -q
```

检查原生语言服务器协议在独立项目、JSON 包项目和编译器包项目中的行为：

```bash
PATH="$HOME/.local/bin:$PATH" \
  conda run --no-capture-output -n yian-env python scripts/check_lsp.py --mode check
```

## 文档

[CVE 见证数据集](verification/security/README.md)包含 40 个 C 项目和 40 个使用 anx 构建的易受攻击 YIAN 项目，与 `verification/language/` 相互独立。40 个用例都有 `verification/security/<id>/README.md`，记录 C 到 YIAN 的翻译；其中 17 个映射到上游源码记录，其余是早期精简见证用例，按相同的成对契约完成审计。使用 `python scripts/run_cve.py --case CVE-2021-33304` 选择一个精确用例；`--list` 和 `--check-layout` 无需编译或运行即可检查数据集布局。

- [C 到 YIAN 的语法改写规则](docs/c-to-yian.md)
- [语言参考](docs/grammar/index.md)
- [anx 指南](docs/anx/index.md)
- [编译器开发手册](yianc/docs/index.md)
- [工具链开发手册](docs/manual/index.md)
- [语言服务器安装与手动验证](docs/manual/27.language_server.md)
- [快速入门](docs/grammar/00.quick_start.md)
- [语言与工具概览](docs/proposal.md)
- [内存安全模型](docs/security.md)
- [Lean 4 内存安全证明](proof/README.md)
- [类型推断规则证明草图](docs/type-inference-proof.md)
