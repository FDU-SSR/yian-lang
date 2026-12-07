# Yian 编译器命令行手册

本文档说明原生 `yianc` 的命令行。格式化由独立的 `yian-fmt` 命令完成。

## 1. 基本用法

```bash
yianc [options] <source.an>
```

- `source.an`：唯一的位置参数。Standalone 编译只接受一个 `.an` 文件；目录、普通非 `.an` 文件和不存在的路径报 `E399`。
- 编译器按配置的资源根自动加入标准库源码，不需要把 `lib/src` 放进参数。
- 多文件项目使用 `anx build`，通过 `--packages` 传入显式包图，或通过 `--unit` 传入单包描述和依赖 `.ylib`。
- 程序目标要求有效入口；`-t lib` 构建纯库且不需要入口。`--check` 对 `lib` 根包不需要入口，并按根包种类选择函数体检查起点（见 2.11 `--check`）。
- 成功和 `--help` 的退出状态为 `0`。`yianc` 报错并显式退出时，状态统一为 `1`。

```bash
# Compile one test file; the standard library is added implicitly.
yianc tests/basic/array/assign.an

# Check the same file without producing an artifact.
yianc --check tests/basic/array/assign.an
```

### 1.1 工具链要求

编译器使用 LLVM 22。生成可执行文件需要 C 编译与链接工具，声明 LLVM 原生依赖的包需要 LLVM 22 的 `llvm-config`。

```bash
scripts/setup_llvm_toolchain.sh          # Install missing native tools; requires sudo.
scripts/setup_llvm_toolchain.sh --check  # Report installed versions.
```

原生工具链的安装见[安装与环境](../../docs/anx/06.install.md)。

链接阶段使用的 C 编译器按 `$YIAN_CC` → `clang` → `cc` 选择，不隐式回落到带版本号的 `clang-18`/`clang-20`：

```bash
export YIAN_CC=/usr/lib/llvm-22/bin/clang
```

## 2. 命令行参数

### 2.1 输入路径

```bash
yianc [options] <source.an>
```

唯一位置参数必须是以 `.an` 结尾的普通文件。不传 `--packages` 时，位置参数数量错误报 `E601`，传入目录、普通非 `.an` 文件或不存在的路径时报 `E399`。这两类错误均以状态 `1` 退出。显式 `--packages` 模式接受多个源码文件或目录，收集完成后将全部源码路径按完整路径的 UTF-8 字节字典序统一排序。

### 2.2 `-t` / `--target` — 输出目标类型

| 值     | 说明                     |
| ------ | ------------------------ |
| `exe`  | 可执行文件（默认）       |
| `ll`   | LLVM IR 文本 (.ll)       |
| `bc`   | LLVM bitcode (.bc)       |
| `lib`  | 单文件库产物 (.ylib)     |

`-t lib` 只能与 `--unit` 一起使用，且单包描述的 `kind` 必须是 `lib`。库构建把本包去糖模块树、
可重定位 YIAN 对象、C/LLVM shim 对象和静态归档写入一个 `.ylib`；程序入口为 `None`，
因此库内普通 `pub fn main` 不生成 `__yian_main`。

`--check` 可以与 `-t` 一起使用。该模式按真实 LLVM 布局求编译期 `sizeof`，在语义检查结束后退出。所选产物类型只在生成产物时生效。

```bash
yianc -t ll tests/basic/array/assign.an
```

### 2.3 `-o` / `--output` — 输出文件路径

产物默认输出到 `build/` 目录。用 `-o` 覆盖：

```bash
yianc -o my_prog tests/basic/array/assign.an
```

默认路径为 `build/a.out`（exe）、`build/a.ll`（ll）、`build/a.bc`（bc）和 `build/a.ylib`（lib）。显式指定 `-o` 时，产物使用给定路径，文件名和后缀原样保留。`-t` 决定文件内容的格式。例如，`-t ll -o report.txt` 将 LLVM IR 写入 `report.txt`。

### 2.4 `-O` — 优化等级

```bash
yianc -O2 tests/basic/array/assign.an
```

