# YIAN 内存安全形式化

`YianSafety` 是用于建模 YIAN [内存安全机制](../docs/security.md) 的 Lean 4 库。
通过 [YianSafety.lean](YianSafety.lean) 统一导入整个库。所有公开声明都位于 `YianSafety` 命名空间。

| 目录 | 职责 | 模块 |
| --- | --- | --- |
| [Core](YianSafety/Core/) | 定义内存模型，证明每一步操作和有限执行轨迹的安全性 | [Lifetime](YianSafety/Core/Lifetime.lean) → [View](YianSafety/Core/View.lean) → [Semantics](YianSafety/Core/Semantics.lean) → [Invariant](YianSafety/Core/Invariant.lean) → [Safety](YianSafety/Core/Safety.lean) |
| [Stdlib](YianSafety/Stdlib/) | 证明切片、Vec、String 和 Read 的局部契约 | [SliceContracts](YianSafety/Stdlib/SliceContracts.lean)、Vec 拆分模块 [Initialization](YianSafety/Stdlib/Initialization.lean) → [ReadContracts](YianSafety/Stdlib/ReadContracts.lean)，[Vec.Basic](YianSafety/Stdlib/Vec/Basic.lean) → [Vec.Allocation](YianSafety/Stdlib/Vec/Allocation.lean) → [Vec.Operations](YianSafety/Stdlib/Vec/Operations.lean) → [Vec.Bulk](YianSafety/Stdlib/Vec/Bulk.lean) → [Vec.Append](YianSafety/Stdlib/Vec/Append.lean)，[StringContracts](YianSafety/Stdlib/StringContracts.lean)，入口 [VecContracts](YianSafety/Stdlib/VecContracts.lean) |
| [Analysis](YianSafety/Analysis/) | 分析 Live 检查的复用条件和指针元数据的必要性 | [LiveReuse](YianSafety/Analysis/LiveReuse.lean)、[Metadata](YianSafety/Analysis/Metadata.lean) |
| [Authority](YianSafety/Authority/) | 前端包归属、受限预检、声明可见性、FFI 与派生/内部生成权限边界 | [Permission](YianSafety/Authority/Permission.lean)（全部声明为 `private`，在声明文件作用域核查） |

阅读核心证明时可按箭头顺序从 `Lifetime` 开始。`Stdlib` 和 `Analysis` 下的声明均为 `private`，在各自声明文件内用 `#check` 核查；`VecContracts` 保留原入口文件并转发 `Core.Safety` 的公开接口。

Lean 版本由 `proof/lean-toolchain` 固定为 `leanprover/lean4:v4.37.0`。

## 1. 构建与复现

在 `proof/` 目录内使用固定工具链：

```bash
cd proof
lake build YianSafety
```

仓库根目录没有 `lean-toolchain` 时，从根执行 `lake -d proof build YianSafety` 可能被
elan 解析到默认工具链；复现时应先进入 `proof/`，或显式选择 `proof/lean-toolchain`
中的版本。

从库入口检查顶层声明：

```bash
cd proof
lake env lean --stdin <<'EOF'
import YianSafety
#check YianSafety.retired_never_live
#check YianSafety.access_within_origin
#check YianSafety.unique_delete_root
#check YianSafety.memory_safety
#check YianSafety.memory_safety_nonempty
#check YianSafety.step_total
#check YianSafety.stepOK
#check YianSafety.stepOK_fitsOffset32
#check YianSafety.fullPointerToSlice_bounds
#print axioms YianSafety.memory_safety
EOF
```

2026-12-20 使用 Lean 4.37.0 对 `StringContracts` 与 `Vec.Append` 执行单模块构建，并在各声明文件与入口作用域完成局部检查；上述声明检查与公理检查均通过。当前源码的 `lake build YianSafety` 构建通过（39 jobs，无警告）。`Core/View.lean` 与 `Core/Semantics.lean` 中新增的往返与拒绝引理为私有声明，在各自文件作用域核查。

`Stdlib` 和 `Analysis` 的局部检查公理均不含 `sorryAx`、自定义公理或 `native_decide`，只出现 `propext`、
`Classical.choice`、`Quot.sound` 的子集（详见 §8）。`Core` 的 5 个模块共 283 条显式定理
在基线审计中已逐条执行 `#print axioms`。`memory_safety` 依赖
`[propext, Classical.choice, Quot.sound]`。

## 2. 公开定理与核心定义

### 2.1 顶层定理

```lean
import YianSafety
open YianSafety

#check (@YianSafety.retired_never_live :
  {locks locks' : HeapLocks} → {token : HeapToken} →
  release locks token = some locks' →
  {locks'' : HeapLocks} → HeapSteps locks' locks'' →
  ¬heapLive locks'' token)

#check (@YianSafety.access_within_origin :
  {view : View} → {accessOffset byteCount : Nat} →
  view.accessOK accessOffset byteCount →
  Within { start := accessOffset, extent := byteCount } view.origin.userRange)

#check (@YianSafety.unique_delete_root :
  {state : State} → Inv state →
  {view1 view2 : View} →
  pointerAvailable state view1 → pointerAvailable state view2 →
  deleteOK state view1 → deleteOK state view2 →
  view1.token = view2.token →
  view1.identity = view2.identity ∧
    ∃ object, object ∈ state.activeObjects ∧
      object.identity = view1.identity ∧
      object.identity = view2.identity ∧ object.token = view1.token)

#check (@YianSafety.memory_safety :
  {state : State} → Initial state →
  {events : List (Op × Outcome)} → Run state events →
  TraceSafe state events)

#check (@YianSafety.memory_safety_nonempty :
  ∃ events : List (Op × Outcome),
    events ≠ [] ∧ Run initialState events ∧ TraceSafe initialState events)

#check (@YianSafety.step_total :
  (state : State) → (op : Op) →
    StepSucceeds state op ∨ ∃ code, Step state op (.terminated code))
```

`memory_safety` 的结论 `TraceSafe state events` 递归要求：每个前缀保持 `Inv` 与
`SafeOutcome`；成功步在步前状态满足 `SafeEffect` 且后继满足 `Inv`；终止步无效果、无后继
且轨迹结束。`step_total` 与 `step_terminated_of_not_succeeds` 说明 11 类操作不会缺少规则。
`memory_safety_nonempty` 以一次成功的堆分配展示非空安全轨迹。

### 2.2 模块与主要声明

| 模块 | 主要定义与定理 |
| --- | --- |
| `YianSafety.Core.Lifetime` | `Key`、`Slot`、`Token`、`Locks`；`advance`、`issue`、`release`、`live`；`retired_never_live`、`exitFrame_retired_never_live_of_reachable`、`issue_none_of_key_limit`、`acquireFrame_none_of_key_limit` |
| `YianSafety.Core.View` | `ByteRange`、`Within`、`Origin`、`View`、`ViewStep`、`ViewSteps`；`stepOK`、`inBounds`、`sliceToReference`、`fieldReference`；`view_monotone`、`view_steps_monotone`、`access_within_view`、`access_within_origin`、`fieldReference_slice_element`、`sliceToReference_none_of_not_live`、`sliceToReference_succeeds` |
| `YianSafety.Core.Semantics` | `ObjectId`、`Object`、`Cell`、`State`、`Initial`、`Op`、`Effect`、`Outcome`、`Step`、`Reachable`、`StepSucceeds`；`Cell.content : Value` 与共享宽度 `View.storageWidth`/`Value.width`；共享操作检查 `AllocHeapCheck`、`ReadCheck`、`WriteCheck` 等；`pointerAvailable`、`valueAvailable`、`accessOK`、`deleteOK`、`ActiveId`；`initialState`、`initialState_reachable` |
| `YianSafety.Core.Invariant` | 具名结构 `Inv`（17 个字段）、`initial_inv`、`preserve`、`reachable_inv`、`live_iff_active`、`unique_delete_root`、各操作 `*_preserves_inv`、`write_ok_strict_region`、`read_after_write_succeeds`、`pointer_write_read_source`、`stale_view_ops_fail`、`release_after_release_fails`、`e3_alias_release_fails` |
| `YianSafety.Core.Safety` | `SafeEffect`、`SafeOutcome`、`TraceSafe`、`Run`；`safe_effect_of_step`、`step_safe`、`run_traceSafe`、`memory_safety`、`step_total`、`step_terminated_of_not_succeeds`、`memory_safety_nonempty` |

其中 `Inv` 包含对象身份唯一、临时值与存储中指针的来源、类型化存储单元归属与载荷来源、
锁帧/键约束、活动记录与凭据对应、活动区间隔离、历史堆/帧键上界以及非活动堆键严格落后
当前槽键。历史对象表、活动表与快照仅用于证明；运行时可见的 `Step` 检查不查询历史表。

`Stdlib` 拆分模块的主要职责如下（均为私有声明，在声明文件内检查）：

| 模块 | 主要定义与定理 |
| --- | --- |
| `YianSafety.Stdlib.Initialization` | `SlotMemory`、槽位初始化示例、`BufferLayout` 与写入保持 |
| `YianSafety.Stdlib.ReadContracts` | `ReadResult`、`CallbackEvent`、`TraceRuns`、`CallbackRun`、`ReadLoopRuns`、回调边界与两槽例 |
| `YianSafety.Stdlib.Vec.Basic` | `VecState`、`VecInv` 结构、空状态、`writeVecSlot` 单槽写入、`readSlotValue` |
| `YianSafety.Stdlib.Vec.Allocation` | `ResizeResult`、`AllocateResult`、`GrowResult`、`ReserveStep`、`ReleaseResult`、独立源保持 |
| `YianSafety.Stdlib.Vec.Operations` | `PushStep`、`popVec`、`SliceReadable`、`advanceLen`、`SpareResult` |
| `YianSafety.Stdlib.Vec.Bulk` | `SlotMoveSpec`、`SlotCopySpec`、`InsertStep`、`RemoveStep`、`SwapRemoveStep` |
| `YianSafety.Stdlib.Vec.Append` | `appendFrom`、`AppendShape`/`AppendFacts`、`appendFrom_shape`/`appendFrom_spec`、`ExtendSetup`、`extend_from_slice_contract` |
| `YianSafety.Stdlib.StringContracts` | `writeRange`、`WriteRangeShape`/`WriteRangeFacts`、`writeRange_all`/`writeRange_shape`/`writeRange_spec` 与原前提投影、`stringPushStep`、`stringPushLen`、`string_push_composed` |
| `YianSafety.Stdlib.VecContracts` | `callbackSource`/`callbackValues`、首次追加见证、`extend_from_callback_round`；公开转发 `Core.Safety` |

## 3. 假设清单与可信边界

### 3.1 定理前提

- `Initial state` 定义为 `state = initialState`。`initialState` 包含一个零长度静态对象
  `staticObject`，初始临时值和存储为空，初始锁为全部空闲堆槽与未取用的帧栈。
- `Run state events` 由 `Run.nil`、`Run.ok`（携带 `Step state op (.ok state' effect)`）
  和 `Run.terminated`（携带 `Step state op (.terminated code)`）生成。只有 `.ok` 步能继续
  后续事件；`.terminated` 后没有下一个状态也没有用户效果。
- `Step` 构造子显式列出操作前提：
  - `allocHeap`/`allocStack` 要求 `fitsExtent32 origin.requested`、`FreshOrigin state origin`
    以及 `issue`/帧栈凭据规则；
  - `release` 要求 `pointerAvailable state view`、`view.token = .heap token`、
    `deleteOK state view` 与 `release ... = some heap'`；
  - `acquireFrame`/`exitFrame` 要求当前 `frames` 非空且对应帧操作返回指定凭据/弹出项；
  - `copy` 要求 `pointerAvailable state view`；
  - `move`/`derive` 要求 `pointerAvailable` 以及 `moveResult`/`applyDerivation` 成功；
  - `read` 要求 `pointerAvailable`、`accessOK`、存储地址处有单元且宽度等于
    `byteCount`，并显式要求 `0 < byteCount`；
  - `write` 要求 `pointerAvailable`、`valueAvailable`、`value.width = byteCount`、
    `0 < byteCount` 与 `accessOK`。
- `memory_safety` 不要求调用者预先知道 `Inv`、活动表、历史对象表或来源关系；这些由
  `reachable_inv`、`live_iff_active`、`initial_inv` 与 `preserve` 从初态和步进推出。
- 操作数、存储单元与效果在步前状态解释；`SafeEffect` 不读取后态，也不添加额外的运行时
  历史检查。

### 3.2 明确的实现/布局契约

- 固定合法布局与 ABI 宽度：完整指针 24 字节、切片 24 字节、普通引用 16 字节；具体布局与
  `View` 的授权关系由 `View.authorized` 和 `View.accessOK` 表达。完整指针的两个 32 位字段只约束
  偏移与范围位宽（`fullPointerFieldsFit32`）；`offset ≤ extent` 不是存储不变量，而由 `inBounds`
  在访问、引用、字段和切片构造点要求。`initialView` 以偏移 0 和请求范围构造，`moveResult`
  保留 origin/token/extent 与原授权并以 `stepOK` 约束结果偏移。
