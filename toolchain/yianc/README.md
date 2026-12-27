# yianc 命令行使用文档

本文档说明原生 `yianc` 的命令行。格式化由独立的 `yian-fmt` 命令完成。

## 1. 基本用法

```bash
yianc [options] <source.an>
```

- `source.an`：Standalone 的唯一位置参数。Standalone 编译只接受一个 `.an` 文件；目录、普通非 `.an` 文件和不存在的路径报 `E399`。
- Standalone 按配置的资源根自动加入标准库源码，不需要把 `lib/src` 放进参数；源文件只能导入该标准库包下的模块，其他首段报未知包 `E308`。
- 多文件项目使用 `anx build`。手工交接时，`--unit` 描述一个包的源码与依赖产物，程序对象再由 `--link` 与选定产物链接；`-t ll|bc` 也接受单包描述（见 2.6、2.7）。
- 程序目标要求有效入口；`-t lib` 构建库且不需要入口。`--check` 对 `lib` 不需要入口，并按动作和包种类选择函数体检查起点（见 2.11 `--check`）。
- 成功和 `--help` 的退出状态为 `0`。命令行用法错误报 `E601`，日志规则错误报 `E602`，描述文件、产物和依赖的内容校验失败报 `E399`。编译诊断保留自己的码。环境失败在 stderr 打印 `yian: panic: <操作>: <原因>`。诊断错误和 panic 都以状态 `1` 退出。panic 直接终止进程，可能留下私有工作目录或未完成的文件。

```bash
# Compile one test file; the standard library is added implicitly.
yianc verification/language/basic/array/assign.an

# Check the same file without producing an artifact.
yianc --check verification/language/basic/array/assign.an
```

### 1.1 工具链要求

编译器使用 LLVM 22。生成可执行文件需要 C 编译与链接工具，声明 LLVM 原生依赖的包需要 LLVM 22 的 `llvm-config`。

```bash
scripts/setup_llvm_toolchain.sh          # Install missing native tools; requires sudo.
scripts/setup_llvm_toolchain.sh --check  # Report installed versions.
```

原生工具链的安装见[安装与环境](../anx/docs/guide/05.install.md)。

链接阶段使用的 C 编译器按 `$YIAN_CC` → `clang` → `cc` 选择，不隐式回落到带版本号的 `clang-18`/`clang-20`：

```bash
export YIAN_CC=/usr/lib/llvm-22/bin/clang
```

## 2. 命令行参数

### 2.1 输入路径

```bash
yianc [options] <source.an>
```

Standalone 的唯一位置参数必须是以 `.an` 结尾的普通文件。位置参数数量错误报 `E601`，传入目录、普通非 `.an` 文件或不存在的路径时报 `E399`。这两类错误均以状态 `1` 退出。

`--unit FILE` 不接受位置参数：本包源码由描述文件中的 `modules` 声明。`--link` 也不接受 YIAN 源码参数。

### 2.2 `-t` / `--target` — 输出目标类型

| 值     | 说明                     |
| ------ | ------------------------ |
| `exe`  | Standalone 可执行文件（默认） |
| `ll`   | LLVM IR 文本 (.ll)       |
| `bc`   | LLVM bitcode (.bc)       |
| `lib`  | 单包库产物 (.ylib)；`--check -t lib` 写检查产物 (.yli) |
| `obj`  | 单包程序对象 (.o)，由 `--link` 链接 |

动作与目标必须匹配：

