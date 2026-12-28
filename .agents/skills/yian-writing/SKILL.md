---
name: yian-writing
description: Write, edit, review, explain, or debug YIAN code in .an files. Use for YIAN coding conventions, syntax, standard-library APIs, package imports, explicit resource cleanup, and compiler diagnostics.
---

# 编写 YIAN 代码

以下链接指向当前 checkout 的文档和源码。先读[仓库指引](../../../AGENTS.md)以及目标目录适用的 AGENTS.md。

编写代码以简洁且职责明确为第一要务：类型和上下文已经表达清楚的意图，不再写重复的构造、转换或包装。

## 每次使用时自动改进

1. **动手前**，读取当前工作区这份文件的最新内容，找出与任务相关的规则。把容易犯错的条件用于本次实现或审查，交付前回看实际代码，尤其检查失败分支。
2. **交付前**，回顾本次返工、诊断、审查发现和用户纠正。问自己：“如果一开始就知道哪条判断规则，第一次就能写对？”也检查已有规则是否误导了本次选择。已有规则清楚但漏用了，就修正本次工作，不重复加条目。
3. **核实适用范围**。语法和接口核对当前语言参考、声明或原生最小用例，运行时结论须有相应运行证据。风格取舍依据明确的通用约定或用户明确表达的长期偏好。检查一个可能不适用的相邻场景，例如只有一个变体要处理时用 `if let`，另一个变体也要处理时保留 `match`。沿用任务已有证据，遵守局部验证限制。证据不足、仅适用于某个模块或一次任务的做法不写入。
4. **自动写回**。有可复用的新结论时，无需提醒或逐条确认，重读对应段落并直接修改本文件的相关写作规则。写清适用条件、推荐写法和必要的例外，必要时附最小示例或稳定的源码、文档链接。优先修正或合并原条目，删除已证实失效的建议。保留其他人的改动，不追加使用日志、对话原文或计数。没有新结论就不改文件。
5. **检查结果**。用修订后的规则回看本次案例和相邻场景，确认能引导出正确选择，再检查差异。仅在实际写回时简述改了什么及依据。自动写回仅限本文件的 YIAN 写作指导，不改技能触发条件、本节、权限或验收要求。遵守只读和文件范围限制，不自动提交或推送。

## 文件、命名与公开接口

- 每个文件围绕一个主要职责命名。文件顶部放导入，每条 `from ... import ...;` 对应一个来源，按用途分组并清除未使用的导入。接着放常量、类型和实现。
- 类型、trait 和 enum 变体用 `PascalCase`，缩写按词拼写。函数、方法、字段和局部变量用 `snake_case`，常量用 `UPPER_SNAKE_CASE`。类型参数用短名称，如值类型 `T`、错误 `E`、键值 `K` 和 `V`。保留既有公开名称。
- 布尔字段和查询用肯定式，如 `ready`、`has_value`。主构造函数用 `new`，其他入口按来源或行为命名，如 `from_str`、`with_capacity`。
- 模块内部声明保持默认可见性。仅同包其他模块需要时用 `pub(package)`，包外调用或导入需要时才用 `pub`；同一位置不混用 `pub(package)` 与 `pub`。通过构造、修改和查询方法维护类型不变量。接口和字段要有当前调用者或明确契约，消费者专用的适配留在消费者一侧。删除最后一个用途时一并清理相关声明。改变公开契约时同步调用者和文档。
- 同一类型的方法通常放在一个 `impl` 中，按构造、修改、查询的顺序分组，段间留空行。有清晰的职责边界时可拆分。trait 实现单独成块，`impl Drop for T` 紧随该类型的固有实现，放在下一个类型之前。
- 容器型类型（持有元素集合或索引，如 `PackageMap`、`Libraries`、`SourceInfo`）的接口必须分成构造、修改、查询三段并按此顺序排列：构造建立空容器或从输入装载，修改增删元素并同步索引，查询只读取。查询不改变容器状态；修改可以转交被替换或移除元素的所有权，但不返回指向容器内部的借用。新增方法时放进对应段，不按调用顺序插入。
- 多字段 struct 按构造或语义顺序排列，通常每行一个字段；紧凑声明可以单行。enum 按语义排列变体，有载荷或注释时每行一个。trait 先写必需方法，再写语义通用的默认实现。