- 分配器返回的原点满足 `fitsExtent32 origin.requested`，且与所有活动对象满足
  `FreshOrigin`（源不同且请求区间与活动对象请求区间按 `OriginsDisjoint` 隔离）。
- 存储是类型化单元的部分函数；`read` 要求步前已有同宽单元，写入按显式值宽度检查。
  模型不追踪字节级未初始化状态，读取未写入地址由 `Step.read_fail` 终止。
- 指针值整体复制；指针的来源在对象历史中表示，来源身份与活动记录分离。运行时 `live`
  按凭据类别检查且不查询历史表：堆凭据比较槽保存键与凭据键；帧凭据要求
  `token.key.val ≠ 0 ∨ token.depth.val ≠ 0`（凭据字非零）且对应深度槽保存键等于凭据键；
  静态槽比较固定 `staticKey` 与凭据键。
- 证明核为 Lean 4.37.0 标准库；所有定理只使用无公理或 Lean 标准逻辑公理
  `propext`、`Classical.choice`、`Quot.sound` 的子集。

### 3.3 未验证与未建模范围

以下不在原有 5 模块 `memory_safety` 的数学结论内，不能由 `memory_safety` 单独推出；新增的 `SliceContracts`、`LiveReuse`、Vec 拆分模块（`Initialization`、`ReadContracts`、`Vec.Basic`、`Vec.Allocation`、`Vec.Operations`、`Vec.Bulk`、`Vec.Append`、`StringContracts`、入口 `VecContracts`）、`Metadata` 只提供各自文件内的局部模型/契约定理与条件证明，仍不证明原生实现或全标准库安全：

- 原生实现、LLVM/C 位向量语义与机器码等价性；本库与源码的对应为静态核对，未运行或验证
  原生程序。
- 初始指针/布局可信性、分配器地址对齐与物理隔离的实现正确性；库内只能使用上述显式契约
  与 `FreshOrigin` 前提。
- 零大小元素的存取、任意字节重解释、并发、raw 模式、FFI、受限原语、批量复制、检查消除、
  完整源码类型检查与前端类型健全性。
- 运行时初始化状态跟踪（`Vec` 的 `advance_len` 等上层逻辑）、对象比较/求差等未建模操作。

## 4. 覆盖矩阵

### 4.1 操作覆盖

| 操作 | 成功分支 | 终止分支 | 保持/安全结论 |
| --- | --- | --- | --- |
| `allocHeap` | `allocHeap_ok` | `allocHeap_fail` | `allocHeap_preserves_inv`；`SafeEffect`：`fitsExtent32`、`FreshOrigin`、`issue` |
| `allocStack` | `allocStack_ok` | `allocStack_fail` | `allocStack_preserves_inv`；`SafeEffect`：`fitsExtent32`、`FreshOrigin`、帧栈令牌 |
| `release` | `release_ok` | `release_fail` | `release_preserves_inv`；`release_view_active`、`unique_delete_root`；`SafeEffect`：可用根、`deleteOK`、活动堆对象、同凭据别名唯一 |
| `enterFrame` | `enterFrame_ok` | 无（总是成功） | `enterFrame_preserves_inv`；`SafeEffect` 为真，帧操作不改变对象来源 |
| `acquireFrame` | `acquireFrame_ok` | `acquireFrame_fail` | `acquireFrame_preserves_inv`；帧队列与深度/键约束 |
| `exitFrame` | `exitFrame_ok` | `exitFrame_fail` | `exitFrame_preserves_inv`；`exitFrame_old_not_live`/`exitFrame_retired_never_live` |
| `copy` | `copy_ok` | `copy_fail` | `copy_preserves_inv`；`SafeEffect`：`pointerAvailable`；复制不刷新旧键 |
| `move` | `move_ok` | `move_fail` | `move_preserves_inv`；`moveResult_monotone`；来源与 `Within` 保持 |
| `derive` | `derive_ok` | `derive_fail` | `derive_preserves_inv`；`applyDerivation_monotone`；五种派生均有范围保持 |
| `read` | `read_ok` | `read_fail` | `read_preserves_inv`；`StorageTyped`/`CellValid`；正宽度与来源活动；`read_after_write_succeeds` |
| `write` | `write_ok` | `write_fail` | `write_preserves_inv`；`write_stores_cell`、`write_storage_other`、`write_ok_strict_region`；`pointer_write_read_source` |

`Step` 共 21 个构造子：11 个成功分支与 10 个终止分支；`step_total` 对 11 类 `Op` 给出
成功或终止二分，`failed_step_no_effect` 对全部终止分支给出无用户效果与无后继。

### 4.2 视图形态与派生覆盖

| 对象/视图 | 覆盖内容 |
| --- | --- |
| 完整指针 | 24 B；`stepOK` 有符号步进、32 位结果偏移、64 位地址；`fullPointerFieldsFit32` 只约束偏移/范围位宽；`inBounds` 在访问与转换点要求 `offset ≤ extent` 与完整跨度；相反成功步进恢复原偏移，越界保存不能形成引用、字段或空切片 |
| 切片 | 24 B；`fullPointerToSlice`、`subSlice`、`sliceToReference` 的 `sliceViewCheck`；末尾空切片允许但不能转引用 |
| 单元素引用 | 16 B；`fullPointerToReference`、`sliceToReference`、`fieldReference`；访问要求完整元素跨度 |
| 字段引用 | `FieldLayout`、`View.fieldBaseOK`、`fieldReference_slice_element`；基元素步长/对齐/下标/布局一致才可生成 |
| 任意有限派生 | `ViewStep`/`ViewSteps` 与 `view_steps_monotone`、`view_monotone`：来源、凭据和范围逐级保持 |

### 4.3 执行轨迹 E1–E3

下表列出库内可直接查询的局部支撑定理：

| 轨迹 | 库内支撑定理 |
| --- | --- |
| E1 | `stale_view_ops_fail`、`release_then_read_keeps_old_invalid`、`release_then_write_keeps_old_invalid`、`release_keeps_old_copy_available`、`read_after_write_succeeds`、`pointer_write_read_source`；同址同槽复用后旧别名失效，新对象读写成功 |
| E2 | `e2_local_instance`、`e2_end_reference_fails`、`e2_end_empty_slice`、`inBounds_at_extent_nonempty_fails`、`stepOK_fitsOffset32`；地址前提为 `base + 20` 可表示；偏移 16 形成空切片且转引用失败，偏移 20 不可读并可回退到 12 读 4 字节成功 |
| E3 | `unique_delete_root`、`delete_nonroot_fails`、`slice_delete_requires_zero_start`、`release_nonroot_fails`、`release_after_release_fails`、`e3_alias_release_fails`；根部短切片/首元素引用可释放，内部切片与同凭据重复释放终止 |

E1–E3 的完整多步 `Run` 轨迹（包含成功初始化前缀、同址同槽复用及从最近成功前缀重新开始
的失败分支）在验收时通过临时 Lean 输入构造并核验，未作为库内声明提交；库内
`memory_safety_nonempty` 只构造一次成功 `allocHeap` 的非空安全轨迹。

### 4.4 结论级别

本库达到**主目标**级别（统一模型中的整体安全）：统一的 `State`/`Step`/`Run` 模型上给出
V1 时间安全、V2 空间安全、V3 释放安全与 V4 前提闭合的定理链，并由 `memory_safety` 覆盖
所有从合法初态出发的有限执行轨迹；E1–E3 的局部证据在同一模型中展示（完整轨迹实例见
4.3 说明）；操作规则完备且 `memory_safety_nonempty` 给出非空安全轨迹；全库公理审计通过。
冲刺级语言与类型化指令扩展不在本库范围内。

## 5. 已确认差异、修正证据与未决风险

### 5.1 已核对问题与当前证据

| 核对项 | 当前模型与证据 | 影响范围 |
| --- | --- | --- |
| 键/槽/帧耗尽与哨兵 | `Lifetime` 对 `KEY_LIMIT`、`FRAME_LOCK_SLOTS`、帧计数器与哨兵建模；`retired_never_live`、`exitFrame_retired_never_live_of_reachable`、`issue_none_of_key_limit`、`acquireFrame_none_of_key_limit`；安全说明 §4.3、§4.4 等已按有界递增与耗尽终止同步 | V1；键复用与帧退出结论 |
| 失效切片不能转引用 | `sliceToReference` 接收 `Locks` 并检查 `sliceViewCheck`（活性、非空、非零地址、64 位跨度、堆范围）；`sliceToReference_none_of_not_live` 拒绝失效切片，`sliceToReference_succeeds` 给出合法对照 | V2；切片到引用规则 |
| 跨元素字段取址 | `fullPointerFieldsFit32` 只约束完整指针的偏移与范围位宽；`View.fieldBaseOK` 检查完整基元素可访问、切片基步长一致、起点不越过切片、对齐与元素下标；`fieldReference_slice_element` 将字段锁定在所选基元素内 | V2；字段布局与范围保持 |
| 释放根、历史身份与活动记录 | `pointerAvailable` 与 `deleteOK` 只在显式检查下放行；`HeapInactiveKeysStrict`、`ActiveHeapTokensUnique` 与 `unique_delete_root` 推出唯一活动堆根；`release_view_active`、`release_after_release_fails`、`e3_alias_release_fails` 覆盖释放后失效 | V3；释放安全与旧别名 |
| ABI 宽度与零宽存取 | `View.storageWidth` 区分 24/24/16 字节；存储单元与临时值共用 `Value.width` 宽度规则，`ReadCheck`/`WriteCheck` 与 `write_ok`/`read_ok` 要求宽度匹配且 `0 < byteCount`；`pointer_write_wrong_width_fails`、`reference_write_wrong_width_fails`、`zero_width_read_fails`、`zero_width_write_fails`、`write_ok_strict_region` | V4；类型化读写、E1 与末尾空视图 |
| 可达前提与效果安全 | `initial_inv`、`preserve`、`reachable_inv`、`live_iff_active`、`InactiveNotLive` 闭合前态活动性与来源；`step_total`、`memory_safety_nonempty`、`memory_safety` 闭合覆盖与非空性 | V4–V5；最终整体定理 |

### 5.2 未决风险与对外主张边界

- **实现对应风险**：库内对锁表、键、视图、地址检查和存储的建模来自对
  `yianc/src/codegen/...` 与 `runtime/...` 的静态源码核对；未证明原生实现、LLVM 位运算
  或机器码与模型的等价性，也未执行原生语义测试。
- **契约风险**：`FreshOrigin` 只表达活动请求区间隔离；分配器的物理对齐、容量、
  元数据布局与初始指针合法性仍由实现/布局契约承担。
- **范围风险**：本库结论之外包括零大小元素的存取、并发、raw/FFI/受限原语、批量复制、
  检查消除、任意字节重解释和完整语言类型健全性；E1–E3 的完整轨迹为临时模型实例（见
  4.3），原生程序中的相同路径需另行验证。
- **论文主张**：本库支持论文 Methodology 的来源范围保持、单步与任意派生单调性、唯一
  释放根以及不变量保持（对应 B1–B5、C1、A1、D1）在所建模操作上的形式化版本；不声称
  未建模的比较/指针差等规则、未建模语言构造或原生实现安全。堆空闲槽保留递增后的键而非
  全局哨兵；键/槽/帧耗尽以明确终止表示，不回绕。

## 6. 源码操作、调用范围与证明对照

下表按当前源码路径列出操作、检查顺序与失败码、调用范围/权限、对应声明、前提与保证方以及未覆盖条件。`Stdlib` 和 `Analysis` 下的声明均为 `private`。Vec 证明已按职责拆分到 `Initialization`、`ReadContracts`、`Vec.Basic`、`Vec.Allocation`、`Vec.Operations`、`Vec.Bulk`、`Vec.Append`、`StringContracts` 与入口 `VecContracts`；表中的声明应在声明所在文件内用 `#check` 核查。旧版 `VecContracts` 中的合并结论以下按当前名称标注。