- `-t lib` 只能与 `--unit` 一起使用，且单包描述的 `kind` 必须是 `lib` 或 `hybrid`。库构建把本包源语法模块树（YAST）、可重定位 YIAN 对象、C/LLVM shim 对象和静态归档写入一个 `.ylib`；纯库入口为 `None`；hybrid 依赖产物保留入口身份以维持入口模块的导入限制。库内普通 `pub fn main` 不生成 `__yian_main`。
- `--check -t lib` 写一个接口产物（约定扩展名 `.yli`），内容为 YAST 模块树、定义、源码位置、权限和依赖身份，不含对象、实例或原生成员。它要求 `-o PATH`。
- `-t obj` 只能与 `--unit` 一起使用，且描述的 `kind` 必须是 `bin` 或 `hybrid`。它只生成一个含 YIAN 代码的可重定位程序对象；本包的 C/LLVM 原生输入推迟到 `--link`。
- `-t ll` 与 `-t bc` 用于 Standalone，或在 `--unit`（`bin`/`hybrid`）下输出多文件程序的中间产物。它们不生成可执行文件。
- 单包描述不提供程序可执行文件目标：`--unit -t exe` 是命令形状错误。程序对象由 `-t obj` 生成，最终由 `--link` 链接（见 2.7）。
- `--check` 可以与 `-t lib` 一起使用写接口产物；`--check -t obj` 被拒绝。普通 `--check` 不生成产物，它按真实 LLVM 布局求编译期 `sizeof`，在语义检查结束后退出。

```bash
yianc -t ll verification/language/basic/array/assign.an
```

### 2.3 `--output-dir DIR` 与 `-o NAME` — 输出目录和产物名

编译器把本次写出的成品、临时文件和观察结果放在同一个输出根目录下，缺省为当前目录下的 `build/`。指定 `--output-dir DIR` 可以选择其他目录：

```bash
yianc --output-dir dist -o my_prog verification/language/basic/array/assign.an
```

成品是 `dist/my_prog`。`-o` 接受单个文件名，`--check -t lib` 与 `--link` 要求显式提供。缺省文件名为
`a.out`（exe）、`a.ll`（ll）、`a.bc`（bc）、`a.ylib`（lib）和 `a.o`（obj）。`-t` 决定内容格式，显式指定的文件名和后缀原样保留。文件名与已启用的 `dump`、`profile` 或 `compile.log` 输出位置冲突时报告命令行错误。

请求写出成品、日志或转储时，编译器在启动各阶段前创建一次输出根目录。单文件产物通过标准库在目标目录原子写入。原生链接和库打包在输出目录下使用私有工作目录，发布阶段正常返回时由 `TemporaryDirectory.drop()` 清理，panic 可能留下该目录。纯 `--check` 和兼容性查询无需创建输出目录。只请求计时报告时，报告写出阶段准备其目录。

### 2.4 `-O` — 优化等级

```bash
yianc -O2 verification/language/basic/array/assign.an
```

`-O` 接受 `0`、`1`、`2`、`3`，省略时取 `0`。非法值报 `E601` 并以状态 `1` 退出。优化等级用于以下三个位置：

1. **LLVM IR 级优化 pass**：对非 `-t ll` 目标（exe/bc），发射前按该等级运行 LLVM 优化 pipeline（`-O0` 不运行 IR pass）；
2. **后端 target machine**：`create_target_machine(opt=N)`，`-O0` → 0；
3. **链接 C 编译器**：按 `$YIAN_CC` → `clang` → `cc` 选择链接器，并加 `-O<N>`。

`-t ll` 输出始终为**未优化**的 IR（零优化保留，供调试）；`-t bc` 导出的是序列化后的 IR，
按同一个 `-O` 档位处理。

### 2.5 `--profile` — 编译耗时报告

```bash
yianc --output-dir build --profile verification/language/basic/array/assign.an
```

`--profile` 在输出根的 `profile/` 下创建 `profile.jsonl`，每行记录一个 JSON 对象。启动时清空旧的 `profile.jsonl` 并删除旧 `profile.txt`，因此一次运行只对应一份记录。`meta.fields` 保存工具、目标、优化级别和指针模式。`span` 保存阶段名、编号、父编号、开始时刻和耗时。时刻和耗时以单调钟纳秒为单位，`self_ns` 为扣除直接子项后的耗时。

