# anx 命令行使用文档

```text
anx <command> [project] [options]
```

`[project]` 是项目根目录，缺省为当前目录；`anx` 会从它向上查找最近的 `package.anx`，
因此**在项目的任意子目录里都能执行**。项目加载诊断码见[诊断目录](docs/guide/04.diagnostics.md)。

## 命令

| 命令                                                                                      | 作用                                                                                                        |
| ----------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| `anx new <name> [--kind bin\|lib\|hybrid] [--lib]`                                        | 生成项目骨架                                                                                                |
| `anx build [project] [-O n] [--release] [--raw-pointers]`                                 | 构建可执行文件到 `<项目根>/build/app`，纯库到 `<项目根>/build/<包名>.ylib` 及 `<项目根>/build/<包名>.deps/` |
| `anx build --profile [project] [-O n] [--release] [--raw-pointers] [--profile-dir PATH]`  | 构建并写编译统计，不运行程序                                                                                |
| `anx run [project] [-O n] [--release] [--raw-pointers] [-- args…]`                        | 构建后执行                                                                                                  |
| `anx check [project] [-O n] [--release] [--raw-pointers]`                                 | 运行前端与中端检查（编译器的 `--check`），不进入 CFG/LLVM，不发射可执行文件                                 |
| `anx test [project] [-O n] [--release] [--pointer-mode {both,fat,raw} \| --raw-pointers]` | 运行项目自己的测试（见[项目测试指南](docs/guide/03.testing.md)）                                        |
| `anx fmt [project] [--check]`                                                             | 就地格式化根包源码；`--check` 只报告差异                                                                    |
| `anx graph [project] [--json]`                                                            | 打印依赖图、文件索引与诊断                                                                                  |

### `anx new`

```bash
anx new demo                # kind = "bin"
anx new mylib --kind lib    # Library without an entry point.
anx new tool  --kind hybrid # Library with a CLI.
anx new mylib --lib         # --lib is shorthand for --kind lib.
```

生成 `package.anx`、`src/`（`lib` 不生成入口）、`tests/smoke.an` + 期望文件、
以及忽略 `build/` 的 `.gitignore`。目标目录已存在时报错并退出 1。

### `anx build` / `anx run`

```bash
anx build                   # → build/app
anx build -O 3              # Optimization level.
anx build --release         # = -O 3
anx build --raw-pointers    # Bare eight-byte pointers: diagnostic mode without memory-safety guarantees.
anx run                     # Build and execute.
anx run -- alpha beta       # Pass arguments after '--' unchanged to the program.
```

- `-O` 缺省时不传，由编译器用自己的默认值（0）。
- `build` / `run` 在 `build/` 下的私有工作目录完成各包编译和链接，全部成功后才发布 `build/app`；任一步失败就停止依赖它的步骤，保留 compiler 输出，已有的 `build/app` 不变。
- 未加 `--log` 时，`anx` 按包图、源码内容和编译设置查项目缓存 `build/.anx-cache/v1/`；未变的包复用上次静默成功的产物，只重新执行受影响的对象、库和最终链接。缓存条目缺失、内容损坏或摘要不符时，使用本次私有目录正常编译。缓存读写遇到环境失败时以 panic 终止。`--log` 要求看到完整编译过程，整次绕过复用。
- `anx run` **继承**父进程的 stdin/stdout/stderr：程序参数与标准输入都是直接透传的。
- `anx run` 每次链接后保留一份唯一的本次可执行文件用于启动，同时原子替换 `build/app`；程序退出或启动失败后释放这份私有副本。
- 根包是 `lib` 时 `build` 按清单图逐包编库，产出 `build/<包名>.ylib` 和
  `build/<包名>.deps/<根库SHA-256>/` 下的全部直接、传递依赖产物（含 std）。目录名可用
  `sha256sum build/<包名>.ylib` 核对；依赖产物由 `.deps` 目录交付。
- 根包是 `lib` 时 `run` 直接报「不能运行库包」并退出 1。
- 库构建把本包模块树（YAST）、YIAN 对象、C/LLVM shim 对象和静态归档打包进一个可移动文件；
  手工使用时把根库和 `.deps` 中的产物一起交给 `yianc --unit`，程序对象由 `-t obj` 生成、`--link` 链接。
  所需 runtime 和系统 LLVM 库由目标工具链提供。依赖包已在编库时编译并打包原生成员，消费端不重开其 C 源或头文件。

### `anx build --profile`

```bash
anx build --profile                    # → build/profile/<run-id>/
anx build --profile -O1                # Optimization level forwarded to the compiler.
anx build --profile --profile-dir reports/compile
```

`--profile` 可用于 build、check 和 run 的编译阶段。该命令执行一次普通构建（可能包含多条 compiler 调用），可执行包的产物仍是
`<项目根>/build/app`，纯库的产物是 `<项目根>/build/<包名>.ylib`，不会运行程序。
每条 compiler 调用都有独立的 invocation 记录，覆盖检查、编库、编对象和最终链接；程序对象目标为 `obj`，最终链接目标为 `link`。报告根由 `--profile-dir` 指定；
相对路径以**项目根**为基准，绝对路径直接使用，缺省为 `<项目根>/build/profile`。每次调用都在该根下
创建唯一的 run 目录，保存父报告 `profile.json` 与 `summary.txt`。每次编译器调用的私有输出目录中的 `profile.jsonl` 和 `profile.txt` 会复制到 `compiler/<序号>/`。父报告包含 anx 的编排与等待时间、按父阶段汇总的编译器耗时和原生链接阶段。anx 使用编译器 end 记录的时刻关闭对应等待区间。
编译失败时仍尽力写入父报告。子记录流缺少 end 时标为 `missing`，无法解析的记录标为 `invalid`。报告目录创建、读写遇到环境失败时以 panic 终止。