| 操作 / 入口 | 源码路径与检查 | 调用范围与权限 | 本地证明 | 前提与保证方 | 未验证 / 边界 |
| --- | --- | --- | --- | --- | --- |
| `s[lo..hi]`（`Index<Range<u64>>` 库路径） | `lib/src/core/slice.an:241-250`：先 `start > end ∨ end > len`→`S001`；`self.ptr()` 的 `SliceGetPtr`→`R001`；指针加偏移→`S004`；`@slice_from_parts`→`R001` 后 `S004`。**实际直接切片范围语法**在 `yianc/src/analysis/lowering/pointers.an:130-145` 对 `Slice`+u64 范围直接返回 `Builtin(SliceRange)`，明确跳过 `Index`；该库 `impl` 只在绕过该直降的 trait 分派/间接泛型调用中才可能被选中（当前仓库未检索到这类生产触发点） | `impl<T> Index<Range<u64>> for T[]` 公开；`@slice_from_parts` 属受限原语，只有清单 `allow_restricted = true` 的包（`lib/package.anx` 的 `std`）得到 `E501` 资格；普通包源码调用受限原语报 `E501`，与包内可见性分开 | `SliceContracts.sliceRangeShape_ok`、`sliceRangeShape_s001_first`、`sliceRangeShape_r001_parent`、`sliceRangeShape_failure_is_typed`、`sliceRangeShape_iff_subSlice`、`sliceGetPtr_succeeds`、`sliceFromPartsChecked_result`、`sliceFromPartsChecked_succeeds`、`sliceFromPartsChecked_r001_fails`、`sliceFromPartsChecked_s004_fails` | 父 `View.slice` 的 `authorized` 提供来源与范围；`SliceGetPtr` 的 `R001` 上界 `length ≤ FAT_MAX_EXTENT_BYTES / stride`；地址端点 `addressFits64`；编译器/运行时检查为实现契约。对照 `subSlice` 的共同输入域为父长度满足上界；示例 `sample_rebuild3`/`sample_rebuild4_fails_s004`、`max_extent_plus_one_r001_before_s004`、`wrap_s004_after_r001_passes` | 未证明全部 lowering 分派、raw 指针模式、ZST、FFI 与原生运行；直接切片语法不由该 `impl` 触发，不能把 `SliceRange` 内建路径的结论混入此实现的触发点 |

| `s[lo..hi]`（编译器 `SliceRange` 内建） | **实际触发点**：`lib/src/core/path.an:29,40,50,73,79,88`、`lib/src/core/str.an:592`、`tests/safety/fat_range_reverse_slice.an:5`、`tests/safety/del_range_slice.an` 等 `Slice`（或 `str` 内层字节切片）范围表达式；`yianc/src/analysis/lowering/pointers.an:130-145` 生成 `Builtin(SliceRange)`；`cfg/passes/activation.an:286`、`yianc/src/codegen/llvm/builtins.an:103-136` 执行 `S001` 顺序/上界、64 位字节端点 `checked_byte_extent(..., 0xFFFFFFFFFFFFFFFF, "S001")`、基址回绕 `S001`，`make_view` 继承同一锁字 | 由编译器从切片范围访问生成；普通切片范围访问走该路径；构造处不查 live | `SliceContracts.builtinSliceRange_checks`、`builtinSliceRange_iff_subSlice`、`builtinSliceRange_view`、`derived_slice_first_live_check`、`derived_slice_read_needs_live` | 父 slice `authorized`；失败路径均 `S001`；成功形状与 `subSlice` 相同（`start+lo*stride`、长度 `hi-lo`）并保留 origin/token；内建本身不查 live 且保留同一锁字；直接下标访问 `s[i]` 走 `analysis/lowering/pointers.an:134` 的 `SliceAccess` 分支，`codegen/lowering/expression.an:276-279` 生成对地址的 `Read`，地址 lowering（`:359-370`）生成 `SliceGetPtr`（继承锁字；`activation.an:287-293`/`llvm/builtins.an:137-149` 的 `R001` ByteExtent）、`SliceGetLen`、`IndexAddress`（`activation.an:329-336` 的 ByteExtent/IndexOffset）；`cfg/passes/checks.an:77-79` 在 `IndexAddress` 基址上插入首个 `SafetyCheck.Live`，`llvm/pointer/checks.an:9` 经 `check_live` 以 `S002` 检查；`Read` 地址（`checks.an:55-57`）再有 Live/AccessBounds。模型 `derived_slice_read_needs_live` 对任意 `state.locks=locks` 证明无 live 时不存在成功 `Step.read_ok`/`write_ok` | 内建本身不做 live 检查；`sliceToReference` 是另一处早期 `sliceViewCheck` 检查；未证明 JIT/LLVM 实现与模型等价；`str` 自身 `Index<Range>` 路径（`str.an:579-592`）先检查边界/字符边界再调用 `bytes[range]` 触发本内建 |

| `View.subSlice`（派生切片模型） | `proof/YianSafety/Core/View.lean` 的 `subSlice`/`subSlice_within_parent`/`sliceToReference`；对应上述真实切片范围与 `str` 路径 | 纯视图派生；`subSlice` 不接收 `Locks`，不能成为活性证据；`sliceToReference` 检查 `sliceViewCheck`（含 `live`）；模型侧 `subSlice` 不检查 live，真实 `s[i]` 直接下标读通过 `SliceAccess` 的 `SliceGetPtr`/`IndexAddress`/`Read` 路径在 `cfg/passes/checks.an` 插入 `Live`（见上行），不是标准库 `Index<Range>`/`Index<u64>` 调用；`*p` 解引用由 `Step.read_ok`/`Step.write_ok` 的 `accessOK` 要求 live | `subSlice_result`、`subSlice_succeeds_of_range`、`subSlice_not_live`、`SliceContracts.derived_slice_first_live_check`、`derived_slice_read_needs_live`、`sample_3_3_empty_not_reference` | 父视图 `Within ... userRange`、子区间 `lo≤hi≤length`、地址 `origin.base+start+hi*stride` 可表示；`derived_slice_read_needs_live` 对任意 `state.locks = locks` 证明 token 不 live 时不存在成功 `read`/`write` Step | 空尾合法但不等于可解引用；失效凭据派生后 token 不变，`live` 仍为假，不能恢复；模型未证明完整编译器下所有下标 lowering |

| `SliceGetPtr`（`self.ptr()`） | `lib/src/core/slice.an:16-25` 经 lowering `builtins.an:137-147`：先把 `length * stride` 按 `R001` 检查，再生成零偏移完整指针，`extent=length*stride` | 仅编译器/库内部 lowering 的 `@slice_get_ptr`；受限原语资格沿用包权限 | `SliceContracts.sliceGetLen_on_slice`、`sliceGetPtr_succeeds`、`sliceGetPtr_r001_fails`、`sampleSlice3_get_ptr` | `View.slice` 的 `authorized` 保证字节范围；`R001` 保证 32 位 extent 上界；结果字段 `offset=0` | `SliceGetPtr` 自身不做 64 位地址回绕检查，地址由后续指针算术/访问检查 |
| `@slice_from_parts(ptr,len)` | `yianc/src/analysis/lowering/builtins.an:242-249`、`yianc/src/codegen/llvm/builtins.an:86-100`、`cfg/passes/activation.an:279-284`：先 `ByteExtent` `R001`，后 `ViewParts` 校验 span 与 64 位地址 `S004` | `@` 受限内建；`std`/`allow_restricted=true` 包可调用；普通单文件包报 `E501` | `SliceContracts.sliceFromPartsChecked_result`、`sliceFromPartsChecked_succeeds`、`sliceFromPartsChecked_r001_fails`、`sliceFromPartsChecked_s004_fails` | 完整指针的来源/范围由 `View`/`FatPtr.authorized` 提供；`R001` 先于 `S004`；成功结果带新 slice 授权 | 零大小/原始指针模式未建模；直接调用缺父指针范围时仍须完成全部检查 |
| `*p`、第二次读取 / Live 复用 | `yianc/src/codegen/cfg/passes/eliminate.an` 的 `word_of`、`word_inner`、`reaching_loads`、`stable_locals`、`intersect`/`merge_states`、`simulate_block`、`apply_effects`、`apply_block_decisions`；`docs/security.md §12.10`；读写锁保持 `YianSafety/Core/Invariant.lean:read_live_iff`、`write_live_iff` | `Live` 检查由每个胖指针解引用生成；`AccessBounds`、索引、视图、非空、拷贝及 raw 模式检查不参与 live 复用 | `LiveReuse.read_skip_equiv_of_live`、`read_second_same_credential_ok`、`read_retained_fails_without_live`、`read_spatial_failure_survives`、`rwSeq_preserves_live`、`rwSeq_live_of_live`、`rwSeq_factSound`、`retain_fact_sound`、`diamond_joined_fact_sound`、`exit_frame_kills_credential`、`scope_exit_removes_witness`、`first_check_failure_is_retained` | 保留检查与同一 word 凭据；直线读写经 `Step.read_ok`/`Step.write_ok` 保持锁表与 `FactSound`（由 `rwSeq_factSound` 推导），分支使用点活性由入口保留表和两条 `RWSeq` 状态转移推出而非假定分支 `FactSound`；实际 `exitFrame` 由 `exit_frame_kills_credential` 对应失效帧；空间/宽度检查独立保留；`same_address_reload_differs` 证明地址相同不能替代凭据相等 | 循环外提、全 CFG 固定点、迭代上限、词值/stable/loads 实现、LLVM 生成均未纳入；共享帧凭据不等于共享边界；已知调用摘要需单独信任；源码 `intersect` 跳过 `None` 前驱状态（L-01）；`ScopeExit` 只删除对应 frame word，模型未宣称其他仍引用该 frame token 的 word 自动失效 |

| 分支汇合与事实失效 | `eliminate.an:139-232`（intersect/merge）、`413-430`（operation_kills/apply_effects）、`689-761`（simulate_block）；`docs/security.md §12.10` | CFG 优化通道，仅在安全准备完成后运行；不删除非 live 检查 | `LiveReuse.joinTwo_has_same_witness`、`joinTwo_drops_single_witness`、`joinTwo_drops_different_witness`、`join_sound`、`diamond_joined_fact_sound`、`apply_scope_exit_sound`（无额外 frame 无见证前提）、`apply_delete_clears`、`apply_realloc_clears`、`apply_unknown_call_clears`、`apply_dynamic_call_clears`、`apply_scope_exit_removes_frame`、`invalidation_transitions`、`decide_omitted_has_sound_witness` | 相同 `CheckLocation` 见证必须在每个前驱成立；`Delete`/`Realloc`/未知调用/动态调用清空表；`ScopeExit` 只移除对应 `WordKey.Frame(scope)`，有见证的帧也同样移除并由 `apply_scope_exit_sound` 保持其余事实 sound；`exitFrame` 实参由 `exitFrame_old_not_live` 杀死；已知调用摘要可靠性是独立前提 | 模型未包含 `Invoke` 全部分支、循环、调用图不动点；源 `intersect` 对无状态前驱的处理与模型条件不同（L-01）；来源证明仍不作为运行时免费数据；`apply_scope_exit_sound` 固定 `resolve` 与 `locks`，仅证明移除对应 frame word 后事实 sound，未证明 `exitFrame` 改变锁表后其余别名或其他 word 仍有效（需对每个锁表转移单独用 `rwSeq_factSound`/重新检查） |

| `v.push(x)` | `lib/src/core/vec.an:61-65`、`358-373`（`prepare_slot`/`double`）；`@sizeof<T>` 决定 stride；`prepare_slot` 在 `len==cap` 时 `resize` 并检查容量字节上界 `R001` | `pub fn`；`Vec` 公开 API；元素 `T` 任意（模型要求正步长、布局前提） | `Vec.Operations.PushStep`（inPlace/grown）、`push_step_preserves_inv`、`push_slot_preserves_inv`、`push_step_len`、`push_then_pop_lengths`、`push_two_then_pop_three`；`Vec.Allocation.AllocateResult`、`ResizeResult`、`GrowResult`、`ReserveStep`、`reserve_step_inv`、`reserve_no_growth_unchanged`、`no_growth_reserve_is_identity`、`reserve_step_storage_outside`、`reserve_step_preserves_independent_source`、`reserve_step_preserves_independent_source_cell`、`resize_result_preserves_independent_source`、`resize_result_preserves_independent_source_cell`、`ReleaseResult`、`releaseSequence`、`release_old_token_retired`、`release_old_alias_fails`、`allocate_result_inv`、`resize_result_inv`、`grow_result_preserves_outside`、`grow_result_prefix`、`capacity_change_preserves_prefix`；`VecContracts` 入口：`firstAppendAllocate`、`firstAppendReserveStep`、`first_append_with_independent_buffer` | 首分配与替换分配分开：`AllocateResult` 从 cap=0 dangling 经 `issue` 得新堆 token，不要求全局 storage 为空；`ResizeResult` 要求 `newTokenNe : new.token ≠ old.token`、实际 `issue`/`release` 序列、`resize_new_token_live`、`resize_old_token_retired`、`oldCellsCleared` 仅对 `i < old.mem.cap` 的旧分配槽清除、旧前缀 cell 内容相等（`prefixValues`）；`AllocateResult`/`ResizeResult` 的 `preservesOutside` 约束旧/新分配槽地址之外的 storage 不变；`resize_old_alias_fails` 返回旧 `storage=none ∧ ¬live new.locks old.token`；`ReserveStep` 将无需扩容/扩容建成操作转移，`no_growth_reserve_is_identity` 由转移证明状态/storage/token/可读性不变；`reserve_step_preserves_independent_source(_cell)` 与 `resize_result_preserves_independent_source(_cell)` 证明在共享存储且源与新旧分配均不相交时，reserve 前可读的源槽在操作后仍存有同一单元（含已有容量扩容）。该结论不涵盖任意指针的活性；`firstAppendAllocate`/`firstAppendReserveStep`/`first_append_with_independent_buffer` 给出共享存储具体例：空 Vec（cap=0/len=0）与地址 0 已写一字节的独立缓冲，首次 `issue` 分配、reserve 1 后保留源单元并追加长度 1、内容为该字节；`ReleaseResult` 含实际 `release` 锁转移，`release_old_alias_fails` 证明旧别名存储清除且旧 token 不 live；`push` 调用前 `VecInv`、容量/宽度/来源；`ResizeResult` 的 `allocationSequence` 对应 `reallocate_fat` 先新分配再复制再释放旧对象 | 未证明实际 allocator 函数与新 state 的具体生成（`ResizeResult`/`AllocateResult` 仍是关系契约，其 `preservesOutside`/`oldCellsCleared` 为契约字段；`allocationSequence` 以现有 `issue`/`release` 方程约束，未从 ribs 全部失败路径建模 R002/池耗尽）；对齐/填充字节、ZST/stride 0、析构/移动语义未验证 |