`compiler.total` 是根阶段。其余记录按实际动作产生，包括 `preprocessing`、`frontend`、`semantic_analysis`、`cfg_pipeline`、`llvm_pipeline`、`native_pipeline` 和 `library_publish`。`--link` 运行原生链接，`--check -t lib` 发布接口。

成功收尾时，编译器写出带状态、结束时刻和问题的 `end` 记录，并把同一批阶段计时汇总为 `profile.txt`。anx 使用 `end.t` 结束子进程等待计量，将后续写报告的时间排除在 `build_total_ns` 之外。直接退出的编译错误分支留下已记录的阶段，缺少 end 表示报告不可用。打开记录文件、收尾或写出报告失败时，编译器以 panic 终止。

编译目标记为 `exe`、`ll`、`bc`、`lib` 或 `obj`，`--link` 记为 `link`，`--check` 记为 `check`。记录字段见 [trace 库](../third_party/trace/README.md)。anx 会收集每次编译器调用的记录，见 [anx CLI](../anx/README.md)。

### 2.6 `--unit` — 单包描述与依赖产物

```bash
yianc --unit app.unit.json -t obj -o app.o src
yianc --unit app.unit.json --check src
yianc --unit math.unit.json -t lib -o math.ylib src
yianc --unit math.unit.json --check -t lib -o math.yli src
yianc --unit app.unit.json -t ll -o app.ll src
```

`--unit FILE` 读取一个 JSON 对象，完整顶层字段为：

```json
{
  "name": "app",
  "kind": "bin",
  "modules": [
    { "name": "main", "path": "/path/to/app/src/main.an" },
    { "name": "core/io", "path": "/path/to/app/src/core/io.an" }
  ],
  "entry": "main",
  "dependencies": ["math"],
  "libraries": ["/path/to/math.ylib", "/path/to/std.ylib"],
  "knownPackages": ["testkit"],
  "ffi": false,
  "allowRestricted": false,
  "nativeC": { "sources": ["native/shim.c"], "includeDirs": ["include"], "archives": ["lib/libdep.a"] },
  "nativeLLVM": { "major": 22, "components": ["core"], "sources": ["native/host.c"] },
  "nativeRoot": "/path/to/app"
}
```

- `name`、`kind` 和 `modules` 必填；`kind` 为 `lib`、`bin` 或 `hybrid`。
- `modules` 非空；每项 `name` 非空、不重复，以 `/` 分隔模块段（`core/io` 对应 `import core.io`）；`path` 是存在的普通 `.an` 文件。模块名与文件所在目录无关。
- `entry` 是模块名：对 `lib` 必须省略或为 `null`，对 `bin`/`hybrid` 必填且必须是 `modules` 中的名字。
- `dependencies` 是**直接可导入**的包名。`libraries` 是本次编译可读取的全部产物路径，包含直接和传递依赖；编译器按每个产物的直接依赖身份校验闭包。`--unit` 不自动加入标准库源码，因此依赖产物必须包含标准库包，否则没有 prelude 可用。
- `knownPackages` 可选，列出项目内存在、但不是本单元依赖的包名。编译器为每个名字建立没有源码和产物的包记录，导入报 `E309`；名字已由本单元或 `libraries` 提供时忽略，未列出的未知首段仍报 `E308`。`anx` 用它区分 dev 依赖或无关包与拼错的名字。
- `ffi`、`allowRestricted` 缺省为 `false`，只作用于本包源码。
- `nativeC` / `nativeLLVM` 复用包清单字段；声明原生输入时必须提供 `nativeRoot`。原生子路径相对 `nativeRoot` 解析为规范绝对路径，且必须留在该目录内。`nativeLLVM.major` 必须为 `22`。
- 所有相对路径按描述文件所在目录解析。未知字段被拒绝。
- 描述文件中的模块路径、`libraries` 和 `nativeRoot` 在规范化失败时以 panic 终止，消息包含路径。