`-O` 接受 `0`、`1`、`2`、`3`，省略时取 `0`。非法值报 `E601` 并以状态 `1` 退出。优化等级用于以下三个位置：

1. **LLVM IR 级优化 pass**：对非 `-t ll` 目标（exe/bc），发射前按该等级运行 LLVM 优化 pipeline（`-O0` 不运行 IR pass）；
2. **后端 target machine**：`create_target_machine(opt=N)`，`-O0` → 0；
3. **链接 C 编译器**：按 `$YIAN_CC` → `clang` → `cc` 选择链接器，并加 `-O<N>`。

`-t ll` 输出始终为**未优化**的 IR（零优化保留，供调试）；`-t bc` 导出的是序列化后的 IR，
按同一个 `-O` 档位处理。

### 2.5 `--profile` / `--profile-output DIR` — 编译耗时报告

```bash
yianc --profile-output build/profile tests/basic/array/assign.an
```

`--profile` 开启计时，并将 `profile.json` 和 `profile.txt` 写入默认目录 `build/profile`。`--profile-output DIR` 也会开启计时，并将这两个文件写入指定目录。两者同时出现时使用指定目录。
报告含目标、优化级别、指针模式、成功状态、每项的 `pass_id`、父项、类型、调用次数、
累计耗时、自耗时、失败次数、不完整标记和统计错误。耗时为包含子项的总耗时，`self_ns` 扣除
直接子项；重复执行的 pass 累计调用次数及耗时。
`work_finished_at_ns` 记录编译工作结束、profile 序列化开始前由 `std.time.monotonic_nanos()`
读取的单调纳秒值，JSON 中按 `i64` 编码，零是有效读数；读钟失败或读数超出 `i64` 范围时写 `null`
并把统计状态记为不可用。anx 用同一读钟入口的读数关闭子进程等待区间，
因此 JSON/文本序列化和写盘时间不计入 `build_total_ns`。

计时阶段的配对错误通过统计状态和错误字段记录，不改变编译结果。

计时覆盖输入收集/读取、词法/解析/desugar、语义解析与检查、地址存储归一化、HIR 类型确定、模式覆盖与确定赋值检查、CFG
lower/验证/清理/check insertion、LLVM lowering/优化前后验证/优化/native emission 或 IR/bitcode 序列化，
以及 runtime、C shim、链接参数、最终链接和产物发布。优化等级 `-O0` 不运行 LLVM 优化；`--check` 在语义分析后结束，报告只列出实际执行的 pass，不合成未运行项。原生链接阶段仅在 `exe` 目标运行。
`--check` 和编译模式都将 `input.source_roots`、`input.collect_sources` 等输入预处理计时归入 `preprocessing` 阶段，前端 lex/parse/desugar 与转储归入 `frontend` 阶段；`analysis.classify_sources` 归入 `semantic_analysis`，并在 `analysis.restricted` 之前执行。

`--profile-output` 可用于编译模式与 `--check`；编译报告的目标为 `"exe"`、`"ll"`、`"bc"` 或 `"lib"`，检查报告的目标为 `"check"`。报告写入失败作为 `W601` 非致命警告经统一诊断输出，不改变原编译结果；编译失败时不发布报告。`anx build --profile` 用该接口保存每次 compiler 调用的独立明细并生成命令级报告；命令选项见
[anx CLI](../../docs/anx/03.cli.md)。`anx run --profile` 在启动产物前发布编译报告。

### 2.6 `--unit` — 单包描述与库依赖

```bash
yianc --unit app.unit.json -t exe -o build/app src
yianc --unit math.unit.json -t lib -o build/math.ylib src
yianc --unit math.unit.json --check src
```

`--unit FILE` 读取一个 JSON 对象，完整顶层字段为：

```json
{
  "name": "app",
  "kind": "bin",
  "sourceRoot": "/path/to/app/src",
  "entry": "/path/to/app/src/main.an",
  "dependencies": ["math"],
  "libraries": ["/path/to/math.ylib"],
  "ffi": false,
  "allowRestricted": false,
  "nativeC": { "sources": ["native/shim.c"], "includeDirs": ["include"], "archives": ["lib/libdep.a"] },
  "nativeLLVM": { "major": 22, "components": ["core"], "sources": ["native/host.c"] },
  "nativeRoot": "/path/to/app"
}
```