| `v.as_slice()` | `vec.an:56-58`：`@slice_from_parts(self.ptr(), self.raw_vec.len)`；`vec.ptr()` 处理 ZST/非 ZST | `pub fn`；普通切片类型 `T[]`；调用者之后访问切片受切片/引用检查约束 | `Vec.Operations.as_slice_view_exists`、`Vec.Operations.SliceReadable`、`Vec.Operations.pop_keeps_old_slice_readable`、`Vec.Operations.pop_old_last_still_readable`、`SliceContracts.derived_slice_read_needs_live` | `VecInv` 给出 layout/来源和 `len≤cap`；`View.slice origin token stride 0 len auth` 的授权范围由 `origin.requested = cap*stride` 推出；首次实际读取的 live 检查由 `derived_slice_read_needs_live`/`Step.read_ok` 所需 `accessOK` 承担 | 只证明构造形状与来源，未证明后续所有切片访问路径与 ZST；与 T002/T003 的 `SliceRange`/`subSlice` 对应是模型条件结论 |

| `v.spare(n)`、`v.advance_len(n)`（包内写/公布） | `vec.an:181-192`；唯一生产调用 `lib/src/core/string.an:87,103`（`String.push`）；拒绝夹具 `tests/basic/std/core/vec/{spare_denied,advance_len_denied}.err.an`，期望 `tests/output/basic/std/core/vec/*.ans` 报 `E399 method ... only visible within its defining package` | `pub(package)`：仅 `std` 包内模块可调用；`lib/package.anx` 声明 `allow_restricted=true` 与 `ffi=true`；包外直接调用编译失败 `E399`，作用域/权限不能证明初始化 | `Vec.Allocation.ReserveStep`、`Vec.Allocation.reserve_step_inv`、`Vec.Allocation.reserve_step_prefix`、`Vec.Operations.spare_result_of_reserve`、`Vec.Operations.SpareResult`、`Vec.Operations.advanceLen_preserves_inv`、`Vec.Operations.advanceLen_inv_implies_capacity`、`Vec.Operations.advance_without_write_breaks_inv`、`Vec.StringContracts.writeRange_spec`（`.shape`/`.inv`/`.readable`）、`writeRange_objects`、`writeRange_cap`、`writeRange_stride_owner`、`writeRange_written`、`writeRange_len`、`writeRange_base`、`writeRange_slotAddr`、`writeRange_storage_at`（原前提投影）、`writeRange_preserves_inv`、`writeRange_readable`、`Vec.StringContracts.string_push_from_code`、`Vec.StringContracts.string_push_composed` | `SpareResult` 由 `ReserveStep` 构造（`spare_result_of_reserve`），`pointerAddr = after.mem.slotAddr after.len`，token/owner 均取自 reserve 后状态；无需扩容由 `ReserveStep.noGrowth`/`no_growth_reserve_is_identity` 证明状态、storage、token 与旧可读性不变，扩容走 `GrowResult`；写满 `[old_len, old_len+n)` 后 `advance_len` 只增加长度，`string_push_from_code` 由 `stringPushLen code` 推出 1–4 分支并用 `string_push_spec` 完成写入/公布组合；`writeRange_storage_at` 定位写入地址 | 实际 reserve/allocator 函数未从源码构造（`ReserveStep` 是转移契约）；`writeRange` owner/值来源由模型前提给出 |

| `String.push(c)` | `lib/src/core/string.an:73-104`：按 `code` 选择 `n=1..4`，`spare(n)` 一次预留，分支写入 `p[0..n-1]`，最后 `advance_len(n)` | `pub fn`；`String` 持有 `Vec<u8>`；调用者只看到 `str` 不变量 | `Vec.StringContracts.stringPushLen`、`string_push_code_range`、`string_push_spec`、`string_push_from_code`、`string_push_composed`、`string_push_n_branch`、`writeRange_spec`；`Vec.Allocation.ReserveStep`；`Vec.Operations.spare_result_of_reserve`、`advanceLen_preserves_inv`、`advance_without_write_breaks_inv` | `string_push_composed` 从 `VecInv before` 与 `ReserveStep before reserved (stringPushLen code)` 出发，经 `spare_result_of_reserve` 导出 `SpareResult`/返回指针（`sp.pointerAddr = reserved.mem.slotAddr reserved.len`、token/owner 对应 reserve 后状态），不从调用点直接假设容量或 `VecInv reserved`；`stringPushLen` 从 code 分支推出 1≤n≤4；分支写入 `writeRange` 实际连续写入并置 written，`writeRange_storage_at` 证明写入单元格位于 `sp.pointerAddr + j * reserved.mem.stride` 且内容为 `bytes j`；最后 `advanceLen`；`VecInv`、容量 `len+n≤cap`、字节宽度 1 与 `ValueSourced` 先于公布；先写后 `advance_len` | 未证明 UTF-8 编码正确性、写入字节的数值编码、实际 `reserve`/分配器函数行为；`ReserveStep` 是模型转移契约；分支重排/其他写入缺失时不能套用 |

| `v.pop()` | `vec.an:91-99`：`len==0` 返回 None；否则先 `len -= 1`，再从旧末项读取 `*end` | `pub fn` | `Vec.Operations.pop_nonempty_result`（本行以下 pop 结论均在 `Vec.Operations`）、`pop_empty_none`、`pop_two_reaches_empty`、`pop_empty_is_none`、`pop_keeps_old_slice_readable`、`pop_old_last_still_readable`、`pop_after_last_empty_none` | `VecInv`、`len>0`：新长度前缀仍初始化；旧末项在物理存储中仍可按初始化事实读取；`popVec` 长度公布与读取顺序体现在 `popVec` 更新长度后读索引 | 未建模元素 Drop/析构；`Value` 仅宽度/视图来源；旧切片读取依赖底层分配未释放/未重分配，不是独立有效证明 |
| `v.extend_from_slice(slice)` | `vec.an:135-151`：注释要求源不指向目标（`reserve` 可能移动），`count==0` 返回；`reserve(count)`；逐元素 `Clone` 或按位复制后 `push` | `pub fn`；元素 `T` 可 `Clone` 或按位复制；切片来源由调用者提供 | `Vec.Append.ExtendSetup`、`extend_spec_requires_independent_source`、`overlapping_source_cannot_use_extend_spec`、`overlapping_old_target_cannot_use_extend_spec`、`appendFrom`、`appendFrom_step_some`、`appendFrom_shape`、`appendFrom_spec`、`appendFrom_old_prefix`、`extend_from_slice_result_inv`、`extend_from_slice_contract`、`extend_spec_zero_count_keeps_length`、`extend_spec_new_values_sourced`（均在 `Vec.Append`）；`ReadContracts.ReadLoopRuns`、`readLoopRuns_round_facts`、`readLoopRuns_appended_from_round`、`readLoopRuns_bufferLayout`、`readLoopRuns_cap_same`、`readLoopRuns_rounds_bufferLayout`；`VecContracts` 入口：`callbackSource`、`callbackSource_inv`、`callbackSource_readSlotValue`、`callbackSource_value_width`、`cellContentAt`、`callbackValues`、`extend_from_callback_round`、`first_append_with_independent_buffer`；`Vec.Allocation.reserve_step_preserves_independent_source_cell` | `ExtendSetup` 只列输入：目标/源/预留后状态 `VecInv`、`count≤source.len`、`reserved.len=target.len`、容量、源与预留后及目标旧区域均不相交（`sourceDisjoint`/`sourceDisjointOld`）、`oldPrefixReserved`、`sourceValues`、`sourceWidth`、`sourceSourced`；`appendFrom` 递归读取源内容并逐槽 `writeVecSlot` 写入、最后更新 len；由引理推导结果 `VecInv`、长度、旧前缀内容保持、新槽内容等于源 cell 内容、目标范围外 storage 保持。`extend_from_callback_round` 增加共享存储前提 `hsharedStorage : target.mem.state.storage = r.after.state.storage`，从 `CallbackRun.after` + `thisCallFresh` + `BufferLayout` 构造 `callbackSource`/`callbackValues`，验证 `VecInv source`、源槽值/宽度/来源，接入 `ReserveStep` 并调用 `extend_from_slice_contract`，得出每个追加 cell 的内容等于该回调 trace 的 `lastWriteValue` 且索引在本轮 `wrote`，同时证明 `reserved` 与最终 `result` 在 `r.after.slotAddr j` 保留源单元存储；`first_append_with_independent_buffer` 给出空 Vec、独立缓冲一字节与首次追加 1 的具体例；`ReadLoopRuns` 的有限多轮组合保持 buffer layout/cap，逐轮追加取自该轮写入 | 实际 `reserve` 移动、Clone 回调与 allocator 行为未从真实 `Vec` 字节指针构造；`extend_from_callback_round` 的 `hscalar` 前提要求回调新增字节是标量 u8 值；元素析构、零大小元素、padding、FFI 未验证；源引用旧目标的别名由 `sourceDisjointOld` 排除；共享关系仅为 storage 投影相等，不证明完整原生状态/锁表等价 |

| `v.swap_remove/insert/remove` 及批量搬移 | `vec.an:103-129`、`310-317`（`move_bytes`/`@ffi_parts`/`memmove`）、`404-422`（`shift_tail`/`swap_remove`） | `pub fn`；`@memcpy` 非重叠要求由调用者保证；`memmove` 是 C `memmove` 外部契约；零字节提前返回 | `Vec.Bulk.SlotMoveSpec`（含 base/owner/len/stride frame；本行余下声明均在 `Vec.Bulk`）、`SlotCopySpec`、`copy_spec_is_move`、`nonzero_overlap_not_copy_spec`、`zero_count_no_destination_change`、`move_dest_snapshot`、`move_frame_outside_dest`、`InsertStep`、`insert_step_len`、`insert_step_value`、`insert_step_prefix`、`insert_step_tail`、`insert_oob_is_s001`、`insert_middle_three`、`insert_tail_zero_move`、`RemoveStep`、`remove_step_len`、`remove_step_returned`、`remove_step_tail`、`remove_oob_is_s001`、`remove_tail_zero_move`、`remove_head_shifts_three`、`SwapRemoveStep`、`swap_remove_step_len`、`swap_remove_step_copy_dest`、`swap_remove_step_outside_untouched`、`swap_remove_head_three`、`swap_remove_last_three` | 外部 `SlotMoveSpec` 只给 move 的 frame 契约；`InsertStep` 要求 `tailMove`、`shiftedLen`、容量、值宽度/来源并由 `insertWritten shifted index value` 实际写入和 len 更新，`insert_step_prefix/value/tail` 从 move frame+写入推出；`RemoveStep` 由 `tailMove`、读旧值、长度更新构造，`remove_step_tail/returned` 推出；`SwapRemoveStep` 分 last/copy，copy 用 last cell 实际 `writeVecSlot` 到 index 后 len-1；长度 3 的首项/末项 `swap_remove`、中间 `insert`、从头 `remove`、尾零移动、越界 `S001` 先于移动均有定理；`@memcpy` 非重叠/零字节与 C `memmove` 外部契约保留 | 未证明具体函数实现满足 `SlotMoveSpec`（关系作为 C/库契约模型）；部分元素、填充字节、任意位模式、析构回调、`memcpy` 重叠调用责任、ZST/stride0、实际 libc 行为未验证；overlap 时非重叠 `memcpy` 契约只拒绝、不做动态拒绝承诺 |

