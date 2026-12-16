# yianc 编码规范

本规范适用于原生编译器的实现和测试。通用的命名、类型声明、控制流、资源清理、注释和排版约定见 [YIAN 写作技能](../../.agents/skills/yian-writing/SKILL.md)。架构规则只约束模块职责和模块间依赖，不规定所有权、借用、生命周期、单次使用或释放顺序；资源释放和诊断错误流按本文对应章节执行。

## 模块与公开边界

`yianc/src/` 的目录边界对应编译阶段和依赖方向：

| 目录           | 职责                                                  |
| -------------- | ----------------------------------------------------- |
| `frontend/`    | 源码/单元表、词法、语法、AST（Region 存储与派生遍历）、传播校验与转储 |
| `types/`       | 共享类型模型、结构驻留存储、替换、常量表达式、显示/属性查询与目标尺寸服务接口 |
| `analysis/`    | 权限分类、解析、类型登记与关系、符号、HIR、常量求值、lowering、检查与转储 |
| `codegen/`     | CFG、LLVM lowering、指针安全检查、原生链接与转储      |
| `publish.an` | 编译目标分发、产物写出与库打包 |
| `telemetry/`   | 日志规则与日志写入                             |
| `session.an` | 编译驱动共用的日志、阶段计时、文本驻留与诊断报告             |
| `common/`      | 编译内 ID、源码位置、文本驻留与共享整数值等不依赖分析或 codegen 的基础类型 |
| `diagnostics/` | 共享诊断、诊断模型、渲染和 stderr 输出                |
| `package/`     | 单包/链接描述、库产物校验、包归属与 `SourceInfo` 输入聚合，不依赖 AST 或 HIR |
| `config.an` | 命令行解析、编译器配置与资源根选择 |
| `host.an` | 主机资源定位和原生编译目标 |
| `preprocess/` | 输入预处理阶段驱动（Standalone、单包/链接描述、资源包与源码收集） |

依赖方向从底层到上层：

```text
common → frontend → types → analysis → codegen
host、telemetry、diagnostics 与 package 可被需要它的阶段使用
```

`common` 不依赖 `analysis`，`types` 不依赖 `analysis` 或 `codegen`，`package/` 不依赖 AST/HIR，诊断模型不依赖渲染。
每个阶段的 `driver.an` 是阶段组合根，阶段内部模块不导入它；`main.an` 是唯一组合各阶段驱动的入口。
新增模块先确定它属于哪个阶段；不要为了复用把阶段专属类型放进 `common`。

同一目录按编译阶段和概念分组，例如 `analysis/lowering/` 按表达式类别拆分。导入通常先列 `yianc.*`，再列 `std.*` 和 bootstrap 包，同一文件内保持一致。

编译内 ID 使用带 `Id` 后缀的类型名，如 `UnitId`、`HirId` 和 `BlockId`。普通编译器逻辑使用引用、数组、切片和显式 ID。结构类型驻留后，记录及其缓冲区应与驻留键保持一致。LSP 专用的适配由 LSP 实现。

## 资源释放

在 `yianc` 中，可以存活到 `main` 函数退出的对象由操作系统在进程退出时回收，省去仅用于释放这些对象的 `drop()`、`defer` 或 `del`。刷新输出、写完报告等操作仍须在退出前完成。

## 阶段错误与诊断

阶段错误按变体携带足以生成诊断的位置和消息。阶段错误类型实现 `UserDiagnostic` 和 `Drop`。只有存在实际错误出口时函数才返回 `Result<T, E>`；成功路径只产生正常值或已在内部检查处 panic 的自有函数直接返回 `T`，单位返回值省略标注。缺失项本身有业务含义时保留 `Option` 或 `bool`。

- 错误联合类型按变体转发 `code`、`location`、`message` 和 `drop`，不要复制下层诊断逻辑。
- 用户可见诊断码由 `DiagnosticCode` 统一定义；不要在消息文本里临时发明新的 `E`/`W` 编号。
- warning 通过同步的 `DiagnosticReporter` 立即报告。阶段用户错误沿 `Result` 返回 `main`。`parse_args` 将命令行参数及日志规则错误作为 `CliError` 返回，`main` 渲染诊断并退出。日志规则错误报 `E602`。命令行的环境失败在执行该操作的位置触发 `@panic`，消息包含操作和原因。
- 分析错误保持 `Result<..., AnalysisError>`。`TypeSizeProvider` 的 `size_of`/`align_of` 实现与 `BackendTypes` 的共享布局和表示计算保留 `Result<..., AnalysisError>` 内部契约（`lower`、`map_value`、`validate_fields`、`structure`、`enumeration` 及私有 `try_*` 查询），中端经尺寸服务得到诊断，后端递归布局复用同一实现；供后端直接消费的公开查询在遇到 `Err` 时以原始 `problem.message` 触发 `@panic`。后端不设独立错误类型；LLVM 产物生成与序列化错误继续通过 `LlvmError` 返回。
- 去掉 `Result` 不得删除真实检查、guard、运行时安全分支、资源清理或内部不变量 panic。生成运行时安全检查的代码可直接返回，但其检查和失败码必须保留。
- 不要根据诊断消息文本判断错误类别；需要分类时增加枚举变体或诊断码。

诊断消息使用英文。诊断码和消息属于用户可见契约。无效编译内 ID、未完成或重复完成的类型定义、重复终结指令及缺失或未消费的 guard 等内部不变量在发现处触发 `@panic`。

## 编译器测试

测试位于 `yianc/tests/`，按被测模块分目录：

```text
yianc/tests/unit/lex/           词法与 token
yianc/tests/unit/parse/         语法分析
yianc/tests/unit/lowering/      分析侧降低与传播校验
yianc/tests/unit/analysis/      类型空间
yianc/tests/unit/codegen/       CFG/表示
yianc/tests/unit/constant/      常量求值
yianc/tests/integration/        前端单元表、源码、生命周期和端到端行为
```

可执行测试以 `fn main()` 为入口。预期 stdout 放在 `yianc/tests/output/` 下与用例同名的 `.ans` 文件中；没有期望文件时只要求退出码为 0。测试运行器、用例选择和期望文件处理按仓库指南人工审查。

## 文档同步

修改编译阶段、公开签名或字段、命令行选项、诊断码或资源契约时，同步调用者和 `yianc/docs/` 中的对应章节。编译器文档使用中文，描述原生 `yianc` 的当前行为。