编译器读取每个产物容器的格式、成员摘要、兼容记录、依赖闭包、模块树和实例索引；不完整、不匹配、混搭或不可达的依赖在输入阶段报 `E399` 并指出文件或包名。模块树使用 YAST 编码，头版本当前为 `11`；旧协议或不同编译器生成的产物由兼容记录在解码前拒绝，需要以当前编译器重建。含默认断言消息的模块在解析时把固定消息（包含生产模块源码路径与 `assert` 关键字位置）写入断言节点并随模块树保留，消费者直接使用解码后的文本；逻辑模块路径、诊断路径和源码位置保持不变。产物单元的诊断路径为 `<包名>/<原始相对源文件>`，不读取生产者源码。库与接口模块树在发布前按与读取相同的深度和分配预算编码；超限模块报 `E399`，不写出无法读取的产物。

各动作的产物与包种类限制见 2.2。库构建（`-t lib`）和库检查（`--check -t lib`）接受 `lib`/`hybrid`；程序对象与 IR/bitcode 接受 `bin`/`hybrid`。普通 `--check` 接受三种种类，且可以消费 `.yli` 接口产物或 `.ylib` 库产物。代码生成与链接只接受带 YIAN 对象的库产物；仅接口产物用于代码生成时报 `E399`。

### 2.7 `--link` — 链接程序对象

```bash
yianc --link app.link.json -o app
```

`--link FILE` 读取一个 JSON 对象：

```json
{
  "object": "/path/to/build/app.o",
  "libraries": ["/path/to/math.ylib", "/path/to/std.ylib"],
  "ffi": false,
  "nativeRoot": "/path/to/app",
  "nativeC": { "sources": ["native/shim.c"], "includeDirs": ["include"], "archives": ["lib/libdep.a"] },
  "nativeLLVM": { "major": 22, "components": ["core"], "sources": ["native/host.c"] }
}
```

- `object` 和 `libraries` 必填；`object` 是 `--unit -t obj` 生成的程序对象，`libraries` 是本次链接选定的全部库产物。`-o NAME` 必填。
- `--link` 不接受 YIAN 源码参数，也不能与 `--unit` 或 `--check` 组合。它不读取资源清单来获得标准库包，标准库身份来自选定的产物。
- `ffi`、`nativeRoot`、`nativeC`、`nativeLLVM` 描述**本程序自己的**原生输入；库包的原生成员已在编库时打包进对应产物，链接不从生产者源码树重新发现头文件、C 源或归档。声明原生输入时必须提供 `nativeRoot`。
- 归档头截断或格式无效时报告 `E399`。归档打开或读取失败时以 panic 终止。
- 链接验证每个产物的包身份、依赖键和内容摘要，以及产物中记录的编译器与配置兼容条件。任一失败报 `E399` 并指出文件或包名；平台链接器失败保留其输出。
- `--link-lib` / `--link-search` 在这里与 Standalone 可执行文件一样作用于实际链接（见 2.14）。
- `object`、`nativeRoot` 和 `libraries` 无法规范化时以 panic 终止，消息包含路径。

不传 `--unit`、`--link` 时为 Standalone 模式：只接受一个 `.an` 文件，编译器按资源根自动加入标准库源码。根包名为入口文件去掉 `.an` 后的名字，只声明这一个模块，模块名同根包名；源文件只能导入该标准库包下的模块，其他首段报未知包 `E308`。编译器不扫描输入文件的兄弟文件或所在目录的清单，因此多文件程序要使用 `anx build` 或单包描述。资源包的身份、种类和权限由 `<资源根>/lib/package.anx` 提供，`--compiler-root` 或 `YIAN_ROOT` 定位该资源根。

### 2.8 `--dump` — 写出中间产物

```bash
yianc --dump verification/language/basic/array/assign.an
```

各阶段驱动在写出转储前创建转储目录。创建目录或写出转储失败时以 panic 终止。