| `str.from_slice_unchecked` / `str.from_slice` | `lib/src/core/str.an:10-24`、`lib/src/core/string.an:43`、`lib/src/core/io.an:138`、`anx/src/driver/*`、`anx/src/package/*` 等调用；`from_slice` 先 `is_valid_utf8` 再 `@str_from_parts`；unchecked 直接构造 | `pub static fn`；任何模块可调用；`from_slice_unchecked` 的 UTF-8 与可读字节责任归调用者；`from_slice` 的 `None` 表示验证失败；`str` 切片路径上的 `@slice_get_ptr`/`@slice_get_len` 只读取当前视图 | 没有专用 Lean UTF-8 定理；其字节切片输入可复用 `SliceContracts`/`Vec.Operations` 的切片可读性/来源模型（`derived_slice_first_live_check`、`SliceReadable`） | 调用者保证 `from_slice_unchecked` 的字节是有效 UTF-8 且输入切片可读；`from_slice` 依赖 `is_valid_utf8` 算法正确性；返回 `str` 的后续读取依赖切片/引用检查 | UTF-8 验证与编码算法未证明；静态检索到的调用者包括 `lib/src/core/{path,string,str,io,fmt}.an`、`lib/src/num/{u64,format/fixed}.an`、`yianc/src/frontend/lexer.an`、`anx/src/driver/*`、`fmt/src/*`、`lsp/src/*`、`bootstrap/*` 和 多个 bench 测试；未逐一证明全部调用者满足 UTF-8/范围前提 |
| `std.ffi.memory.copy_from` / `copy_to` | `lib/src/ffi/memory.an:5-15`：`@ffi_parts(destination/source)` 取得 `(pointer,length)`；`count > length` 报 `S001`；`count != 0` 才调用 C `memcpy`；`bootstrap/ffi/src/bytes.an:12,30` 实际调用；`tests/package/ffi_scalar/src/main.an:32-39` 覆盖零/非零与空指针 | `pub(ffi) ffi fn`：只有 `ffi=true` 包内的获准 FFI 代码可调用（`docs/grammar/17.ffi.md`）；普通 YIAN 代码不可直接命名；`std` 有 `ffi=true`；导入 FFI 包不传播权限 | 静态审查；模式部分由 `SliceContracts` 的 `@ffi_parts`/切片范围规则对应；未新增专门 Lean 函数模型 | YIAN 侧保证：`@ffi_parts` 只从 `u8[]` 视图取地址/长度；`count≤length` 的 `S001` 检查；零 `count` 不调用 C。仍需调用者/C 绑定保证：非零时 C 指针至少有 `count` 可读字节、`cptr` 不越界、`destination` 与 `source` 非重叠（`memcpy` 契约）、目标可写且长度 `count`；`@ffi_parts` 不做 C 指针解引用/有效性检查 | 未证明 C `memcpy` 调用责任、C 侧内存布局/对齐、C 指针来源生命周期、外部绑定是否满足条件；未新增原生探针或运行 FFI 测试；该接口是 FFI 契约缺口，不宣称任意调用安全 |
| `Read.read_to_bytes` 默认实现 | `lib/src/core/io.an:110-134`：`buffer: u8[4096]`、`@assume_init(buffer)`；循环 `self.read(buffer.as_slice())`；`Ok(0)` 结束；错误 `output.drop()` 后传播；正常分支 `output.extend_from_slice(buffer[0..count])`；`read_fd` 在 `io.an:98-107`；File/Stdin/BufReader/PipeReader 实现见 `io.an:226,297,342`、`process.an:341`，测试夹具 `tests/basic/std/core/io/streams.an:5` | trait 默认方法对所有 `Read` 实现者可用；`Read` trait 公开，包外可写实现；`File`/`Stdin`/`BufReader`/`PipeReader` 的 `read` 是包内或公开实现；调用点 `fs.an:195,203`、`io.an:136,226`、`io.an:297,342`、测试夹具 | `ReadContracts.CallbackRun.trace`、`CallbackEvent`、`TraceRuns`、`CallbackValid.runs`（回调模型与下表 callback 结论均在 `ReadContracts`）、`read_before_write_rejected`、`write_then_read_executes`、`read_then_write_same_sets`、`callback_append_from_readability`、`callback_fresh_from_writes`、`callback_4096_fresh`、`callback_read_requires`、`callback_effect_survives_error`（输出队列保留/清除语义）、`over_capacity_step_keeps_callback_effects`、`count_alone_not_readable`、`count_alone_not_fresh`、`Initialization.markAssumeInit_no_write`、`lastWriteValue`、`wroteIn_of_lastWriteValue`、`lastWriteValue_some_of_wroteIn`、`traceRuns_storage_lastWrite`、`ReadLoopRuns`、`readLoopRuns_round_facts`、`readLoopRuns_appended_from_round`、`readLoopRuns_bufferLayout`、`readLoopRuns_cap_same`、`readLoopRuns_rounds_bufferLayout`、`extend_from_callback_round`（`VecContracts` 入口；`first_append_with_independent_buffer` 同） | 模型用有序 `trace` 执行：`read i` 要求当时 `readable i`，`write i v` 要求容量/宽度/source 并实际更新存储；因此 `先读后写` 在未初始化槽被 `read_before_write_rejected` 拒绝，`先写后读` 由 `write_then_read_executes` 执行，同读写集合 `read_then_write_same_sets` 不能区分顺序；`callback_read_requires` 从 trace 推出读取需旧可读或本轮先写；`traceRuns_storage_lastWrite` 证明最终单元格内容等于 trace 的最后写入值；`ReadLoopRuns` 建模有限次回调复用同一缓冲并保持 layout/cap，`readLoopRuns_appended_from_round` 证明每个正追加轮次的源单元格内容来自该轮 `lastWriteValue` 且 `wrote`；`extend_from_callback_round` 在共享 storage 前提下进一步组合 reserve 与追加，证明最终追加字节来自本轮回调且独立缓冲单元在 reserve/追加后保持；首次正追加的首次分配不再要求全局存储为空（`first_append_with_independent_buffer` 给出共享存储具体例）。`B=4096` 特化；`Ok(0)` 不进追加；`Err` 通过 `executeReadStep` 丢弃输出队列但保留回调产生的 buffer/effects；超容量经切片 `S001` 在追加前失败且保留 callback buffer | 未证明外部实现满足 `TraceRuns`/写入契约；trait 签名允许实现返回 `Ok(n)` 而不写 `n` 字节或读旧缓冲区；`@assume_init` 只是承诺，不产生写入/可读性；未证明 `read_fd`/OS C 行为及原生完整循环/重入；`extend_from_callback_round` 要求回调新增字节为标量 u8（`hscalar`）；UTF-8 组合未证明。R-01 仍为未决产品契约缺口，未宣称原生漏洞 |

| `Read.read_to_string` | `io.an:135-143`：调用 `read_to_bytes()`，`str.from_slice(data.as_slice())`；`None` 返回 `InvalidData`；成功 `String.from(text)`；`defer data.drop()` | trait 默认方法；所有 `Read` 实现；`fs.an:200` 调用 | 静态组合：依赖 `read_to_bytes` 边界与 `str.from_slice` 验证 | `read_to_bytes` 的条件结论 + `from_slice` 的 UTF-8 检查；错误传播/释放由 `defer` 源码约束 | `read_to_bytes` 未决缺口 R-01 传递到此路径；UTF-8 验证算法未证明；错误分支的 `data.drop` 与原生析构未建模 |

## 7. 候选简化决策表

| 候选 / 被去掉判断 | 结论 | 保持的检查与条件 | 等价 / 反例证据 | 兼容与成本转移 | 下一步证据 |
| --- | --- | --- | --- | --- | --- |
| 在已成功取得父指针的 `Index<Range>` 路径，省略 `SliceFromParts` 对子长度的 `R001` 字节上界判断 | **条件可省（仅本地模型）** | 仅当父 `SliceGetPtr` 已成功（父长度 ≤ `FAT_MAX_EXTENT_BYTES / stride`）且 `lo≤hi≤length`；保留 `S001` 顺序/上界、父 `R001`、指针偏移 `S004`、地址 span `S004` | `SliceContracts.sliceRangeShape_skip_child_equiv`、`sliceFromPartsShape_skip_equiv`；对照父长度 `limit/stride` 全长/空尾 `limit_slice_full_and_empty_equiv`；去掉父上界会把 `R001` 变成 `S004`（`parent_bound_check_must_remain`）；地址失败仍为 `S004`（`address_failure_stays_s004`） | 仅编译器优化；若移除判断，新构造路径或未来父范围不变量失效时会改变首个错误码；没有产品改动 | 需要对实际 lowering 的父范围证据、raw/ZST 与所有 `SliceRange` 路径审计，再另审优化 |
| `Live` 第二次检查省略（同一凭据直线读写 / 菱形同见证） | **条件可省（仅局部模型）** | 支配使用点的保留 witness、同一符号 word/凭据；读写不改变锁表；菱形合并仅当每个前驱同一见证；Delete/Realloc/未知/动态调用/退出帧使事实失效；空间/宽度检查始终保留 | `read_skip_equiv_of_live`、`read_second_same_credential_ok`、`read_retained_fails_without_live`、`read_spatial_failure_survives`、`rwSeq_live_of_live`、`join_sound`、`invalidation_transitions`；地址相同重载不同凭据反例 `same_address_reload_differs` | 仅编译器消除 pass；错误行为要求 live 首失败保持；循环外提、全 CFG、调用摘要、LLVM 生成未证明；源码 `intersect` 跳过无状态前驱的差异使实现条件未完全闭合；`apply_scope_exit_sound` 固定 `resolve`/`locks`，未证明锁表变化后其余别名仍有效；需对 CFG 固定点/收敛/word_of/loads 实现及 LLVM 生成建立独立证明或验证器；先处理 L-01 |
| `swap_remove` 的 `@memcpy` 非重叠约定 | **不可省为动态检查；作为调用方契约保持** | `swap_remove` 仅在 `index` 与 `last` 不同槽位间复制，槽位点范围不相交（`swap_remove_copy_ranges_disjoint`）；`stride!=0` 且 `index!=last` 才调用；零字节不访问 | `Vec.Bulk.SlotCopySpec`/`nonzero_overlap_not_copy_spec`、`Vec.Bulk.zero_count_no_destination_change`、`Vec.Bulk.swap_remove_last_no_copy` | `memcpy` 重叠调用是未定义行为；不能改为运行时拒绝而不改变产品 ABI/错误契约；需维持调用方证明 | 对 `move_bytes`/`shift_tail` 的 `memmove` C 契约、部分元素/析构调用继续审查；无产品改动 |
| `Read.read_to_bytes` 的缓冲区 `@assume_init` 与“计数即写入” | **未决（不省；契约缺口）** | 保留 `@assume_init`；保留 `Ok(0)`/`Err`/边界处理与追加前切片 `S001`；任意 `Read` 实现仍必须证明写出 [0,n) 与回调期间读取前提 | `Initialization.markAssumeInit_no_write`、`Initialization.assume_init_alone_not_readable`、`ReadContracts.count_alone_not_readable`、`ReadContracts.count_alone_not_fresh`、`ReadContracts.callback_read_requires`、`ReadContracts.over_capacity_fails_s001` | 若收窄接口或增加写约束会改变 trait/实现者兼容性；当前仅记录缺口，等待接口/契约产品决策 | 需要明确 `Read::read` 的写入/读取/计数契约、外部实现责任与 `@assume_init` 边界，再做接口审查（R-01） |
| `copy_from`/`copy_to` 的 FFI 源范围/重叠 | **未决（不省；契约缺口）** | 保留 YIAN 侧 `count > length → S001`、零 `count` 不调用 FFI；非零时保留 C 调用，但源 C 指针有效长度、非重叠、可写性由绑定/调用方负责 | 静态审查 `lib/src/ffi/memory.an:5-15`、`bootstrap/ffi/src/bytes.an:12,30`；模式对应 `SliceContracts` 的视图提取/检查 | 收窄 `pub(ffi)` 会影响 FFI 绑定兼容；不证明任意 FFI 调用安全，需要 C 绑定契约 | 需要 C 侧契约文档/接口设计评审；不在本库证明范围 |
| 完整指针 `offset`、`extent`、`word` 元数据删除 | **offset 保留 / extent 条件评估 / word 保留（均不做产品改动）** | 基线宽度 24/24/16。offset 有可达操作见证：`heapState_reachable` 经实际 `allocHeap_ok` 分配 `0x2000` 堆对象，`movedStep` 经实际 `move` 派生偏移 4 的可用视图；`rootPtrBits_fields`/`interiorPtrBits_fields` 将编码绑定到实际视图字段；`offset_deleteOK_separation` 证明两者 `pointerAvailable`、隐藏 offset 后观测与锁表查询相同，且同一 `movedState` 上 `release` 根视图存在成功 `Step` 而内部视图不存在成功 `Step`。extent、word 仅为字段级观察示例：不绑定可达可用视图，`word_separation` 的 `staleHeap` 是未证明曾签发的非 live 堆凭据（旧键未证明曾签发）；不作为可达操作结论 | `Metadata.baseline_widths`、`heapState_reachable`、`movedStep`、`rootPtrBits_fields`、`interiorPtrBits_fields`、`offset_deleteOK_separation`、`extent_separation`、`word_separation`、`metadata_hidden_fields_not_recoverable_for_operation` | 删除/重排字段需改变 ABI、恢复函数与错误行为；`extent` 仅在能提供分配元数据恢复且证明额外访问/错误/成本时可重评；未声称最小字节数；未把静态凭据或非法键当见证 | 需要实际运行时布局、恢复函数观察等价证明与分配器头访问成本/错误评审；保留候选表供产品评审；`heapState_reachable` 从 `initialState` 通过实际 `allocHeap_ok` 步构造 `heapState`，`movedStep` 取得可用内部视图，`offset_deleteOK_separation` 在同一可达状态上用 `Step.release_ok` 与 `deleteOK` 区分根/内部释放；extent/word 字段示例需补可达可用视图与已签发旧凭据证据，尚未证明与所有真实运行时状态一致 |