`kind` 为 `lib`、`bin` 或 `hybrid`；`entry` 对 `lib` 省略，对程序和 hybrid 必需。`dependencies`
是直接依赖包名，`libraries` 是直接依赖和传递闭包的 `.ylib` 路径。相对路径按描述文件目录解析，
命令行位置参数按调用工作目录解析。`nativeC` / `nativeLLVM` 复用包清单字段，路径相对 `nativeRoot`；
声明原生输入时必须提供 `nativeRoot`。`--unit` 与 `--packages` 互斥；位置参数是本包自己的 `.an`
文件，不能混入依赖包文件。

编译器读取每个 `.ylib` 的格式、成员摘要、兼容记录、依赖闭包、模块树和实例索引；不完整、不匹配、
混搭或不可达的依赖在输入阶段报 `E399` 并指出文件或包名。产物单元的诊断路径为
`<包名>/<原始相对源文件>`，不读取生产者源码。`-t lib` 要求 `kind=lib`；`-t exe` 要求 `bin` 或
`hybrid`；`--check` 三者都接受，且与显式 `-t lib` 互斥。

### 2.7 `--packages` — 显式包图

```bash
yianc --packages pkg.json <source.an|dir>...
```

接受由 `anx build` 生成的当前包图 JSON：

```json
{
  "root": "app",
  "packages": {
    "app": {
      "sourceRoot": "/path/to/app/src",
      "kind": "bin",
      "entry": "/path/to/app/src/main.an",
      "dependencies": ["mathlib"],
      "ffi": false
    },
    "mathlib": {
      "sourceRoot": "/path/to/lib/src",
      "kind": "lib",
      "dependencies": [],
      "ffi": false
    },
    "std": {
      "sourceRoot": "/path/to/yian/lib/src",
      "kind": "lib",
      "dependencies": [],
      "ffi": true,
      "allowRestricted": true
    }
  }
}
```

- `packages`：包规范名 → 该包的全部信息，必须包含 `std`。`sourceRoot` 是必填的、存在的源码目录；`kind` 取 `"bin"`/`"lib"`/`"hybrid"`（缺省 `"bin"`）；`entry` 可省略或为 `null`；`dependencies` 是**直接**依赖的规范名列表（缺省为空）。
- `root`：必填非空字符串，必须命名 `packages` 中的一个包。程序入口只取 `packages[root].entry`，选择入口和链接依赖都以该根为准；`--check` 在根包种类为 `lib`/`hybrid` 时还以根包公开非泛型顶层函数为起点。程序入口存在时，合并检查范围中若出现另一个顶层 `main`（如其他输入文件或根包公开函数），编译和 `--check` 都会在该声明处报 `E505` 并退出 1。
- `nativeRoots`：可选包名数组，只扩展 native 输入闭包，不授予导入权限；省略等同空集合。
- 每个包的 `ffi` 是布尔值，只对该包源码生效；未写时按 `false` 处理。有 `[native.llvm]` 的包带 `nativeLLVM`，包含 LLVM 主版本 `22`、组件数组和相对包根的 C shim 路径数组。`nativeC` 可与 `nativeLLVM` 独立出现，其 `sources`、`includeDirs`、`archives` 分别列出包内 `.c` 源、头文件目录和普通 `.a` 归档；声明时必须至少有一个源或归档。两种 native 字段都要求该包 `ffi = true`。编译器会重新校验这些字段。
- 顶层不再有 `format` 字段；出现该字段会报 `E399` 并提示重新生成当前包图，校验发生在读取源码和准备链接之前。
- 包 `P` 的可见集合 = `{P} ∪ packages[P].dependencies ∪ {"std"}`；导入第一段不在集合内报「未声明依赖」，完全不在 `packages` 中报「未知包」。
- 每个包的 `allowRestricted` 都是布尔值，缺省为 `false`。源码按所属包取得受限内建权限。anx 为标准库的包记录写入 `allowRestricted: true`。
- 导入方所属的包由「文件落在哪个 `sourceRoot` 之下」确定，命中多个时取最长前缀。
- 导入路径必须解析到一个存在的 `.an` 文件（`from pkg import x` 中的 `pkg` 是目录，会报错），且任何包的 `entry` 都不可被导入。
- 目标模块必须公开声明导入的符号。导入项在当前模块内绑定名称，供该模块的代码引用。