## 函数、分支与错误

- 写明参数和返回类型。一个函数负责一件事，按有意义的职责拆出私有函数。先检查前置条件、提前返回，正常路径使用尾表达式或末尾的 `return`。逻辑块之间留一个空行。
- 变量在首次使用附近初始化。类型不明或需要固定位宽时写显式类型。长表达式的中间结果用能说明含义的局部名称。位掩码和 ABI 常量用十六进制，计数和索引用十进制。
- 避免魔法数字：单位换算、超时、宽限和容量上限等写成模块级 `const`；类型界限用 `u64.max()`、`i64.max()` 等类型关联常量，不在表达式中重复字面量。
- 条件写作 `if ready { ... }`。短函数和单语句分支可以单行。只有一个变体需要处理且其余变体无需执行任何操作时，优先用 `if let`，例如 `if let Some(warning) = self.trace.finalize(true) { ... }`。多个变体各有处理逻辑时用 `match`，按变体顺序写分支，短分支写表达式，长分支写块。
- 可恢复的输入或 I/O 错误用 `Result<T, E>` 返回，使用 `?` 传播。调用者需要区分的错误用变体表示。用户输入路径用 `match`、`?` 或显式错误转换；只有构造过程已保证成功或夹具输入已知有效时才用 `.unwrap()`。
- 错误转换优先 `From` + `?`：当 `Result<T, E>` 的错误能按固定规则转换为当前函数返回的错误类型 `F` 时，实现 `impl From<E> for F`，调用处直接写 `?`。只为转换错误而写的 `match`——`Ok(value) => value, Err(problem) => return Err(convert(problem))`——应改写为 `expr?`。转换方法按值接收错误，负责转交或释放其资源。
- 转换需要上下文（诊断码、位置）时，优先让错误来源携带上下文：按失败阶段定义错误包装类型并各自实现 `From`，调用处仍是 `?`；只有同一来源必须在调用点按调用者的选择决定诊断信息时才显式转换。`?` 会跳过其后的收尾，已开启的 trace pass 等应由 `defer` 或 `rollback` 覆盖。见[标准库错误传播](../../../docs/grammar/14.standard_library.md#coretry--错误传播)。
- 内部不变量被破坏时在发现处直接调用 `@panic`，消息写明违反的条件。只有终止和格式化消息的分支直接写在调用处。遇到不可达状态应显式报错，返回默认值会掩盖问题。

## 语法与接口

- 查语法时，从[语言参考](../../../docs/grammar/index.md)定位章节。独立程序参考[快速入门](../../../docs/grammar/00.quick_start.md)，具体用法可对照 [verification/language/basic](../../../verification/language/basic) 中最近似的用例。循环用 `while`、`loop` 或 `for ... in`，变量声明用 `let`。
- 类型由上下文决定时的隐式转换、视图解引用与方法接收者查找见[上下文协调与自动解引用](#上下文协调与自动解引用)；显式转换只用于上下文无法表达类型的场合。
- 字面量非必要不加类型后缀：类型标注、字段、参数、返回值或相邻已定型操作数已确定类型时写 `0`、`1000`，不写 `0u64`、`1000i32`，例如 `const ID: u64 = 0;` 和 `Duration.from_millis(1000)`。仅在上下文确实无法确定类型或语义依赖宽度、有符号性时保留后缀；需要固定类型但初始化表达式不带上下文时，优先写显式标注而不是后缀，例如 `let seconds: i64 = 0;`。类型转换的操作数需要保留原类型时保留其后缀，例如 `u64(9223372036854775807i64)`。
- 调用标准库时，在 [toolchain/lib/src](../../../toolchain/lib/src) 查实际签名、导入路径、返回类型和资源约定。涉及包内或跨包导入时，先看项目的 `package.anx` 和[模块规则](../../../docs/grammar/13.modules.md)。
- 遇到编译诊断，先定位报错对应的源表达式，按当前语法和类型修正。使用默认的指针检查模式。涉及外部 C 接口时，查阅 [FFI](../../../docs/grammar/17.ffi.md) 中的权限、类型和资源边界。

### 模式、派生与回调

- 模式解构默认要求字段数完全一致；只绑定部分字段或为将来新增字段留余地时，写命名字段加尾部 `..`：`Variant(first = a, second = b, ..)`、无绑定时 `Variant(..)`，嵌套如 `Return(value = Some(v), ..)`。命名字段模式须列全字段或使用 `..`。
- 位置前缀加 `..`（`Variant(a, b, ..)`）会丢弃 `..` 前的位置值，需要绑定就写命名字段。`|` 备选项绑定相同局部名时可写在同一分支；消费者不依赖全部字段时避免精确位置模式，防止新增普通字段后逐处同步。见[模式匹配](../../../docs/grammar/07.pattern_matching.md)。
- 闭包用显式捕获列表，如 `|targets_in = &targets| (value: Item) -> () { ... }`，前缀 `&` 捕获引用。只需为单个 ID 或类型适配回调时，可用私有泛型适配器实现访问者 trait，不必引入 trait object 或临时 `Vec`；回调不应修改结构时按值传参。
- 派生配方可写泛型方法，签名与 trait 中的方法声明一致（含方法泛型与参数），如 `derive struct fn visit_ids<V>(visitor: V&) { $(self.$field.visit_ids(visitor);)* }`；配方生成无条件 impl，需要按字段类型选择行为时在配方体内用 `comptime if @implements<$type, Trait>() { ... } else { ... }`（标准 `Clone`/`Drop` 即如此），需要为整个实例增加条件约束时手写 `impl<...> Trait for Type if T: Trait`。
- 配方体内按对应重复层可用 `$field`、`$variant`、`$index`、`$tag`、`$stringify`、`$fresh` 和 `Self`；struct 字段与当前枚举变体字段按声明顺序处理，重复最多两层，字段绑定不能脱离字段层使用。
- 派生只把操作转交给字段协议方法，不会自动递归 `Vec`、`Option`、元组或叶子；通用协议需要显式实现这些类型的处理，标准 `Clone`/`Drop` 则通过 `@implements` 字段检查处理。
- 按访问者能力分派时用 `comptime if @implements<V, Trait<Self>>() { Trait<Self>.method<V>(visitor, self); } else {}` 配合 trait 限定调用；未知字段类型不要加静默忽略的兜底实现。
- trait 默认方法体可用，派生生成的方法可覆盖默认实现；叶子可写空 impl 继承默认方法，但持有资源的类型应显式实现复制和清理。

## 上下文协调与自动解引用

`coerce` 从期望类型出发。函数/方法实参、返回值、`let` 标注、字段和 `Option` 构造都会给出期望类型；表达式先按[上下文解引用转换](../../../docs/grammar/02.type_system.md#上下文解引用转换)逐层解引用 `T&`/`T*`，普通值类型再沿 `Deref<U>` 链继续，直到期望类型。

- `PathBuf` 实现 `Deref`（`Target = Path`），`String` 实现 `Deref`（`Target = str`）。期望 `Path` 时传 `&pathbuf`，期望 `str` 时传 `&string`：写 `NativeDriver.new(&checkout, …)` 而不是 `NativeDriver.new(checkout.as_path(), …)`，写 `f(&name)` 而不是 `f(name.as_str())`。
- 同样的转换适用于 `let path: Path = &checkout`、`Holder(path=&checkout)` 和 `Option<Path>.Some(&checkout)`。
- 值本身不会被自动借用：`PathBuf` 值不能直接当 `Path`（`f(checkout)` 编译报错），必须传 `&pathbuf` 或指针。`&PathBuf` 只解引用到 `Path`，不能继续到 `str`；需要 `str` 时仍写 `path.as_str()`。来源是 `str` 时也仍需 `Path.new(text)`，因为 `str` 没有到 `Path` 的 `Deref`。
- 方法查找沿接收者的 `Deref` 链搜索（[方法调用与 Deref](../../../docs/grammar/05.methods.md#方法调用与-deref)）。写 `config.root.canonicalize()`、`unresolved.parent()`、`directory.join(&name)`，不写 `Path.new(config.root.as_str()).canonicalize()` 或 `unresolved.as_path().parent()`。
- 显式转换只留给没有期望类型的场合：需要把 `Path` 作为独立值保存，或交给无法从上下文确定类型的泛型接口时才写 `as_path()`；实现 `Deref` 本身也要显式转换。不要用 `Path.new(x.as_str())` 重造接收者或实参。
- 格式化插值不参与这些转换：[f-string](../../../docs/grammar/01.lexicon.md#f-string) 的表达式要求节点自身实现 `Format`，`T&`/`T*` 需要显式 `*`：`f"{*value}"`。
- 这些转换只产生视图，不改变所有权和清理责任：`&pathbuf` 仍是借用，资源仍由原所有者释放，遵循[复制与资源清理](#复制与资源清理)。

## 复制与资源清理

编写代码时按下面的规则管理资源。向用户解释代码时，仅在用户询问或操作影响结果时说明具体后果，例如“这次追加可能触发扩容，使之前保存的元素地址失效”。容器、哈希与缓冲 I/O 的接口见[标准库参考](../../../docs/grammar/14.standard_library.md)。

- 赋值、传参和返回都是浅复制，来源仍可使用。`T&` 没有借用检查或生命周期推断。对资源指定一个清理责任方，标明责任转交，并用 `defer` 覆盖提前返回路径。实现 `Drop` 的类型对其资源具有独占所有权，浅复制不得产生两个负责释放同一资源的所有者。`Clone` 和 `Drop` 是显式调用的标准库 trait，作用域结束不会自动清理，`del` 只释放当前分配块。见[赋值与内存管理](../../../docs/grammar/15.assign_semantics.md)。
- `Drop` 只在显式调用 `.drop()` 时执行；`derive(Drop)` 只对实现 `Drop` 的字段调用 `.drop()`，其余字段跳过；`derive(Clone)` 对实现 `Clone` 的字段调用 `clone()`，其余字段浅复制。`Vec`、`HashMap`、`HashSet` 和 `Arena` 的丢弃操作对实现 `Drop` 的元素调用 `drop()`，复制操作对实现 `Clone` 的元素调用 `clone()`，否则浅复制；返回元素的接口不 drop。`Region` 只清理自身存储，不递归清理元素。
- `@panic`、运行时安全错误和 `exit()` 会直接终止进程，跳过 `defer` 和 `rollback`。终止分支里只为回收进程内存而写的 `drop()` 或 `del` 应省略。终止前完成需要保留的输出，例如报告诊断或刷新缓冲区。普通 `return` 和 `?` 的提前返回仍会执行适用的延迟清理。见[控制流](../../../docs/grammar/06.control_flow.md)。
- 参数和字段用 `T&` 表达借用，用 `Option<T&>` 表达可选借用。用 `&value` 取引用，解引用取值仍遵循浅复制语义。字段保存引用或函数返回引用时，在声明上方说明所有者和有效期。普通代码优先用引用、数组和切片，原始指针留给 C ABI、运行时存储和底层容器。
- 浅复制 `String` 或容器会共享底层资源。`str` 借用文本，需要在来源释放后保留文本时用 `String.from(...)` 创建拥有缓冲区的值。需要独立副本时核对具体类型的 `clone()` 深度。`ptr.clone()` 会解引用并克隆指向的值。
- 多步资源获取需要按阶段回退时，用 `rollback` 在每步成功后登记撤销操作，并在全部成功后用 `commit` 提交当前块；失败路径与普通 `defer` 一起逆序清理已登记的操作。`commit` 只作用于当前词法块，内层块的提交不会取消外层登记，普通 `defer` 始终执行。见[控制流](../../../docs/grammar/06.control_flow.md)。
- `Vec`、`HashMap`、`HashSet` 和 `Arena` 持有元素所有权：`clear`、`truncate`、删除、重复键丢弃和销毁按 `T: Drop` 清理元素，`pop`、`remove`、`take`、`insert_or_replace` 等返回元素的接口转交所有权。复制进容器的操作和 `clone()` 对实现 `Clone` 的元素调用 `clone()`，否则浅复制。`Vec` 扩容和哈希表结构修改可能使引用或迭代器失效。需要跨追加保留稳定引用时用 `Arena`，ID、队列和临时缓冲区可用 `Vec`。迭代哈希表时，将结构修改留到迭代结束后。
- 处理 `insert_or_replace` 和 `remove_entry` 返回的旧资源，以及 `get_or_insert_with` 命中时退回的输入键。普通 `insert` 和 `remove` 丢弃的资源也由调用方负责。实现哈希时，`Hash<T>.hash` 通过 `T&` 更新同一个累加器。相等的值应有相同哈希，复合类型用同一组字段判断相等和计算哈希，浮点哈希将正负零归一。
- 替换字段或取出可选值前，用 `Option.take()` 取回旧载荷并显式清理，源字段随之变为空，避免重复清理。
- 函数按值接收并取得所有权后，在普通 `return`、`?` 或拒绝路径清理尚未转交的值，成功路径转交所有权，同一值只清理一次。
- 需要提交缓冲输出并得到写入错误时，显式调用 `flush()`。`BufWriter.drop()` 只释放缓冲区。

## 注释、排版与测试

- 注释说明声明的前置条件、资源归属、有效期或跨模块契约，放在声明上方。行尾注释只作简短的局部说明。用空行组织代码，省略横幅和模板文件头。产品注释和文档描述当前行为，引用稳定的相对路径。仓库内代码注释使用英文。
- 排版以 [yian-fmt](../../../toolchain/fmt/docs/01.formatter.md) 为准。用 `yian-fmt --check FILE.an` 检查具体文件，需写回时用 `yian-fmt -w FILE.an`。工具处理缩进、空白和标点间距；导入分组和长表达式的断行由作者按语义选择。
- 测试文件聚焦一组相关行为，断言消息说明期望的行为。错误路径用 `match` 断言具体类别或消息。用 `defer` 清理夹具；若提前释放本身就是测试步骤，注明要观察的行为。测试源码遵循相同的命名、资源和注释规则，测试数据按被测输入选择语言。

## 局部验证

默认系统已安装完整的 YIAN 工具链，直接使用 PATH 中的原生 `anx` 和 `yianc`。

- **包项目**：在含 `package.anx` 的项目目录执行 `anx check` 检查项目。`bin` 和 `hybrid` 根包需要有效的程序入口。纯库可以独立检查，从各模块中有函数体的非泛型顶层 `pub fn` 出发。`anx build` 为纯库生成库产物，为可运行项目生成可执行文件。`anx run` 构建并运行可运行项目。见 [anx CLI](../../../toolchain/anx/README.md)。
- **独立程序**：使用 `yianc` 编译单个 `.an` 文件；标准库按配置的资源根自动加入。多文件程序使用 `anx build`；手工交接使用 `yianc --unit` 单包描述和 `--link`，依赖产物（含 std）由描述列出。下面的示例从 YIAN 仓库根目录编译并运行一个现有程序。见[编译器 CLI](../../../toolchain/yianc/README.md)。
- `yianc --unit` 的包源码由描述文件的 `modules` 声明，命令行不再附加 `.an` 位置参数（会报 `E601`）；`--link` 同样不接受源码参数。

```bash
yianc --compiler-root . -o access verification/language/basic/array/access.an
./build/access
```

仅需检查独立源码时，使用 `yianc --check --compiler-root . verification/language/basic/array/access.an`。按仓库局部验证规则选择最小用例，核对工具与源码的匹配情况，并说明实际完成了语义检查、编译或运行中的哪些步骤。
