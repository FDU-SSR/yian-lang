# anx 包管理器

`anx` 是 YIAN 的项目与包管理工具：创建项目、按包名解析导入、构建/运行/检查、跑项目测试、
格式化源码、输出依赖图。

`anx` 是以 YIAN 编写的原生包管理器，源码位于 `anx/`。原生 `yianc` 和 `anx` 使用同一套无版本号的单包与链接描述协议。安装方式见[安装与环境](06.install.md)。

- 语言语法与模块系统见[语言参考](../grammar/index.md)（其中 `13.modules.md` 讲 `import` 语法）
- 编译器内部实现见[yianc 开发文档](../../yianc/docs/index.md)
- anx 自己的内部实现见[开发手册 · anx 部分](../manual/index.md)（20–25 章：
  项目模型、清单与诊断、依赖图与分包描述、CLI、测试运行器）
- 编译器的命令行与 `--unit`/`--link` 契约见[编译脚本文档](../../yianc/docs/compile_script.md) 2.6、2.7 节
- FFI 包的权限与 LLVM 原生依赖见[项目与清单](01.project.md)；语言操作见[FFI 参考](../grammar/17.ffi.md)

## 目录

| 章节 | 标题 | 说明 |
| --- | --- | --- |
| [01](01.project.md) | 项目与清单 | 目录规范、`package.anx` 字段、`kind` 三档语义 |
| [02](02.dependencies.md) | 依赖 | 路径依赖、dev 依赖、可见性、依赖诊断 |
| [03](03.cli.md) | 命令行 | 七个子命令、选项、退出码、构建产物 |
| [04](04.testing.md) | 项目测试 | `tests/` 布局、期望文件、用例怎么编译 |
| [05](05.diagnostics.md) | 诊断目录 | 当前 anx `AX` 码与 compiler `E` 码的边界 |
| [06](06.install.md) | 安装与环境 | 原生 `yianc`/`anx`/`yian-fmt` 工具链、独立 LSP 安装与共享资源 |

## 快速上手

```bash
scripts/bootstrap_toolchain.sh # Build native yianc/anx/yian-fmt and install shared resources.

anx new demo              # Create a bin project skeleton.
cd demo

anx run                   # Build build/app and execute it.
anx build --profile       # Save compiler pass timings under build/profile/<run-id>/.
anx run --profile         # Build with compiler statistics and run.
anx test                  # Run project tests; the skeleton includes a passing case.
anx graph                 # Inspect dependencies and file ownership.
```

`anx new` 生成的结构：

```text
demo/
├── package.anx           # 清单：包名、类型、依赖
├── src/
│   └── main.an           # 入口（默认 src/main.an）
├── tests/
│   ├── smoke.an          # 项目测试
│   └── output/
│       └── smoke.an.ans  # 期望 stdout
├── .gitignore            # 忽略 build/
└── build/                # 构建后才出现：app（可执行包）、<包名>.ylib 与 <包名>.deps/（纯库）、test/、.anx-cache/
```

## 常用命令速查

| 目的 | 命令 |
| --- | --- |
| 新建可执行项目 | `anx new demo` |
| 新建库 / 库+CLI | `anx new mylib --kind lib` / `anx new tool --kind hybrid` |
| 构建可执行包到 `build/app`，纯库到 `build/<包名>.ylib` | `anx build` |
| 构建并运行（转发参数与 stdin） | `anx run -- alpha beta` |
| 分析项目、不生成可执行文件或 LLVM 目标 | `anx check` |
| 跑项目自己的测试 | `anx test` |
| 保存编译耗时报告 | `anx build --profile` |
| 编译并保存统计后运行 | `anx run --profile` |
| 格式化根包源码 | `anx fmt` / `anx fmt --check`，格式化由独立 `yian-fmt` 子进程执行 |
| 打印依赖图 | `anx graph` / `anx graph --json` |
| 提高优化级别 | `anx build --release` 或 `anx build -O 3` |

`anx check` 可以直接检查纯 `lib` 项目，不需要入口文件或测试程序：根包普通 `pub` 的非泛型顶层函数是检查起点。`bin` 和 `hybrid` 需要有效程序入口；`hybrid` 同时检查根包普通 `pub` 函数，两组范围合并后按具体过程去重。

命令可以在项目的任意子目录里执行：`anx` 会向上查找最近的 `package.anx`（找不到报
`AX001`），也可以显式传项目根目录，例如 `anx build path/to/demo`。

## 一个最小项目

```toml
# demo/package.anx
[package]
name = "demo"
kind = "bin"
version = "0.1.0"

[dependencies]
mathlib = { path = "vendor/mathlib" }
```

```yian
// demo/src/greet.an
pub fn greet() {
    @print("hello from demo\n");
}
```

`@print` 是语言内建的输出入口，不需要导入；native 编译器对显式导入 prelude 符号给出 `W502` 警告（不阻止编译），错误和警告都使用多行源码片段。

```yian
// demo/src/main.an
from demo.greet import greet;        // This package's module: first component is the package name, not a directory.
from mathlib.ops import add;         // Dependency package module.

fn main() {
    greet();
    assert add(2, 3) == 5: "add(2, 3) must be 5";
}
```

要点：`import` 的第一段永远是**包名**；一个包只能导入**自己、自己直接声明的依赖**（`std` 由 anx 自动加入直接依赖）；
导入必须落在一个存在的 `.an` 文件上。细节见[依赖](02.dependencies.md)与
[语言参考 · 模块系统](../grammar/13.modules.md)。


纯库项目可以 `anx build` 为 `build/<包名>.ylib`，并在 `build/<包名>.deps/<根库SHA-256>/` 下得到本次使用的依赖产物组。
重复构建按包图、源码内容和编译设置复用 `build/.anx-cache/v1/` 中未变的包产物；`build/` 可随时删除。
详见 [项目与 kind](01.project.md) 与 [依赖](02.dependencies.md)。