不传 `--packages` 时为 Standalone 模式：只接受一个 `.an` 文件，编译器按资源根自动加入标准库源码。源文件只能导入 `std.*`；其他首段报未知包 `E308`。编译器不扫描输入文件的兄弟文件或所在目录的清单，因此多文件程序要使用 `anx build` 或显式包图。标准库根由 `--compiler-root` / `YIAN_ROOT` 或安装关联资源定位，包模式下校验 `packages.std.sourceRoot` 与该根一致。Standalone 中合成的 `std` 包拥有受限内建权限，输入文件的虚拟包权限为 `false`。

通常不直接使用，由 `anx build` / `anx check` 自动生成并传入。

### 2.8 `--dump DIR` — 写出中间产物

```bash
yianc --dump build tests/basic/array/assign.an
```

前端整体成功后，编译器创建 `DIR` 及缺少的父目录。创建失败时报 `E603` 并退出。

编译模式把 `tokens.txt`、`ast.txt`、`hir.txt`、`cfg.txt` 写到 `DIR`，运行代码生成时另写 `ir.ll`。`tokens.txt` 和 `ast.txt` 在前端整体成功后写出，`hir.txt` 在中端成功后写出，`cfg.txt` 和 `ir.ll` 在后端成功后写出；未完成阶段的文件不写，后续阶段失败时已写出的文件保留。`ir.ll` 从生成编译产物后的同一 LLVM 模块序列化，启用优化时反映优化后的 IR。所有请求的转储成功后，编译器才写出最终产物。`--dump` 的文件写入及仅为 dump 执行的 IR 序列化不产生独立的 profile pass。`--check --dump DIR` 只写 `tokens.txt`、`ast.txt` 和成功分析时的 `hir.txt`。默认关闭。

`cfg.txt` 的顶层数组和既有字段保持不变；每个函数额外写出 `safety_stage`（`neutral`/`prepared`/`optimized`）、`scopes`（id、parent、callable、needs_lock）和 `representations`（type、representation）。每条指令额外写出 `guards`（kind、site）和 `live_proofs`（address、witness）；`scope-enter`/`scope-exit` 写出 `scope` 整数。

### 2.9 `--compiler-root` — 指定检出根

```bash
yianc --check --compiler-root /path/to/yian main.an
```

Standalone 的标准库取资源根下的 `lib/src`。资源根按 `--compiler-root` → 非空 `YIAN_ROOT` → 运行中的可执行文件所在安装前缀下的 `share/yian` 的顺序选取。
显式包模式要求 `packages.std.sourceRoot` 与该标准库根一致。运行检出目录内的构建产物时，通过 `--compiler-root` 或 `YIAN_ROOT` 指定资源根。

原生运行时使用 `--compiler-root`、非空 `YIAN_ROOT` 或可执行文件关联的资源根，按此顺序选取。CLI 在构造编译配置时选定该根目录。

### 2.10 `--raw-pointers` — 裸指针表示

```bash
yianc --raw-pointers main.an
```

用裸 8 字节指针替换胖指针表示，不发射 fat 指针检查、锁槽与帧锁；固定数组边界检查仍可发射。这是诊断模式，不提供内存安全保证。
`anx build --raw-pointers` 把该开关透传给编译器。

### 2.11 `--check` — 只做前端与中端检查

```bash
yianc --check main.an
```