`--log` 和 `--profile` 默认关闭；日志配置项要求 `--log`，报告目录要求 `--profile`。`anx test` 不提供统计选项。`run --profile` 在启动程序前发布编译报告；`--` 之后内容原样传给程序，`profile` 可直接作为项目路径。

### `anx check`

运行前端与中端检查，不进入 CFG/LLVM，不发射可执行文件。依赖包按依赖顺序检查，各包从有函数体的普通 `pub` 的非泛型顶层函数出发，生成 `.yli` 接口产物。根包用普通 `--check` 消费这些接口。纯 `lib` 根包按同一库规则选择起点，无需程序入口。`bin`、`hybrid` 和单文件输入需要有效的程序入口，`hybrid` 合并入口和库的起点并按具体过程去重。调用、取函数值、创建闭包或创建 trait object 都可能使方法、私有函数和泛型实例进入检查。存在程序入口时，如果合并范围使另一个顶层 `main` 可达，compiler 会报告重复入口并以失败状态退出。

### `anx fmt`

```bash
anx fmt                     # Format root-package sources in place.
anx fmt --check             # Report differences only; exit 1 when formatting is needed.
```

- 只处理**根包**的文件；标准库与依赖是输入，不属于本项目。
- 项目选择之后，`anx` 启动一个独立的 `yian-fmt` 子进程，传入 `-w` 或 `--check`、`--` 和根包文件的
  绝对路径；stdout/stderr 继承，格式化与摘要由该命令负责。
- 子进程返回 0 时 `anx fmt` 返回 0；子进程非零退出或被信号终止时返回 1。定位或启动格式化器失败时，`anx` 以 panic 终止。零个根包文件打印
  `0 file(s) checked, 0 rewritten` 或 `0 of 0 file(s) need formatting` 并返回 0，不启动子进程。
- 无法格式化的文件打印 `skip <path>: cannot be formatted`；`--check` 发现差异时子进程返回 1。
- `yian-fmt` 的查找顺序是：非空 `YIAN_FMT`（显式路径或 `PATH` 名称）、调用进程同目录、`PATH`；
  显式配置无效时不回退。

### `anx graph`

```bash
anx graph                   # Text output.
anx graph --json            # Structured output.
```

载荷包含 `root`、`std`、`packages`（每包的 `kind`/`root`/`manifest`/`sourceRoot`/`entry`/
`dependencies`/`devDependencies`）、`files`（文件列表，每项含 `path`/`package`/`module`）、
`dependencies` / `devDependencies` 映射，以及 `diagnostics`。只要加载器返回项目报告，就会打印载荷。退出码 `1`
表示项目不可用或带诊断，`0` 表示干净。

## 退出码

| 命令                                                 | 码               | 含义                                                                                                                            |
| ---------------------------------------------------- | ---------------- | ------------------------------------------------------------------------------------------------------------------------------- |
| `new` / `build` / `check` / `test` / `fmt` / `graph` | `0`              | 成功                                                                                                                            |
|                                                      | `1`              | 目录已存在、清单或依赖诊断、编译或链接失败、运行 `lib`、测试失败、`fmt --check` 发现差异、`yian-fmt` 非零退出，或工具链环境失败 |
| `build --profile`                                    | `1`              | 编译失败；已完成的编译统计仍尽力写入                                                                                            |
| `run`（子进程启动**之前**）                          | `0` / `1`        | 同上                                                                                                                            |
| `run`（子进程启动**之后**）                          | 程序自己的退出码 | **原样传播**，不做任何映射                                                                                                      |

工具链环境失败向 stderr 输出 `yian: panic: <操作>: <原因>` 并直接终止。私有工作目录和未完成的报告可能残留。用户程序退出码原样传递，例如程序调用 `exit(2)` 时 `anx run` 也退出 2。按 `Ctrl-C` 返回 130。

## 产物

| 路径                                                           | 内容                                                                       |
| -------------------------------------------------------------- | -------------------------------------------------------------------------- |
| `<项目根>/build/app`                                           | `anx build` / `anx run` 产出的可执行文件                                   |
| `<项目根>/build/<包名>.ylib`                                   | 纯库构建产物；包含本包模块树（YAST）、YIAN 对象和原生成员                  |
| `<项目根>/build/<包名>.deps/<根库SHA-256>/<依赖>.ylib`         | 纯库构建使用的全部直接和传递依赖产物（含 std）；目录名是根库文件的 SHA-256 |
| `<项目根>/build/.anx-cache/v1/<输入SHA-256>/{artifact,sha256}` | `anx` 的私有包产物缓存；未加 `--log` 时写入和读取，随 `build/` 删除        |
| `<项目根>/build/compile.log`                                   | anx 汇总的编译器日志（启用 `--log` 时产生，`--log-spec` 控制详细程度）     |
| `<项目根>/build/test/{fat,raw}/`                               | `anx test` 各模式的可执行文件与私有工作目录                                |
| `<项目根>/build/profile/<run-id>/`                             | `build --profile` 的 JSON 明细、文本汇总和每次 compiler 调用的独立报告     |

`build/` 全部是产物，可以随时删除重建。

## 参数透传的范围

anx 将包产物的目录和文件名分别作为 `--output-dir` 和 `-o` 传给编译器，并透传 `-O`、`--raw-pointers`、`--log` 和 `--log-spec`。
`--log-file` 选择 anx 汇总日志的位置。`build --profile` 为每次调用传入 `--profile`，从该次 compiler 的输出根收集报告。其余选项交给编译器自己的
命令行（见 [yianc 命令行使用文档](../yianc/README.md)）。编译器打印的警告与诊断会**原样转发**，
包括成功路径上的 `warning:`——例如包名遮蔽本包目录时的提示。