编译模式把 `tokens.txt`、`ast.txt`、`hir.txt`、`types.tsv`、`symbols.tsv`、`cfg.txt` 写到输出根下的 `dump/`，运行代码生成时另写 `ir.ll`。`types.tsv` 逐行给出每个定义的编号、种类、所属模块、声明行和名字，`symbols.tsv` 给出每个符号的编号、种类、单元、可见性和名字；可见性列对普通 `pub`/`pub(ffi)` 写 `1`，对包内 `pub(package)`、私有声明及局部符号写 `0`，用于把内部编号反查回源码。各文件只在对应阶段成功后写出：`tokens.txt` 在词法阶段全部成功后写出源码 token；`ast.txt` 在语法解析、产物追加和传播校验成功后写出源语法 AST，保留派生标注、配方和合成标记；`hir.txt` 在中端成功后写出已展开的控制流；`cfg.txt` 在 CFG 生成后写出；`ir.ll` 在生成编译产物后写出。解析或传播校验失败时只保留 `tokens.txt`；中端分析失败时保留 `tokens.txt` 和 `ast.txt`，不写 `hir.txt`；后续阶段失败时已写出的文件保留。`ir.ll` 从生成编译产物后的同一 LLVM 模块序列化，启用优化时反映优化后的 IR。所有请求的转储成功后，编译器才写出最终产物。`--check --dump` 只写 `tokens.txt`、`ast.txt` 和成功分析时的 `hir.txt`、`types.tsv`、`symbols.tsv`。默认关闭。

`ast.txt` 是 JSON 数组，每个单元写成 `{"path": <源码路径>, "ast": <Program>}`。节点包装写成 `{"data": ..., "span": {"start": [row, column], "end": [row, column]}}`；结构体写成字段对象；枚举写成 `{"variant": "变体名", "fields": {...}}`，无载荷变体的 `fields` 为空对象；切片写成数组；`Option` 写成值或 `null`；`CText` 写成字符串。浮点字面量写出 `raw`、十进制位型 `bits` 字符串和 `suffix`；派生配方保留 `shape`、`signature`、`body`、`signature_span` 和 `body_span`；合成标记保留在对应字段中。`hir.txt` 的过程与节点写出 `kind`、类型、位置、place 和 `children` 等字段，直接反映展开后的 `Loop`、`Match`、`If`、`Defer` 等控制流。

观察 JSON 使用 512 的嵌套深度上限。序列化超限时 panic `stage dump exceeds JSON writer limits`；写入失败时按观察文件 panic `write token dump <path>: ...`、`write ast dump <path>: ...`、`write HIR dump <path>: ...`、`write CFG dump <path>: ...` 或 `write IR dump <path>: ...`。深度超限不写出截断文件；目标路径被目录等对象占用时保留该目标并报告失败。`types.tsv` 与 `symbols.tsv` 的逐行追加失败被忽略。

`cfg.txt` 是函数数组，按函数、块和终结指令分层：每个函数对象包含 `function`、`callable`、`result`、`parameters`、`safety_stage`（`neutral`/`prepared`/`optimized`）、`scopes`（`id`、`parent`、`callable`、`needs_lock`）、`representations`（`type`、`representation`）、`values`（`id`、`type` 及种类字段）和 `blocks`；每个块包含 `block`、`instructions` 与 `terminator`。每条指令只写出 `operation`、`result`、`checks`、`guards` 和 `live_proofs` 五个键。`Operation`、`Terminator`、`SafetyCheck`、`IndexBounds` 与 `AccessKind` 写成 `{"variant": "变体名", "fields": {...}}`，无载荷变体的 `fields` 为空对象，`AccessKind` 作为嵌套枚举出现在字段中。ID 写出各自数值索引，`Vec` 与切片写成数组，二元组写成二元素数组，空 `Option` 写成 `null`。`guards` 保留 `kind` 与 `site`，`live_proofs` 保留 `address` 与 `witness`（`block`、`instruction`、`check`）。`ScopeEnter` 与 `ScopeExit` 的 scope ID 位于 `fields.scope`，不写顶层投影键。