运行前端与中端：词法、语法、desugar、名称与类型解析、类型检查、编译期分支选择、模式覆盖与
definite-assignment 检查；不进入 CFG/LLVM，不生成编译器产物。诊断以文本写到 stderr；退出码
`0` 表示成功，`1` 表示有错误；只有警告时仍返回 `0`。第一个错误立即终止分析并由 `main`
写出，warning 在发现时立即写出且不中断编译。`--check` 与普通编译执行相同的前端和中端流程。
诊断标题为 `error[E401]: …`、`warning[W501]: …`；编号决定等级，文件级位置带独立路径行，源码
位置带 `--> path:line:column` 与源码摘录。Standalone 以唯一输入文件为程序入口，其中必须定义 `main`；`bin` 和 `hybrid` 包模式使用根包声明的入口文件。Standalone、`bin` 和 `hybrid` 缺少入口或 `main`、`main` 泛型或返回类型不是 `void` 都会报错。纯 `lib` 根包不需要入口。`hybrid` 的入口按程序入口规则校验，同时合并检查根包公开函数。
全部输入文件（含标准库）都参与解析、受限操作预检、签名解析、常量求值及声明校验。函数体的类型、模式覆盖与确定赋值检查按根包种类选择起点：`bin`、standalone 和合成测试根从入口可达的具体过程开始；`lib` 从根包公开非泛型顶层函数开始；`hybrid` 合并两组起点并按具体过程去重。方法、私有函数和泛型实例只在被具体调用时检查；standalone 也按使用检查标准库函数体。程序入口存在时，合并范围遇到另一个顶层 `main` 报 `E505`。

`--check` 接受 `--packages`、`--unit`、`--compiler-root`、`--raw-pointers`、`-t`、`-O`、`--dump DIR`、
`--profile`、`--profile-output` 和日志选项；显式 `-t lib` 与 `--check` 互斥。`-o`（`--output`）、`--link-lib` 和 `--link-search` 在检查模式下静默忽略，仍须按命令行语法提供参数值。
`--dump DIR` 只写 `tokens.txt`、`ast.txt` 和成功分析时的 `hir.txt`。

### 2.12 `--no-cfg-inline` 与 `--no-fat-check-elimination` — 关闭 CFG 优化

默认编译在 CFG 上依次执行中立图构建、有界 CFG 内联、安全激活（检查、逻辑帧计划、表示绑定）和按槽检查消除，然后交给 LLVM 机械展开。两个开关独立关闭可选优化：

```bash
yianc --no-cfg-inline main.an
yianc --no-fat-check-elimination main.an
yianc --no-cfg-inline --no-fat-check-elimination main.an
```

关闭优化不关闭安全激活：检查插入、逻辑子帧和表示选择仍然执行，程序语义不变。`--raw-pointers` 下不插入胖指针生命周期检查或帧锁，原有裸指针边界与范围检查保留。`--check` 接受这两个开关，但不运行后端 pass。

### 2.13 格式化源码 — `yian-fmt`

native `yianc` 不包含格式化 action，`--format`、`--format-check`、`-w` 和 `--write` 都是未知选项。
格式化使用独立命令：

```bash
yian-fmt main.an                  # One file: print formatted source to stdout.
yian-fmt --write src              # Multiple files: rewrite in place.
yian-fmt --check src              # Report files needing formatting; exit 1 on differences.
yian-fmt --stdin --stdin-filepath label.an < main.an
```

`yian-fmt` 只做词法与语法分析，再按规范化空白、换行与注释位置重新发射。文件模式无法格式化的文件
打印 `skip <path>: cannot be formatted` 并继续处理；退出码 2 优先于 3，差异检查为 1。stdin 模式只
输出格式化文本。`anx fmt` 与语言服务器通过子进程调用同一命令。完整契约见
[格式化器](../../docs/manual/28.formatter.md)。

### 2.14 `--link-lib` / `--link-search` — 原生链接

```bash
yianc --link-lib m --link-search /path/to/libs main.an
```

FFI 权限由包清单的 `ffi` 字段授予；Standalone 的虚拟单文件包 `ffi` 为 `false`，因此独立编译不能声明或调用 C 接口。`--link-lib NAME` 和 `--link-search DIR` 可重复，分别向生成可执行文件时的链接命令加入 `-lNAME` 和 `-LDIR`。编译模式校验库名，在 `-t exe` 的最终链接步骤使用这些选项；`-t ll` 与 `-t bc` 保留外部符号。检查模式静默忽略这两个选项。