## 8. 新增证明模块的局部验证

2026-12-20 在 `proof/` 使用固定工具链 Lean 4.37.0 对拆分模块执行单模块 `lake build`（生成被导入工件），并在各声明文件上下文中用 `lake env lean --stdin` 拼接 `#check`/`#print axioms` 与临时 example 检查；入口 `YianSafety/Stdlib/VecContracts.lean` 另行单文件检查。本轮修改后已重建 `StringContracts` 与 `Vec.Append` 并复验两文件和入口；整库构建退出 0（39 jobs，无警告）。通过 `YianSafety` 和 `YianSafety.Stdlib.VecContracts` 普通导入时，`VecInv`、`SlotMemory`、`extend_from_callback_round` 均不可见。私有声明均在声明所在文件内核查，未从库外直接访问。局部检查退出码为 0、无新增警告，公理只出现 `propext`、`Classical.choice`、`Quot.sound` 的子集（部分结论无公理）。另用单字节回调在原入口作用域实例化 `extend_from_callback_round`，确认空 Vec 追加后长度为 1、目标首槽等于本轮写入值、独立源槽不变；该例选用容量 1 作为满足契约的最小分配，标准库 `RawVec.reserve` 在空容器预留一字节时选择容量 4。

- `Initialization`：`SlotMemory`、`BufferLayout`、`markAssumeInit_no_write`、`only_first_slot_readable`、`both_slots_need_both_writes`、`old_initialized_not_written_new_round`、`new_write_does_not_make_stale_slot_fresh`、`writeSlot_bufferLayout`。
- `ReadContracts`：`CallbackRun`/`TraceRuns`、有序 `CallbackEvent`、`read_before_write_rejected`/`write_then_read_executes`/`read_then_write_same_sets`、`lastWriteValue`/`traceRuns_storage_lastWrite`、`ReadLoopRuns`/`readLoopRuns_round_facts`/`readLoopRuns_appended_from_round`/`readLoopRuns_bufferLayout`/`readLoopRuns_cap_same`、`callback_*`、`first_write_one_callback`、`count_alone_not_readable`/`count_alone_not_fresh`、错误清理与超容量保留。
- `Vec.Basic`：`VecState`、`VecInv`（11 字段结构）、`emptyVec_inv`、`writeVecSlot_storage_self/other`、`writeVecSlot_readable_self/other`、`writeVecSlot_preserves_inv`、`lenSucc_preserves_inv`、`readSlotValue` 基础引理。
- `Vec.Allocation`：`AllocateResult`/`ResizeResult`/`GrowResult`/`ReserveStep`/`ReleaseResult`、`capacity_change_preserves_prefix`、`no_growth_reserve_is_identity`、`resize_failure_unpublished`、`resize_old_alias_fails`、`release_old_alias_fails`、`reserve_step_preserves_independent_source(_cell)`、`resize_result_preserves_independent_source(_cell)`。
- `Vec.Operations`：`PushStep`/`push_step_*`/`push_slot_preserves_inv`、`popVec`/`pop_nonempty_result`/`pop_keeps_old_slice_readable`/`pop_old_last_still_readable`、`push_then_pop_lengths`/`push_two_then_pop_three`/`pop_two_reaches_empty`/`pop_empty_is_none`、`as_slice_view_exists`、`advanceLen_preserves_inv`、`advance_without_write_breaks_inv`、`SpareResult`/`spare_result_of_reserve`。
- `Vec.Bulk`：`SlotMoveSpec`/`SlotCopySpec`、`nonzero_overlap_not_copy_spec`、`zero_count_no_destination_change`、`move_dest_snapshot`、`InsertStep`/`insert_oob_is_s001`/`insert_middle_three`/`insert_tail_zero_move`、`RemoveStep`/`remove_oob_is_s001`/`remove_head_shifts_three`、`SwapRemoveStep`/`swap_remove_head_three`/`swap_remove_last_three`。
- `Vec.Append`：`appendFrom`、`AppendShape`/`AppendFacts`、弱前提归纳 `appendFrom_shape`、主归纳 `appendFrom_spec`（布局与旧前缀复用 `appendFrom_shape`/`appendFrom_old_prefix`）、`appendFrom_old_prefix`、`ExtendSetup`、`extend_spec_requires_independent_source`、`overlapping_source_cannot_use_extend_spec`、`overlapping_old_target_cannot_use_extend_spec`、`extend_from_slice_contract`、`extend_spec_zero_count_keeps_length`、`extend_spec_new_values_sourced`。
- `StringContracts`：`writeRange`/`WriteRangeShape`/`WriteRangeFacts`、主归纳 `writeRange_all`、弱形状投影 `writeRange_shape`、`writeRange_spec`，以及原前提投影 `writeRange_objects`、`writeRange_cap`、`writeRange_stride_owner`、`writeRange_preserves_inv`、`writeRange_readable`、`writeRange_written`、`writeRange_len`、`writeRange_base`、`writeRange_slotAddr`、`writeRange_storage_at`、`stringPushStep`、`string_push_spec`、`stringPushLen`（0x7F/0x80/0x7FF/0x800/0xFFFF/0x10000 对应 1–4）、`string_push_code_range`、`string_push_from_code`、`string_push_composed`、`string_push_n_branch`。
- `VecContracts` 入口：`callbackSource`/`callbackSource_inv`/`callbackSource_readSlotValue`/`callbackSource_value_width`、`firstAppendAllocate`、`firstAppendReserveStep`、`first_append_with_independent_buffer`、`extend_from_callback_round`；保留 `public import YianSafety.Core.Safety` 的原传递接口。
- `SliceContracts`：`sliceGetPtr_succeeds`、`sliceFromPartsChecked_result`/`_r001_fails`/`_s004_fails`、`sliceRangeShape_ok`/`_failure_is_typed`/`_iff_subSlice`、`builtinSliceRange_checks`/`_iff_subSlice`/`_view`、`derived_slice_first_live_check`、`sliceRangeShape_skip_child_equiv`、`address_failure_stays_s004`、`derived_slice_read_needs_live`、`parent_bound_check_must_remain` 及 3/4 长度、最大上限、地址回绕、`[1,3)`/`[3,3)`/`[2,1)`/`[0,4)` 等例子。
- `LiveReuse`：`read_skip_equiv_of_live`、`read_second_same_credential_ok`、`read_retained_fails_without_live`、`read_spatial_failure_survives`、`same_address_reload_differs`、`rwSeq_preserves_live`、`rwSeq_factSound`、`retain_fact_sound`、`joinTwo_*`、`join_sound`、`diamond_joined_fact_sound`、`exit_frame_kills_credential`、`invalidation_transitions`、`decide_omitted_has_sound_witness`；公理集合同上。
- `Metadata`：`baseline_widths`、`reachableOrigin_fresh`、`heapState_reachable`、`movedStep`、`rootPtrBits_fields`、`interiorPtrBits_fields`、`offset_deleteOK_separation`、`extent_separation`（字段级示例）、`word_separation`（字段级示例）、`metadata_hidden_fields_not_recoverable_for_operation`；公理集合同上。

行数计量（原基线 3844 行）：`Initialization` 392、`ReadContracts` 721、`Vec.Basic` 199、`Vec.Allocation` 489、`Vec.Operations` 277、`Vec.Bulk` 431、`Vec.Append` 389、`StringContracts` 343、入口 `VecContracts` 469，合计 3710 行；Core 五文件模块头部净增 19 行，纳入计量总计 3729 行，净减 115 行（3.0%）。

证明库的局部检查不等同于原生实现或全部源码路径的验证；原生编译与见证运行作为独立验证记录。

## 9. 前端权限边界（Authority.Permission）

[Permission.lean](YianSafety/Authority/Permission.lean) 是 `middle-end` 前端权限分类的可执行精简模型。它把源码路径字符串与图内包身份分开表示，由包图和单元登记计算两个权限位，并按阶段检查受限内建、声明访问、FFI 使用、派生展开及内部 lowering 事件。模块使用 `module`、默认标准环境、`namespace YianSafety`，全部声明均为 `private`；入口 `YianSafety.lean` 仅追加 `import YianSafety.Authority.Permission`，不新增、删除或修改公开 API，不改变既有证明。声明只在该文件作用域内可见，外部 `import YianSafety` 或 `import YianSafety.Authority.Permission` 均不可直接访问其内部结论。

### 9.1 局部检查与公理

在 `proof/` 内用固定 Lean 4.37.0 运行（先核对 `lake env lean --version` 与 `lean-toolchain`）：

```bash
lake env lean YianSafety/Authority/Permission.lean
```

也可在同一文件作用域追加下列检查（private 名称只在拼接后的文件作用域可见）：

```bash
file=YianSafety/Authority/Permission.lean
{ cat "$file"; printf '\nnamespace YianSafety\n#check owner_unique\n#check permissions_local\n#check builtin_partition\n#check scan_authorized\n#check scan_first_denial\n#check visible_authorized\n#check ffi_use_authorized\n#check generated_rechecked\n#check instantiation_preserves_owner\n#check internal_origin\n#check accepted_authorized\n#print axioms accepted_authorized\nend YianSafety\n'; } | lake env lean --stdin
```

2026-12-20 对 `Permission.lean` 与上述声明执行局部检查，退出 0，无警告；`#print axioms` 只出现 `propext`、`Classical.choice`、`Quot.sound` 的子集（部分引理无公理），未使用 `sorry`、`admit`、自定义公理或 `native_decide`。`accepted_authorized` 依赖 `[propext, Classical.choice, Quot.sound]`。入口 `lake build YianSafety` 结果见 §9.6。

### 9.2 模型结论与调用方式