### 2.9 `--compiler-root` — 指定检出根

```bash
yianc --check --compiler-root /path/to/yian main.an
```

资源根包含 `lib/`（标准库包及其 `package.anx` 清单）和 `runtime/`。它按 `--compiler-root` → 非空 `YIAN_ROOT` → 运行中的可执行文件所在安装前缀下的 `share/yian` 的顺序选取。Standalone 从该根的 `lib/package.anx` 取得标准库包名、种类和权限，并读取其源码；`--unit`/`--link` 不读取资源清单，而是通过依赖产物取得标准库。运行检出目录内的构建产物时，通过 `--compiler-root` 或 `YIAN_ROOT` 指定资源根。

原生运行时和原生链接也使用同一个资源根；`--link` 和 Standalone `exe` 需要该根。CLI 在构造编译配置时选定该根目录。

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

运行前端与中端：词法、语法与传播校验、名称与类型解析、类型检查、编译期分支选择、模式覆盖与
definite-assignment 检查；不进入 CFG/LLVM，不生成编译器产物。诊断以文本写到 stderr；退出码
`0` 表示成功，`1` 表示有错误；只有警告时仍返回 `0`。第一个错误立即终止分析并由 `main`
写出，warning 在发现时立即写出且不中断编译。`--check` 与普通编译执行相同的前端和中端流程。
诊断标题为 `error[E401]: …`、`warning[W501]: …`；编号决定等级，文件级位置带独立路径行，源码
位置带 `--> path:line:column` 与源码摘录。Standalone 以唯一模块为程序入口，其中必须定义 `main`；`--unit` 的 `bin`/`hybrid` 使用描述声明的入口模块。Standalone、`bin` 和 `hybrid` 缺少入口或 `main`、`main` 泛型或返回类型不是 `()` 都会报错。纯 `lib` 根包不需要入口。`hybrid` 的入口按程序入口规则校验，同时合并检查根包普通 `pub` 函数。
全部输入（含依赖产物中的模块）都参与声明校验、受限操作预检、签名解析和常量求值；本包源码另经完整前端。函数体的类型、模式覆盖与确定赋值检查按根包种类选择起点：`bin`、standalone 和合成测试根从入口可达的具体过程开始；`lib` 从根包普通 `pub` 的非泛型顶层函数开始；`hybrid` 合并两组起点并按具体过程去重。方法、私有函数和泛型实例只在被具体调用时检查；standalone 也按使用检查标准库函数体。程序入口存在时，合并范围遇到另一个顶层 `main` 报 `E505`。

`--check` 接受 `--unit`、`--compiler-root`、`--raw-pointers`、`-t`、`-O`、`--dump`、
`--profile`、`--output-dir` 和日志选项；`--check -t lib` 写接口产物并需要 `-o NAME`，`--check -t obj` 被拒绝。`-o`（`--output`）在普通检查模式下静默忽略，`--link-lib` 和 `--link-search` 也静默忽略，仍须按命令行语法提供参数值。
`--dump` 只写 `tokens.txt`、`ast.txt` 和成功分析时的 `hir.txt`、`types.tsv`、`symbols.tsv`。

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
打印 `skip <path>: cannot be formatted` 并继续处理；语法失败退出 3，参数错误退出 2，差异检查退出 1。I/O 失败以 panic 终止并退出 1。stdin 模式只
输出格式化文本。`anx fmt` 与语言服务器通过子进程调用同一命令。完整契约见
[格式化器](../../docs/manual/28.formatter.md)。

### 2.14 `--link-lib` / `--link-search` — 原生链接

```bash
yianc --link-lib m --link-search /path/to/libs main.an
```