声明 `[native.llvm]` 的包使用 LLVM 22 的 `llvm-config` 确定组件及系统库参数，要求 Linux x86-64 LP64 环境和 x86-64 Linux C 链接器。`[native.c]` 的 shim 使用 `-O2 -fPIC -std=c11` 和所属包的 include dirs；所有程序、运行时和 shim 对象先链接，之后按可达包顺序将显式归档放入一个 linker group。没有 LLVM 声明时不查询 `llvm-config`。`-t exe` 编译并链接包内 native 输入、YIAN 运行时及所需系统库。语言层的 C ABI 限制与封送操作见 [FFI 参考](../../docs/grammar/17.ffi.md)。

### 2.15 前端观察

`--dump DIR` 输出已完成阶段的中间文件。前端写出 `tokens.txt` 和 `ast.txt`，中端写出 `hir.txt`。

## 3. 日志与调试输出

Yian 编译器内置结构化日志系统；日志由 `--log` 启用，`--log-spec` / `--log-file` 配置规则和路径，缺少 `--log` 时显式传入它们会报错，中间产物的完整转储
由 `--dump DIR` 写出。`--token`、`--ast`、`--hir`、`--cfg`、`--emit-llvm` 不是命令行选项。

### 3.1 `--log-spec` — 配置日志级别

规则用 `channel=level` 表示，多条规则以逗号分隔。第一条匹配规则决定阈值。频道名可匹配同名频道和以点分隔的子频道，`all` 匹配全部频道。省略 `--log-spec` 或传入空字符串时，使用默认的 `WARN` 阈值。

```bash
# DEBUG summaries for all stages.
yianc --log --log-spec "all=DEBUG" tests/basic/array/assign.an

# Trace concrete procedure checks.
yianc --log --log-spec "type_check=TRACE" tests/basic/array/assign.an
```

### 3.2 日志级别

级别名称不区分 ASCII 大小写。未知级别会报 `E602`，诊断会显示该值。

| 级别    | 说明                     |
| ------- | ------------------------ |
| `OFF`   | 关闭                     |
| `ERROR` | 错误                     |
| `WARN`  | 警告及错误（默认）       |
| `INFO`  | 增加关键进度消息         |
| `DEBUG` | 增加阶段开始消息         |
| `TRACE` | 增加具体过程检查消息     |

### 3.3 `--log-file` — 覆盖默认日志路径

通过筛选的日志写到 stderr 和已打开的日志文件。普通编译和 `--check` 启用日志时都默认打开 `build/compile.log`，`--log-file` 可覆盖该路径。

```bash
yianc --log --log-spec "all=DEBUG" --log-file /tmp/debug.log tests/basic/array/assign.an
```

### 3.4 环境变量

```bash
# Write an additional log to PATH.
YIAN_LOG_FILE=/tmp/debug.log yianc --log tests/basic/array/assign.an
```

### 3.5 日志频道列表

| 频道                | 说明                                    |
| ------------------- | --------------------------------------- |
| `main`              | 编译主流程、输入准备、语义分析与原生链接 |
| `type_check`        | 具体过程检查                            |
| `cfg`               | HIR 到 CFG                              |
| `llvm`              | LLVM 下降与目标发射                     |

## 4. 常见工作流

### 4.1 快速编译运行

```bash
yianc tests/basic/array/assign.an && ./build/a.out
```

### 4.2 调试类型错误

```bash
yianc --log --log-spec "type_check=TRACE" tests/basic/array/assign.an
```

### 4.3 查看各阶段摘要

```bash
yianc --log --log-spec "main=DEBUG" tests/basic/array/assign.an
```

输出示例：

```text
[DEBUG][main] compiler.total
[INFO][main] compiling source inputs
[DEBUG][main] preprocessing
[DEBUG][main] frontend
[DEBUG][main] semantic analysis
[DEBUG][main] native linking
```

### 4.4 前端与中端检查（不发射 LLVM）

```bash
yianc --check tests/basic/array/assign.an
```

### 4.5 导出 LLVM IR

```bash
yianc -t ll -o output.ll tests/basic/array/assign.an
```

## 5. 运行时库与链接