| 领域 | 主要定义与私有结论 | 含义 |
| --- | --- | --- |
| 包归属与权限位 | `Graph`、`Package`、`permissionsAtLocation`、`permissionsOfUnit`、`WellFormed`、`owner_unique`、`permissions_local`、`same_name_owner_same_package`、无归属/未登记单元引理、`importsAllowed`/`DependencyAllowed`、`demoGraph` | 权限只由当前图中单元位置 → 唯一 owner → 该 owner 的两个布尔标志给出；无 owner 或未登记单元默认两位为假；依赖边只影响导入查找，不授予权限；同名不同路径的 `duplicateGraph` 违反 `WellFormed`。`permissions_local` 说明固定位置、owner 和包标志时，改依赖、其他包权限、调用者或别名不改变该单元两位。 |
| 受限预检 | `BuiltinKind`（30 个构造子）、独立分类谓词 `isRestricted`/`isFfiBuiltin`/`isUnrestricted` 与 `unrestrictedKinds`/`ffiKinds`/`restrictedKinds`、`builtin_partition`、独立归纳关系 `OccursRestricted`、有序出现列表 `occurrenceListExpr`/`occurrenceListArgs`、直接递归扫描 `scanRestrictedExpr`/`scanRestrictedList`、`checkRestrictedExpr`、`scan_first_denial`、`scanRestrictedExpr_eq_head`、`occurs_iff_mem_occList`、`checkRestrictedUnits_first`、`checkOriginalRestricted_first`、`scan_authorized` | 分类不接受调用方填写的“安全”标志；`builtin_partition` 由独立列表与直接谓词核对 10+4+16=30、全构造子、互斥与两两不相交。扫描器不读取规格列表，独立按源码顺序先查本节点再递归子树。`scanRestrictedExpr_eq_head` 证明扫描结果等于有序出现列表首项，`occurs_iff_mem_occList` 证明归纳出现关系与列表成员一致；因此 `scan_first_denial` 返回的 `occ` 是首个出现。对任意 `units : List (UnitId × Expr)`，`checkRestrictedUnits_first` 给出 `occurrenceListUnits units = before ++ occ :: after`、`before` 全部单元权限为真、`occ` 所属单元权限为假且失败字段精确匹配；`checkOriginalRestricted_first` 是其 `p.trees` 特化。权限位为真时短路跳过专门扫描；规格侧独立量化全部原树和派生树出现位置（`Authorized.restricted`、`scan_authorized`）。 |
| 可见性与导入 | `AccessMode`、`DeclKind`、`Decl`、`visibleFrom`、`VisibleCondition`、`visible_authorized`、`ImportRoute`、`ImportSite`、`ImportAuthorized`、`PreludeSourceValid`、`checkPreludeSource`、`isStdUnit`、`preludeEntries`、`DependencyAllowed` | 同单元始终可见；`pub` 跨单元可见；`private` 仅同单元；`pub(package)` 仅在两个单元均有位置、均归属同一包时允许（双重缺失 owner 拒绝）。导入先查目标包、依赖、入口、声明存在性，再检查可见性与 `ffi_only` 导入权限；声明解析后必须满足 `packageOfUnit g d.unit = some site.targetPkg`，即输入的目标包编号绑定目标声明真实所属包，否则以 `importPackageMismatch` 拒绝，之后才按真实目标包检查依赖。`prelude` 不是任意路由标记：`checkPreludeSource`/`PreludeSourceValid` 要求目标包 `name = stdPackageName`、目标单元归属该包、`isStdUnit g site.useUnit = false`、`(targetLoc, d.symbolName) ∈ preludeEntries`（对应 `imports.an` 的固定 13 项条目表）；伪标进入口模块报 `preludeSource`（E399），同站显式导入仍报 E307。`prelude` 与显式/传播导入分开建模；导入别名只改变绑定名。 |
| 声明与 FFI | `DeclAuthorized`、`checkDecl`、`checkCurrentFfi`、`FunctionFfiAuthorized`、`FfiAuthorized`、`ffi_use_authorized`、`ReferenceFfiAuthorized`、`checkImport`、`checkDerives` | 声明 `ffi`/`pub(ffi)`、`extern`、`opaque` 需要所属包 `ffi=true`；`pub`/`pub(package)` 签名不得暴露 C ABI 类型（`pub(ffi)`/私有 FFI 可保留）；`trait` 方法必须公开且无显式可见性修饰符。FFI 内建、`extern` 调用和 `ffi_only` 调用要求当前函数 `is_ffi`；`pub`/`pub(package)` 安全签名的普通调用不要求调用者变成 FFI，也不把包权限传给调用方。`ffi_use_authorized` 从当前函数 `is_ffi` 与声明检查推出所属包的 FFI 位。 |
| 派生、实例化与内部生成 | `Program`（仅 `decl`/`declIds`/`trees`/`imports`/`derives`）、`Decl.generic`、`DefinitionBody`、`rootBody`、`findBodyInTrees`/`findDefinitionBody`、`checkGenericCallBody`、`ReferenceHasBody`/`ReferenceGenericAuthorized`、`checkDerive`、`checkDerives`、`DeriveAuthorized`、`generated_rechecked`、`resolvedBodyUnit`、`instantiation_preserves_owner`、`indexInternalEvents`、`patternInternalEvents`、`factsOfExpr`、`internal_origin`、`accepted_authorized` | 函数体与源码树统一存在 `Program.trees` 的 `.callableBody` 节点，不再维护可彼此脱节的 `Program.body`/`Program.instances` 表。`DefinitionBody p d unit body` 表示树根存在 `unit = d` 且 `selected = true` 的 `callableBody` 定义；选中的泛型调用（`d.generic = true` 且调用的 `RefUse` 属 `isCallLikeUse`）由 `walkSelected` 调用 `checkGenericCallBody`，必须找到 `findDefinitionBody p target = some (unit, body)` 且 `unit = d.unit`，否则报 `missingBody`；调用点可见性仍由同一 `checkAccess` 检查，定义体受限出现由原树 `OccursRestricted.callableBody` 与定义单元权限覆盖。`walkSelected_spec` 对选中的引用证明 `ReferenceSafe`（可见且泛型调用具有 `DefinitionBody`），`generic_authorized` 进一步绑定定义体受限权限，`Authorized.generic` 量化全部 `programReferences`，接入 `accepted_authorized`。`mixedProgram` 保留 unit 0 对 S 公开泛型的调用（`mixedCallRef`）与 unit 3 定义体；对照 `generic_call_without_definition_body_denied`、`generic_call_requires_visible_site`、`generic_body_checked_at_definition_unit`。派生请求必须明确 `failed` 或 `expanded tree`，生成树按目标单元权限单独受限扫描（`generated_rechecked`），目标无权限不能因配方定义在受信包而放行。内部 `SliceRange`、`Alloc`、`SliceGetPtr`/`SliceGetLen`、`Panic` 由源码形状和 lowering 分支导出，包含 `Expr.sequencePattern` 切片模式匹配合成的 `SliceGetLen`/`SliceGetPtr`；`internal_origin` 反查合法来源；直接 `@slice_range` 仍按 AST 受限内建处理。`accepted_authorized` 将各阶段成功合成 `Authorized`。 |

调用总定理的示意（外部消费者不依赖私有名称）：

```lean
-- 在 Permission.lean 文件作用域内：
-- have hs := accepted_authorized hcheck
-- have hr := hs.restricted occurrence
-- have hv := hs.visible reference
-- have hf := hs.ffi operation
```

`Accepted` 只表示在该精简模型下任意 `Graph` 与 `Program` 的检查通过蕴含独立的 `Authorized` 条件（`WellFormed` 仅用于 `owner_unique`、`same_name_owner_same_package` 等图身份引理，不再作为总定理未使用前提）；不推出反向命题，也不证明原生编译器完整正确性。

### 9.3 30 个内建的核对分组

对照 `yianc/src/frontend/ast/atoms.an` 的 `BuiltinKind` 全部 30 个构造子、`spelling()`、`from_text()` 和 `analysis/passes/restricted.an` 的 `RestrictedVisitor`：

| 分类 | 数量 | 构造子（`BuiltinKind`） | 预检行为 |
| --- | --- | --- | --- |
| 非受限（仍递归检查嵌套表达式） | 10 | `SizeOf`、`AlignOf`、`Implements`、`Panic`、`Append`、`Write`、`Print`、`Println`、`Eprint`、`Eprintln` | 不要求 `allow_restricted`，继续遍历参数 |
| FFI 专用 | 4 | `FfiAddr`、`FfiParts`、`FfiNull`、`FfiPtrCast` | 不由 E501 受限扫描拦截；另由 FFI lowering 要求当前函数 `is_ffi`（E499） |
| 受限 | 16 | `Undef`、`Dangling`、`BitCast`、`Alloc`、`Realloc`、`RuntimeFail`、`AssumeInit`、`MemCopy`、`SliceFromParts`、`SliceRange`、`SliceGetPtr`、`SliceGetLen`、`StrFromParts`、`StrGetPtr`、`StrGetLen`、`ArgBytes` | 直接出现在源 AST 时要求所属单元包的 `allows_restricted`，否则 E501 并指向该节点位置 |

`from_text` 对完整 30 个拼写都有对应，未知拼写由解析阶段报错而不是作为普通内建通过预检。`builtin_partition` 证明 10+4+16=30、全构造子覆盖，并用独立的分类谓词 `isRestricted`/`isFfiBuiltin`/`isUnrestricted` 与独立分组列表核对每项归属和互斥；模型给出嵌套普通内建参数中的 `@alloc`、未选 `comptime` 分支中的 `@alloc`、同一树两个违规定位首项、S 包允许 `@slice_get_len`、仅有 FFI 位的包仍拒绝 `@bitcast`、四个 FFI 内建通过专门受限扫描等证据。

### 9.4 源码对应与阶段边界

模型与生产路径的静态对应如下（README 只记录当前源码事实；未列出的布局/类型算法属于外部前提）：