FFI 权限由源码所属包的 `ffi` 字段授予；Standalone 的虚拟单文件包 `ffi` 为 `false`，因此独立编译不能声明或调用 C 接口。`--link-lib NAME` 和 `--link-search DIR` 可重复，分别向实际链接命令加入 `-lNAME` 和 `-LDIR`。它们在 Standalone `exe` 与 `--link` 生效；`-t obj`、`-t lib`、`-t ll` 和 `-t bc` 不链接。检查模式静默忽略这两个选项。

声明 `nativeLLVM` 的包使用 LLVM 22 的 `llvm-config` 确定组件及系统库参数，要求 Linux x86-64 LP64 环境和 x86-64 Linux C 链接器。`nativeC` 的 shim 使用 `-O2 -fPIC -std=c11` 和所属包的 include dirs。库构建把本包 shim 对象和静态归档打包进 `.ylib`；最终链接使用这些已打包成员，不再读取生产者源码或头文件。程序自己的原生输入在 `--link`（或 Standalone `exe`）准备。所有程序对象、运行时和 shim 对象先链接，之后按可达产物顺序将显式归档放入一个 linker group。没有 LLVM 声明时不查询 `llvm-config`。语言层的 C ABI 限制与封送操作见 [FFI 参考](../../docs/grammar/17.ffi.md)。

### 2.15 前端观察

`--dump` 输出已完成阶段的中间文件。前端写出 `tokens.txt` 和 `ast.txt`，中端写出 `hir.txt`、`types.tsv` 和 `symbols.tsv`。

### 2.16 `--print-compatibility` — 编译设置兼容摘要

```bash
yianc --print-compatibility [--compiler-root PATH] [-O LEVEL] [--raw-pointers]
yianc --print-compatibility --no-cfg-inline --no-fat-check-elimination
```

在不读取源码、不生成产物的前提下，输出当前编译器 ELF、资源根 runtime 输入、target triple、data layout、
LLVM 版本、指针模式、优化等级、CFG 内联和胖检查消除设置的版本化 SHA-256。成功时 stdout 只有一行
64 个小写十六进制字符，失败时退出非零并把原因写到 stderr。摘要按固定字段顺序和 `compatibility-v1`
域标签编码；同一编译器、资源根和选项得到同一行。

查询不接受源码参数、`--unit`、`--link`、`--check`、`-t`、`-o`、`--dump`、`--profile`、
`--output-dir`、`--log`、`--log-spec`、`--link-lib` 和 `--link-search`。
`--compiler-root`、`-O`、`--raw-pointers`、`--no-cfg-inline` 和 `--no-fat-check-elimination` 会被采用。
`anx` 在复用包产物之前用它取得当前设置。

## 3. 日志与调试输出

Yian 编译器内置结构化日志系统；日志由 `--log` 启用，`--log-spec` 配置规则，缺少 `--log` 时显式传入会报错，中间产物的完整转储
由 `--dump` 写出。`--token`、`--ast`、`--hir`、`--cfg`、`--emit-llvm` 不是命令行选项。

### 3.1 `--log-spec` — 配置日志级别

规则用 `channel=level` 表示，多条规则以逗号分隔。第一条匹配规则决定阈值。频道名可匹配同名频道和以点分隔的子频道，`all` 匹配全部频道。省略 `--log-spec` 或传入空字符串时，使用默认的 `WARN` 阈值。