`-t exe` 的产物需要运行时库（`runtime/`）：进程级对象（参数、锁槽、键计数器、帧锁影子栈）、失败路径、C 入口包装 `main`，以及堆分配器。

```text
yianc/src/codegen/abi/runtime.an 共享帧锁/块头常量与运行时消息
runtime/include/yian_rt.h        C ABI 声明与唯一尺寸类表
runtime/src/*.c                  C 源码
runtime/selftest/selftest.c      自测
runtime/build.py                 构建、native/C ABI 一致性断言、自测
build/runtime/libyian_rt.{o,a}   产物（首次使用时构建并缓存）
```

| 目标 | 处理 |
| --- | --- |
| `exe` | `clang <user>.o build/runtime/libyian_rt.a -o <out>` |
| `ll` / `bc` | 运行时不并入：运行时符号是外部声明/未定义符号，需要自行链接运行时库 |

原生 `yianc` 对模块内普通生成函数（`yian.fn.<TypeId>`，含方法、泛型实例与闭包生成函数）使用
`internal` 链接性，对 `ll`、`bc`、`exe` 一致生效；入口 `__yian_main`、`extern "C"`
声明与运行时符号保持外部名称。因此 `-t ll`/`bc` 产物只留下运行时符号与 C 声明待链接，
未被引用的普通函数可被优化器和链接器删除。`pub` 是 YIAN 级可见性，不改变该分类。

自行链接 `-t ll`/`bc` 的产物时，需要满足下表这些符号（都在 `yian_rt.h` 里声明）：

| 类别 | 符号 |
| --- | --- |
| 进程参数 | `__yian_argc`、`__yian_argv`（由包装 `main` 校验并写入） |
| 锁表与键 | `__yian_key_stack`、`__secl_lock_table[]`、`__secl_frame_lock_depth`、`__secl_lock_bump`、`__secl_lock_free_head`、`__secl_lock_bump_take`、`__secl_lock_release` |
| 入口与失败路径 | 包装 `main`、`__yian_runtime_fail`、`__yian_panic` |
| 堆 | `__secl_pool_alloc`、`__secl_pool_alloc_class`、`__secl_pool_release` |

堆分配器是单线程尺寸类 arena：64 KiB、64 KiB 对齐的 slab，每个尺寸类一条空闲块链加一个正在填充的 slab；大于最大类的请求走独占尺寸块，并按额度缓存、按 `madvise` 归还物理页。用户程序不直接调用它：尺寸在编译期已知的分配点由编译器直接传尺寸类号（`YIAN_CLASS_BYTES` 的下标），否则传字节数。

尺寸类表是 C 分配器的唯一来源。`runtime/build.py --check-consistency-only` 将 native `runtime.an` 中的帧锁槽数、槽宽、块头字节数和 S002/R002/R003 消息与 C 头文件核对；Clang 静态断言检查整数表达式、尺寸类数量、正数和递增顺序。该入口不构建运行时库或运行自测。`--check` 仍会构建运行时库、执行 ABI 核对并运行普通自测，`--asan` 保留 ASan/UBSan 流程。

手动构建与校验：

```bash
python3 runtime/build.py            # Build unless already current.
python3 runtime/build.py --check-consistency-only  # Check native/C ABI only.
python3 runtime/build.py --check    # ABI consistency checks and self-tests.
python3 runtime/build.py --asan     # ASan/UBSan self-tests.
```

## 6. 日志输出位置

- 启用 `--log` 时，通过筛选的日志输出到 stderr，默认另写 `build/compile.log`
- stderr 输出可以用 `2>/dev/null` 丢弃
- `--log-file PATH`：覆盖默认路径
- `YIAN_LOG_FILE=PATH`：环境变量方式指定额外文件
- 日志不影响 stdout，编译产物（如 `-t exe`）正常输出

## 7. 相关文件

| 文件 | 说明 |
| --- | --- |
| `yianc/src/main.an`、`yianc/src/config.an` | 编译器命令行与驱动入口 |
| `yianc/src/telemetry/trace.an` | 日志和计时入口 |
| `fmt/src/` | 独立格式化器 |
| `runtime/` | C 运行时 |