| 主题 | 生产源码与检查位置 | 阶段、首个诊断与拒绝位置 | 模型对应与核对要点 |
| --- | --- | --- | --- |
| 包图与权限来源 | `yianc/src/package/model.an`（`add_package`、`declare_module`、`owner`、`visible`、`location_key`、`is_entry`）；`package/source_info.an`（`allows_restricted`、`allows_ffi`、`imports_allowed`）；`analysis/driver.an:63-81`；`analysis/permissions.an`；`package/resource.an`/`metadata.an`/`unit.an` 与 `preprocess/unit.an`；`anx` 清单读写权限位 | `classify_sources` 在编译开始按 `UnitId` 从 `unit.file.path` 查当前 `SourceInfo`；无 owner 返回两位 false。图/清单/产物真实性由构建方保证 | `Graph` 的 `package`、`locationOwner`、`unitLocation` 分别对应 `PackageMap` 的包、模块位置表与单元表；`permissionsOfUnit` 仅查当前 owner；`WellFormed` 包名唯一、owner 指向真实包；`permissions_local` 证明依赖/其他包改动不改变权限；`duplicateGraph` 复核同名冲突前提。`importsAllowed` 的 ownerless 分支只查图内存在目标，`ownerless_import_lookup_no_permission` 证明它不授予权限。 |
| 受限预检顺序 | `yianc/src/analysis/passes/restricted.an:15-70`（`RestrictedVisitor.enter`、`check_program`、`check_restricted`）；`frontend/ast/walk.an:37-126`（进入本节点、递归字段/列表、Stop/错误传播）；`frontend/parse/expr.an:436-471`（`builtin_expr`）；`analysis/driver.an:77-81` | 原始 AST 在 `collect_declarations` 之前按单元索引扫描；无权限时首个受限节点返回 `DiagnosticCode.Restricted`（E501），阶段 Restricted，位置为该单元内节点 span；允许时短路不扫描 | `OccursRestricted` 是覆盖全部 `Expr` 构造子的独立归纳出现关系；`occurrenceListExpr`/`occurrenceListArgs` 给出前序有序出现列表，`occurs_iff_mem_occList` 证明其成员恰为归纳出现，`scanRestrictedExpr_eq_head` 证明直接递归扫描器返回该列表首项。`checkRestrictedUnits_first` 对任意单元列表给出 `before ++ occ :: after`、`before` 全为允许单元、`occ` 属拒绝单元且失败字段匹配；`checkOriginalRestricted_first` 覆盖 `p.trees`，因此 `scan_first_denial` 的位置确为按遍历顺序的首个应拒绝项且此前无更早违规。`checkRestrictedExpr` 仅在权限位为真时短路；`scan_authorized`/`Authorized.restricted` 对原树和派生树出现位置独立量化权限归属。 |
| 声明可见性与成员 | `analysis/resolution/context.an:105-143`（`visible_from`、recipe `lookup`）；`declarations.an:22-63,95-155`（属性与 access）；`methods.an:29-130`（方法、trait/impl 可见性与 `pub(ffi)`）；`definitions.an:129-297`（函数/字段/枚举/`extern`/`opaque`）；`ty/method_lookup.an:145-160,315-327`（成员隐藏 E399）；`lowering/aggregate.an:422-446`（字段访问 E399）；`ty/impl_check.an` 与 `resolution/derive.an` 处理默认方法/派生 | 顶层函数、常量、typedef、结构体、枚举、trait、字段读写/构造、固有静态/实例方法都按声明定义单元与使用单元比较；`pub(package)` 需要双方 owner 同时存在且为同包；两个不同单元均无 owner 时拒绝。导入不可见为 E305（NotPublic），`pub(package)`/私有成员调用/字段为 E399（Access），非依赖 E309，入口模块 E307，产物/声明缺失 E304 | `visibleFrom`、`VisibleCondition` 与 `visible_authorized` 表达同一三态规则；`ImportAuthorized`/`checkImports` 覆盖显式、别名、prelude、传播路径，分别先检查目标包存在、依赖、入口、声明存在，再确认 `packageOfUnit g d.unit = some site.targetPkg`（目标包绑定真实所属包），随后检查可见性、`ffi_only` 导入权限。`prelude` 仅当 `checkPreludeSource` 证明目标为 `std` 包固定 `preludeEntries` 导出且不在 std 提供单元中通过：合法条目 `prelude_std_source_allowed` 接受，任意入口伪标 `prelude_entry_spoof_denied` 报 `preludeSource`（E399），同站显式导入 `explicit_entry_import_still_denied` 仍 E307，std 自身 `prelude_not_injected_into_std_unit` 被拒绝；其余显式导入不适用预检入口豁免。`checkAccess`/`walkSelected` 对函数值、方法、字段、外部 impl 与配方自由名逐项检查；实证程序覆盖包内跨单元方法调用、外部私有成员/字段拒绝、别名导入、import 非依赖/入口拒绝。 |
| FFI 声明、导入、调用 | `analysis/resolution/declarations.an`（属性检查与 `extern`）；`methods.an:43-121`（方法 `ffi`/`pub(ffi)` 与签名限制）；`definitions.an:138-167,271-291`；`imports.an:56-105,150-170`（导入 `ffi_only` 的包许可）；`lowering/calls.an:210-320`（`ffi_only` 调用、C ABI 签名）；`lowering/builtins.an:108-116`（FFI 内建）；`lowering/literals.an:106-168`（C 标量/别名）；`lowering/types.an:22-24`；`passes/type_check.an:132-163`（`procedure.unit` 与 `callable.is_ffi`） | 声明需要包 `ffi=true` 才允许 `ffi`/`pub(ffi)`/`extern`/`opaque`；`pub`/`pub(package)` 的 C ABI 签名报 E399/E499；导入 `ffi_only` 符号需要导入方包 `ffi`（Ffi import 失败 E399 Access）；FFI 内建、`extern` 与 `ffi_only` 调用必须当前函数 `is_ffi`，否则 E499（`ExprChecker.error`）；单个违规例的错误码/位置按 source span 记录 | `DeclAuthorized`、`checkDecl` 分别检查声明修饰符、FFI 包位和 C 签名；`FunctionFfiAuthorized` 绑定 `callable.is_ffi` 与声明所属包；`ffi_use_authorized` 约束 `FfiAuthorized`；`checkCurrentFfi` 证明调用者上下文确实是已登记且 unit 匹配的 FFI 函数。正反例覆盖无 FFI 包声明、无许可导入、有包许可的普通函数调用 `extern`/`@ffi_parts` 仍 E499、合法 `ffi fn` 通过、公开安全包装调用且调用者权限不变、`pub(package) ffi` 安全签名可用而暴露 C 类型被拒绝、未选分支的受限扫描与 FFI 类型检查分离。 |
| 函数体、泛型、trait 与回调 | `analysis/passes/type_check.an:132-163`（`procedure.unit`、`recipe_scopes`、`callable.is_ffi`）；`analysis/ty/impl_check.an`（默认方法替换/签名）；`analysis/resolution/methods.an`（impl/trait）；`lowering/closure.an`（闭包体单元） | 接收者/参数/类型先解析，函数体以登记的 `Procedure.unit` 和 `CallableDefinition.is_ffi` 检查；默认方法属于 trait，显式 impl 属于 impl 所在单元；跨包调用和回调不改变调用方权限 | `Body` 通过 `Program.trees` 的 `callableBody` 节点与 `Program.findDecl` 查找声明，`Program` 不另存 body/instances 表；`checkCurrentFfi` 要求声明单元与当前单元一致、`isFfi=true`；选中的泛型调用由 `checkGenericCallBody` 要求 `findDefinitionBody p target = some (unit, _)` 且 `unit = d.unit`，`DefinitionBody` 绑定源码树中 `selected=true` 的声明体，调用点可见性由 `checkAccess`、定义体受限权限由 `OccursRestricted.callableBody` 覆盖。`ReferenceSafe`/`ReferenceGenericAuthorized` 与 `Authorized.generic` 把调用—定义体对应接入总定理；`mixedProgram` 的 U→S 泛型调用（`mixedCallRef`）与 unit 3 定义体、回调/包装体均由 `accepted_authorized` 覆盖；删除定义体保留调用被 `generic_call_without_definition_body_denied` 精确拒绝，不可见调用被 `generic_call_requires_visible_site` 拒绝，定义单元无受限权限被 `generic_body_checked_at_definition_unit` 拒绝。`instantiation_preserves_owner` 以 `findDefinitionBody` 证明实例化点不改变定义单元。 |
| 派生配方与生成树 | `analysis/resolution/derive.an:59-203`（`derive_one`：`expand_methods` → `validate_propagation` → `check_program(unit, generated)` → `validate_propagation_imports` → `resolve_import` → `resolve_methods`）；`resolution/context.an:123-143`（配方自由名 `lookup` 的可见性/FFI/依赖）；`frontend/derive.an` | 生成树关联派生目标 `unit`；先按目标单元权限做受限检查（E501），再检查传播导入/名字；自由名在配方定义作用域绑定，但按使用派生单元检查可见性（E305）、`ffi_only` 包许可（E399）与依赖（E499）；展开失败或显式失败不得由空列表替代 | `DeriveRequest` 要求 `DeriveResult.failed` 或 `expanded tree`；`checkDerive` 先 `checkRestrictedExpr`（目标权限）再 `walkSelected`（自由名/访问）；`generated_rechecked` 与 `Authorized.generated` 证明生成树每个受限出现均有目标包权限；`recipePrivateDeniedProgram`、`recipeDependencyDeniedProgram`、`recipe_package_name_same_package_allowed`/`external_denied` 验证自由名与包内外规则。 |
| lowering 合成与内部事件 | `analysis/lowering/pointers.an:131-146`（`s[lo..hi]` 直接生成 HIR `SliceRange`；`p[lo..hi]` 走重载 Index；`s[i]` 为 `SliceAccess`，`p[i]` 为 Add+Deref）；`analysis/lowering/builtins.an:57-328`（显式内建按类型 shaping/传递 HIR）；`analysis/lowering/format.an:250-255,796-820` 与 `source_control.an:78-100`（合成 `Panic`）；`codegen/lowering/expression.an:280-299,359-370`（`DynValue`/`DynBuffer` 合成 `Alloc`，`SliceAccess` 合成 `SliceGetPtr`/`SliceGetLen`）；`codegen/lowering/patterns.an:245-260`（切片序列模式合成 `SliceGetLen`/`SliceGetPtr`）；`analysis/lowering/conversion.an` 的 `BitCast` 是 HIR Cast 而非受限 Builtin | 原始受限预检只针对 AST，不把生成阶段插入的内部操作当成调用方 AST 节点；直接 `@slice_range`/`@slice_from_parts` 仍受 E501。`s[lo..hi]` 由源码分支与接收者/索引类型形状生成内部 `SliceRange`；`s[i]`/切片模式测试生成 `SliceGetPtr`/`SliceGetLen`；`dyn` lowering 合成 `Alloc`；格式化/断言合成 `Panic`。内部事件不带调用方“权限”标签，且不得由任意输入字段直接指定 `internal` 内建 | `factsOfExpr` 统一选支遍历并产出引用、FFI 与内部事件；`Expr.indexExpr` 由 `ValueShape` 导出：slice+u64Range→`SliceRange`；slice+integer→`SliceGetPtr`/`SliceGetLen`；pointer 两种下标不归为 `SliceRange`；`Expr.dynValue`/`dynBuffer`→`Alloc`；`formatSite`→`Panic`；`Expr.sequencePattern`（shape=slice）→`SliceGetLen`/`SliceGetPtr`。`internal_origin` 证明事件具有匹配的源码形状和来源；`internal_shape_examples`、`slice_pattern_internal_events` 与 `mixed_program_internal_events_valid` 展示可反查；`changed_owner_is_denied`/`revoked_package_permission_is_denied` 展示仅改操作归属或包权限即精确拒绝。 |
| 指针/切片路径（与 proof 既有模型对接） | `docs/security.md §5`、`docs/grammar/08.expressions.md`、`16.runtime_errors.md`、`yianc/docs/dev/10.cfg_ir.md`、`12.llvm_codegen.md`、`codegen/llvm/memory.an`（`offset_full_pointer`、`SliceRange`/`SliceFromParts`/`Step` guards） | 运行时 `S001`（越界/顺序/长度）、`S002`（live/访问）、`S004`（位移/偏移/地址回绕/视图范围）由后续代码生成与运行时检查负责；fat 指针步进可暂时越过末端但需可表示，范围构造在构造点核对 | 本模块只判定源码/生成归属及 A 的权限资格，不证明地址语义；`s[lo..hi]` 的内部 `SliceRange` 允许语法形状而不要求调用方受限位；`p[lo..hi]` 重载与 `s[i]`/`p[i]` 不误归为受限 AST 节点。运行时安全分别交给 B/D/E/F；常量偏移/端点/范围检查不在本模型输入中（结果不依赖运行时偏移）。 |

静态核对夹具和期望：

- `tests/basic/error/lib/restricted_path.err.an`（用户目录名 `lib` 仍是普通包；只有 `@slice_from_parts` 报 E501，未归到目录名/`dyn` 形式），`tests/basic/type/implements_unselected_restricted.err.an`（未选 `comptime` 分支中的 `@alloc` 仍报 E501）。
- `tests/package/restricted_permission/src/main.an` 与 `lib/package.anx`（`allow_restricted=true` 的包可调用 `@slice_get_len`）；`tests/package/ffi_bad_import`（无 `ffi` 的依赖方导入 `ffi_only` 符号报权限错误）；`tests/package/ffi_bad_call`（包有 `ffi=true` 但普通 `fn main` 直接调用 `extern` 仍报 E499）；`tests/package/errors/package_import`（别名导入包内名仍 E305）、`package_method`（同包外调用包内方法 E399）、`package_field`/`package_field_impl`（包外读包内字段/外部 impl 读包内字段 E399）。
- `tests/basic/std/core/vec/spare_denied.err.an`、`advance_len_denied.err.an`（`pub(package)` 方法仅定义包内可见，独立源码报 E399）；`tests/package/ffi_permission`（无 `ffi=true` 声明 `ffi fn` 被拒）；`tests/package/ffi_scalar` 与 `tests/package/ffi_anx_test`（合法 `ffi fn` 与安全公开包装调用对照）；`tests/package/visibility`/`visibility_cross` 与 `tests/package/migrated`（包内/跨包字段、方法、trait 方法、别名与入口规则）。
- 模型回归对照：`import_target_package_must_match_owner`（A 仅依赖 B 时，伪造目标包 B 但声明真实归属 C 被 `importPackageMismatch` 拒绝）、`actual_target_package_checks_dependency`（填真实 C 时按依赖报 E309）、`prelude_std_source_allowed`/`prelude_entry_spoof_denied`/`explicit_entry_import_still_denied`/`prelude_not_injected_into_std_unit`（固定 std 条目合法、任意入口伪标拒绝、显式入口仍 E307、std 自身不注入）、`mixed_generic_call_authorized` 与 `generic_call_without_definition_body_denied`/`generic_call_requires_visible_site`/`generic_body_checked_at_definition_unit`（选中泛型调用导出定义体对应、缺体/不可见/定义单元受限权限精确拒绝）、`slice_pattern_internal_events`（切片模式合成受限内建内部事件）。
- 以上夹具的输出文本仅作静态核对记录，本次局部验证未运行测试驱动或原生程序；模型以命名函数、`checkProgram` 结果和独立 `Authorized` 证明对应这些规则。

### 9.5 结论层级、未覆盖范围与后续交接

`accepted_authorized` 的结论是该精简模型内的条件定理：对任意图 `g` 和精简程序 `p`（良构性仅用于独立的包身份引理），若 `checkProgram` 返回 `.accepted`，则 `Authorized` 的受限、可见性、FFI、声明、导入、派生、泛型调用定义体对应和内部事件条件全部成立；检查失败返回首个阶段/单元/位置/原因，受限预检的任意单元列表首错定理 `checkRestrictedUnits_first` 与正反例的精确拒绝结果均在局部 Lean 检查中验证。该结论不声称编译器等价、解析器/类型检查器正确性或运行时内存安全。

未覆盖或作为外部前提的事项：

- 词法/解析、未知拼写拒绝、宏/传播展开到实际 AST、完整类型推断、重载与 trait 选择、ABI 类型分类、布局/常量求值、源码到精简程序的投影忠实性；模型只假设引用已指向真实声明、C 类型种类已判定，类型/解析错误不属于本模型证明。
- 清单、包图与已编译产物的真实性；`PackageMap` 同名冲突的 AX007 与编译器内部断言是不同检查层，模型以 `WellFormed` 引理和反例区分；`ffi`/`allow_restricted` 的最终来源仍由构建/清单信任方提供。`preludeEntries` 以固定 `LocKey × symbolName` 整数编码抽象 `imports.an` 的 13 项 std 条目；std 包名/模块位置编码与源码投影的对应由外部前提保证。
- 运行时指针范围、fat 步进、地址回绕、切片范围和执行时错误 S001/S002/S004，由后续 B/D/E/F 工作项负责；本模块不修改 `Core`、`Stdlib`、`Analysis`、原生编译器、清单、测试夹具或构建配置，也不减弱既有证明范围。
- 包装函数内部是否按预期初始化、`Read`/回调是否写满缓冲、`@assume_init`/`unsafe` 责任和 FFI 外部 C 内存有效性，属于 D/E/F 的契约与后续验证；本模块只证明 A 侧的源码权限归属与授予边界。

交接：`B`/`D` 使用 §9.4 的切片路径与合成事件清单核对指针范围检查；`D` 使用 30 项内建和 FFI 判定表；`E` 使用公开包装、包内调用与回调的归属/可见性结论；`F` 使用 `Authorized`/`accepted_authorized` 的投影假设边界。任何新的合成受限路径、公开接口或清单权限语义变化都需重新审查本模型；后续工作项需要各自的授权与验证范围。

### 9.6 构建记录

在 `proof/` 内已执行 `lake env lean YianSafety/Authority/Permission.lean`，并通过文件作用域的 `#check`/`#print axioms` 检查；`lake build YianSafety` 构建通过（41 jobs，无警告，退出码 0）。入口 `proof/YianSafety.lean` 仅追加一行 `import YianSafety.Authority.Permission`。从入口或直接导入 `YianSafety.Authority.Permission` 后，`YianSafety.accepted_authorized` 均不可见（仅报 `unknownIdentifier`），旧入口 `memory_safety` 仍可检查且公理为 `[propext, Classical.choice, Quot.sound]`。