```bash
# DEBUG summaries for all stages.
yianc --log --log-spec "all=DEBUG" verification/language/basic/array/assign.an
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
| `TRACE` | 允许全部日志级别     |

### 3.3 日志文件

通过筛选的日志写到 stderr 和日志文件（默认为输出根下的 `compile.log`）。打开或写入日志文件失败时以 panic 终止。

```bash
yianc --output-dir out --log --log-spec "all=DEBUG" verification/language/basic/array/assign.an
```

### 3.4 日志频道列表

| 频道 | 说明 |
| --- | --- |
| `main` | 编译主流程、输入准备、语义分析与原生链接 |
| `cfg` | HIR 到 CFG |
| `llvm` | LLVM 下降与目标发射 |

## 4. 常见工作流

### 4.1 快速编译运行

```bash
yianc verification/language/basic/array/assign.an && ./build/a.out
```

### 4.2 调试类型错误

```bash
yianc --check verification/language/basic/array/assign.an
```

### 4.3 查看各阶段摘要

```bash
yianc --log --log-spec "main=DEBUG" verification/language/basic/array/assign.an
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
yianc --check verification/language/basic/array/assign.an
```

### 4.5 导出 LLVM IR

```bash
yianc -t ll -o output.ll verification/language/basic/array/assign.an
```

## 5. 运行时库与链接

Standalone `exe` 和 `--link` 的产物需要运行时库（`toolchain/runtime/`）：进程级对象（参数、锁槽、键计数器、帧锁影子栈）、失败路径、C 入口包装 `main`，以及堆分配器。`-t obj` 只发射程序对象，`-t lib` 把本包对象和原生成员打包，二者都不链接运行时。

```text
toolchain/yianc/src/codegen/abi/runtime.an 共享帧锁/块头常量与运行时消息
toolchain/runtime/include/yian_rt.h        C ABI 声明与唯一尺寸类表
toolchain/runtime/src/*.c                  C 源码
toolchain/runtime/selftest/selftest.c      自测
toolchain/runtime/build.py                 构建、native/C ABI 一致性断言、自测
build/runtime/libyian_rt.{o,a}   产物（首次使用时构建并缓存）
```

| 目标 | 处理 |
| --- | --- |
| `exe` / `--link` | `clang <user>.o <libraries> build/runtime/libyian_rt.a -o <out>` |
| `lib` | 本包对象与原生成员打包进 `.ylib`；不链接运行时 |
| `obj` | 只发射含 YIAN 代码的重定位对象；不链接运行时或本包原生输入 |
| `ll` / `bc` | 运行时不并入：运行时符号是外部声明/未定义符号，需要自行链接运行时库 |

原生 `yianc` 对模块内普通生成函数（`yian.fn.<类型编号>`，含方法、泛型实例与闭包生成函数）使用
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

尺寸类表是 C 分配器的唯一来源。`toolchain/runtime/build.py --check-consistency-only` 将 native `runtime.an` 中的帧锁槽数、槽宽、块头字节数和 S002/R002/R003 消息与 C 头文件核对；Clang 静态断言检查整数表达式、尺寸类数量、正数和递增顺序。该入口不构建运行时库或运行自测。`toolchain/runtime/build.py --check` 仍会构建运行时库、执行 ABI 核对并运行普通自测，`--asan` 保留 ASan/UBSan 流程。编译器自己的 `--check` 不编译 C、不链接，也不写可执行文件。

手动构建与校验：

```bash
python3 toolchain/runtime/build.py            # Build unless already current.
python3 toolchain/runtime/build.py --check-consistency-only  # Check native/C ABI only.
python3 toolchain/runtime/build.py --check    # ABI consistency checks and self-tests.
python3 toolchain/runtime/build.py --asan     # ASan/UBSan self-tests.
```

## 6. 日志输出位置

- 启用 `--log` 时，通过筛选的日志输出到 stderr 和输出根下的 `compile.log`
- stderr 输出可以用 `2>/dev/null` 丢弃
- 日志不影响 stdout，编译产物（如 `-t exe`）正常输出

## 7. 相关文件

| 文件 | 说明 |
| --- | --- |
| `toolchain/yianc/src/main.an`、`toolchain/yianc/src/config.an` | 编译器命令行与驱动入口 |
| `toolchain/yianc/src/telemetry/log.an`、`toolchain/third_party/trace/` | 日志写入与阶段计时 |
| `toolchain/fmt/src/` | 独立格式化器 |
| `toolchain/runtime/` | C 运行时 |
