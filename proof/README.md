# YIAN 内存安全形式化

`YianSafety` 是用于建模 YIAN [内存安全机制](../docs/security.md) 的 Lean 4 库。
通过 [YianSafety.lean](YianSafety.lean) 统一导入整个库。所有公开声明都位于 `YianSafety` 命名空间。

| 目录 | 职责 | 模块 |
| --- | --- | --- |
| [Core](YianSafety/Core/) | 定义内存模型，证明每一步操作和有限执行轨迹的安全性 | [Lifetime](YianSafety/Core/Lifetime.lean) → [View](YianSafety/Core/View.lean) → [Semantics](YianSafety/Core/Semantics.lean) → [Invariant](YianSafety/Core/Invariant.lean) → [Safety](YianSafety/Core/Safety.lean) |
| [Stdlib](YianSafety/Stdlib/) | 证明切片、Vec、String 和 Read 的局部契约 | [SliceContracts](YianSafety/Stdlib/SliceContracts.lean)、Vec 拆分模块 [Initialization](YianSafety/Stdlib/Initialization.lean) → [ReadContracts](YianSafety/Stdlib/ReadContracts.lean)，[Vec.Basic](YianSafety/Stdlib/Vec/Basic.lean) → [Vec.Allocation](YianSafety/Stdlib/Vec/Allocation.lean) → [Vec.Operations](YianSafety/Stdlib/Vec/Operations.lean) → [Vec.Bulk](YianSafety/Stdlib/Vec/Bulk.lean) → [Vec.Append](YianSafety/Stdlib/Vec/Append.lean)，[StringContracts](YianSafety/Stdlib/StringContracts.lean)，入口 [VecContracts](YianSafety/Stdlib/VecContracts.lean) |
| [Analysis](YianSafety/Analysis/) | 分析 Live 检查的复用条件和指针元数据的必要性 | [LiveReuse](YianSafety/Analysis/LiveReuse.lean)、[Metadata](YianSafety/Analysis/Metadata.lean) |
| [Authority](YianSafety/Authority/) | 前端包归属、受限预检、声明可见性、FFI 与派生/内部生成权限边界 | [Permission](YianSafety/Authority/Permission.lean)（全部声明为 `private`，在声明文件作用域核查） |
| [Provenance](YianSafety/Provenance/) | 普通指针的产生、传播、来源回溯、范围边界与撤销后缀 | [Closure](YianSafety/Provenance/Closure.lean)（全部声明为 `private`，在声明文件作用域核查） |

阅读核心证明时可按箭头顺序从 `Lifetime` 开始。`Stdlib`、`Analysis`、`Authority` 和 `Provenance` 下的声明均为 `private`，在各自声明文件内用 `#check` 核查；`VecContracts` 保留原入口文件并转发 `Core.Safety` 的公开接口。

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

`Stdlib`、`Analysis`、`Authority` 与 `Provenance` 下的声明均为私有，在各自声明文件内核查。所有定理只使用
无公理或 Lean 标准逻辑公理 `propext`、`Classical.choice`、`Quot.sound` 的子集，不使用
`sorry`、`admit`、`native_decide` 或自定义公理；`memory_safety` 依赖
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
| `YianSafety.Provenance.Closure` | `StaticGrant`/`GrantShape`、`CatalogInitial`、`ResolvedOp`、`HistoryStep`/`RevTrace`、`TempOrigin`/`CellOrigin`/`RootOrigin`、`Occurrence`/`SourceStep`/`SourceChain`、`ProvenanceInv`；`trace_provenance`、`temp_origin_chain`、`sourceChain_monotone`、`trace_pointer_root`、`trace_storage_origin`、`read_step_origin`、`write_then_read_succeeds`、`initial_write_read_derivation`、`initial_allocation_derivation_nonempty`、`copy_list_executes`、`component_copy_executes`、`trusted_fragment_outputs`、`moveResult_roundtrip`、`released_token_never_live`、`exited_frame_never_live`、`dead_token_operations_terminate` |

其中 `Inv` 包含对象身份唯一、临时值与存储中指针的来源、类型化存储单元归属与载荷来源、
锁帧/键约束、活动记录与凭据对应、活动区间隔离、历史堆/帧键上界以及非活动堆键严格落后
当前槽键。历史对象表、活动表与快照仅用于证明；运行时可见的 `Step` 检查不查询历史表。

`Stdlib` 拆分模块的主要职责如下（均为私有声明，在声明文件内检查）：

| 模块 | 主要定义与定理 |
| --- | --- |
| `YianSafety.Stdlib.Initialization` | `SlotMemory`、槽位读写与轮次不变量、`BufferLayout` 与写入保持 |
| `YianSafety.Stdlib.ReadContracts` | `ReadResult`、`CallbackEvent`、`TraceRuns`、`CallbackRun`、`ReadLoopRuns`、回调边界与轮次不变量 |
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
- `ProvenanceInv` 另以 `CatalogInitial` 固定初始静态授权目录：初始锁为 `initialLocks`、帧为空、存储为 `emptyStorage`、对象全为静态登记且底层注册态满足 `Inv`，`values` 必须由目录中的 `GrantShape` 生成并经 `grantValues_preserves_inv` 建立 `Inv`；`GrantShape.toView?` 对完整指针独立检查 `offset`/`extent` 位宽、授权区间、`base + offset` 与 `base + extent` 的 64 位可表示性。空目录与 `initialState` 兼容，非空目录只由 `catalog_initial_exists_of_base` 构造，不把静态目录声称为 `Core.Reachable`；从 `initialState` 出发的成功迹通过 `revTrace_reachable` 投影到 `Core.Reachable`。历史记录 `ResolvedOp` 要求每个指针操作数由前态 `values` 的某个位置选出，标量字面量不引入来源；`TempOrigin`/`CellOrigin` 的复制、移动、派生与指针写入把父位置绑定到该步记录的 `HistoryStep.inputs`。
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

以下不在 5 模块 `memory_safety` 的数学结论内，不能由 `memory_safety` 单独推出；`SliceContracts`、`LiveReuse`、Vec 拆分模块（`Initialization`、`ReadContracts`、`Vec.Basic`、`Vec.Allocation`、`Vec.Operations`、`Vec.Bulk`、`Vec.Append`、`StringContracts`、入口 `VecContracts`）与 `Metadata` 只提供各自文件内的局部模型/契约定理与条件证明，仍不证明原生实现或全标准库安全：

- 原生实现、LLVM/C 位向量语义与机器码等价性；本库与源码的对应为静态核对，未运行或验证
  原生程序。
- 初始指针/布局可信性、分配器地址对齐与物理隔离的实现正确性；库内只能使用上述显式契约
  与 `FreshOrigin` 前提。
- 零大小元素的存取、任意字节重解释、并发、raw 模式、FFI、受限原语、批量复制、检查消除、
  完整源码类型检查与前端类型健全性。
- 运行时初始化状态跟踪（`Vec` 的 `advance_len` 等上层逻辑）、对象比较/求差等未建模操作。
- `Provenance.Closure` 未证明原生编译器把源码投射为精简 `State`/`Op`/`Step` 的忠实性：初始授权目录的真实性、`borrow_arguments` 的分量扁平化、宏/派生生成、ABI 布局、FFI/raw 以及指针比较的跨对象行为由 §10 的源码对应与外部假设承担；`FragmentContract` 对无法展开的外部调用不提供通过构造器。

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
| E2 | 通用 `stepOK_of_conditions`、`stepOK_fitsOffset32`、`inBounds_at_extent_empty`、`inBounds_at_extent_nonempty_fails`、`inBounds_fails_of_offset_gt_extent`、`fullPointer_reference_fails_of_offset_gt_extent`、`fullPointer_field_fails_of_offset_gt_extent`、`fullPointer_empty_slice_fails_of_offset_gt_extent`、`fullPointerToReference_bounds`、`fullPointerToSlice_bounds`、`sliceToReference_empty_fails`；任意正步长、可表示偏移与 64 位地址下，末尾偏移不能形成引用或字段、越末尾连空切片也被拒绝（形成末端空切片时不能转引用），回退后的读写仍需有效凭据和完整跨度 |
| E3 | `unique_delete_root`、`delete_nonroot_fails`、`slice_delete_requires_zero_start`、`release_nonroot_fails`、`release_after_release_fails`、`e3_alias_release_fails`；根部短切片/首元素引用可释放，内部切片与同凭据重复释放终止 |

E1–E3 的完整多步 `Run` 轨迹（包含成功初始化前缀、同址同槽复用及从最近成功前缀重新开始
的失败分支）；库内 `memory_safety_nonempty` 构造一次成功 `allocHeap`
的非空安全轨迹，E1–E3 局部性质由表中定理组合。

### 4.4 结论级别

本库达到**主目标**级别（统一模型中的整体安全）：统一的 `State`/`Step`/`Run` 模型上给出
V1 时间安全、V2 空间安全、V3 释放安全与 V4 前提闭合的定理链，并由 `memory_safety` 覆盖
所有从合法初态出发的有限执行轨迹；E1–E3 的局部证据在同一模型中展示（完整轨迹实例见
4.3 说明）；操作规则完备且 `memory_safety_nonempty` 给出非空安全轨迹；全库公理审计通过。
冲刺级语言与类型化指令扩展不在本库范围内。


### 4.5 指针来源封闭性覆盖

`Provenance.Closure` 在同一 `State`/`Step`/`Outcome`/`Effect` 上增加成功事件历史
`HistoryStep` 与单一的成功迹 `RevTrace`（最新步在前），前缀/片段共享同一组合机制，不另设状态或检查规则：

| 需求 | 来源模型与结论 | 主要定理 |
| --- | --- | --- |
| R001 | `CatalogInitial` 固定初始授权，`GrantShape.toView?` 检查表示位宽、授权区间及 `base + offset`/`base + extent` 地址；`ResolvedOp` 只从前态值位置选择指针操作数，标量不引入来源；所有成功操作投影为同一前后状态的 `Core.Step`，解析失败不生成有效事件；从 `initialState` 的迹投影到 `Core.Reachable` | `selected_pointer_available`、`resolved_operands_available`、`grant_pointer_address_fits`、`trace_event_core_step`、`provenance_initial`、`revTrace_reachable` |
| R002 | 临时位置和存储单元分别沿 `TempOrigin`/`CellOrigin` 回溯源到目录授权或规范分配结果；复制、移动、派生和指针写入的父位置绑定到实际事件 `step.inputs`，写入载荷追到该次写入选中的输入，读取追到读前最近仍生效的存储单元；任意分量平面选择按原快照执行复制，缺少分量不能完成；合法分配后的写读见证与标准初态非空推导存在 | `provenance_preserves_step`、`trace_provenance`、`trace_pointer_origin`、`trace_storage_origin`、`cell_origin_pointer_payload_traced`、`read_step_origin`、`write_read_conditions_have_instance`、`initial_allocation_derivation_nonempty`、`copy_list_executes`、`component_missing_cannot_execute`、`component_copy_executes` |
| R003 | 实际传播事件构成 `SourceStep`/`SourceChain`；任意祖先到后代的来源子链保持 origin/token 与 `Within`；允许可表示越界移动、恰在末尾形成空切片并拒绝转换，越末尾拒绝全部构造，往返恢复范围和访问条件 | `sourceStep_monotone`、`sourceChain_monotone`、`temp_origin_chain`、`cell_origin_value_chain`、`move_edge_chain`、`derive_edge_chain`、`sameChain_trans`、`moveResult_exists_of_conditions`、`moveResult_roundtrip`、`fullPointerToSlice_at_extent_empty`、`fullPointer_past_extent_fails`、`slice_empty_reference_fails` |
| R004 | 堆释放和栈帧退出后，沿任意后续后缀旧凭据永不 live；旧凭据的读、写、释放均终止且无效果/后继，而已复制的旧视图仍可移动或复制 | `released_token_never_live`、`exited_frame_never_live`、`frameSuffix_retired`、`dead_token_rejects_success_ops`、`dead_token_operations_terminate`、`released_old_view_moves_with_dead_token`、`released_old_copy_succeeds` |
| R005 | 复用 Core 的 `State`/`Step`/`Inv`/`pointerAvailable`，新增模块全为私有，入口仅导入；可信片段必须给出实际输入位置、展开迹、每步合法操作数约束和显式输出定位 | `FragmentContract`、`OperandsAllowedList`、`StepOperandsAllowed`、`fragment_step_operand_allowed`、`trusted_fragment_outputs`、`fragment_attaches`、`revTrace_append`、`revTrace_drop`、`trace_provenance`；公开入口检查见 §1 |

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

下表按当前源码路径列出操作、检查顺序与失败码、调用范围/权限、对应声明、前提与保证方以及未覆盖条件。`Stdlib` 和 `Analysis` 下的声明均为 `private`。Vec 证明已按职责拆分到 `Initialization`、`ReadContracts`、`Vec.Basic`、`Vec.Allocation`、`Vec.Operations`、`Vec.Bulk`、`Vec.Append`、`StringContracts` 与入口 `VecContracts`；表中的声明应在声明所在文件内用 `#check` 核查。

| 操作 / 入口 | 源码路径与检查 | 调用范围与权限 | 本地证明 | 前提与保证方 | 未验证 / 边界 |
| --- | --- | --- | --- | --- | --- |
| `s[lo..hi]`（`Index<Range<u64>>` 库路径） | `lib/src/core/slice.an:241-250`：先 `start > end ∨ end > len`→`S001`；`self.ptr()` 的 `SliceGetPtr`→`R001`；指针加偏移→`S004`；`@slice_from_parts`→`R001` 后 `S004`。**实际直接切片范围语法**在 `yianc/src/analysis/lowering/pointers.an:130-145` 对 `Slice`+u64 范围直接返回 `Builtin(SliceRange)`，明确跳过 `Index`；该库 `impl` 只在绕过该直降的 trait 分派/间接泛型调用中才可能被选中（当前仓库未检索到这类生产触发点） | `impl<T> Index<Range<u64>> for T[]` 公开；`@slice_from_parts` 属受限原语，只有清单 `allow_restricted = true` 的包（`lib/package.anx` 的 `std`）得到 `E501` 资格；普通包源码调用受限原语报 `E501`，与包内可见性分开 | `SliceContracts.sliceRangeShape_ok`、`sliceRangeShape_bounds_fails`、`sliceRangeShape_parentExtent_fails`、`sliceRangeShape_error_not_ok`、`sliceRangeShape_iff_subSlice`、`sliceGetPtr_succeeds`、`sliceFromPartsChecked_result`、`sliceFromPartsChecked_succeeds`、`sliceFromPartsChecked_parentExtent_fails`、`sliceFromPartsChecked_pointerSpan_fails` | 父 `View.slice` 的 `authorized` 提供来源与范围；`SliceGetPtr` 的 `R001` 上界 `length ≤ FAT_MAX_EXTENT_BYTES / stride`；地址端点 `addressFits64`；编译器/运行时检查为实现契约。对照 `subSlice` 的共同输入域为父长度满足上界；示例 `sliceFromPartsChecked_succeeds`/`sliceFromPartsChecked_pointerSpan_fails`、`sliceRangeShape_parentExtent_fails`、`sliceFromPartsShape_overflow_fails` | 未证明全部 lowering 分派、raw 指针模式、ZST、FFI 与原生运行；直接切片语法不由该 `impl` 触发，不能把 `SliceRange` 内建路径的结论混入此实现的触发点 |

| `s[lo..hi]`（编译器 `SliceRange` 内建） | **实际触发点**：`lib/src/core/path.an:29,40,50,73,79,88`、`lib/src/core/str.an:592`、`tests/safety/fat_range_reverse_slice.an:5`、`tests/safety/del_range_slice.an` 等 `Slice`（或 `str` 内层字节切片）范围表达式；`yianc/src/analysis/lowering/pointers.an:130-145` 生成 `Builtin(SliceRange)`；`cfg/passes/activation.an:286`、`yianc/src/codegen/llvm/builtins.an:103-136` 执行 `S001` 顺序/上界、64 位字节端点 `checked_byte_extent(..., 0xFFFFFFFFFFFFFFFF, "S001")`、基址回绕 `S001`，`make_view` 继承同一锁字 | 由编译器从切片范围访问生成；普通切片范围访问走该路径；构造处不查 live | `SliceContracts.builtinSliceRange_checks`、`builtinSliceRange_iff_subSlice`、`builtinSliceRange_view`、`derived_slice_first_live_check`、`derived_slice_read_needs_live` | 父 slice `authorized`；失败路径均 `S001`；成功形状与 `subSlice` 相同（`start+lo*stride`、长度 `hi-lo`）并保留 origin/token；内建本身不查 live 且保留同一锁字；直接下标访问 `s[i]` 走 `analysis/lowering/pointers.an:134` 的 `SliceAccess` 分支，`codegen/lowering/expression.an:276-279` 生成对地址的 `Read`，地址 lowering（`:359-370`）生成 `SliceGetPtr`（继承锁字；`activation.an:287-293`/`llvm/builtins.an:137-149` 的 `R001` ByteExtent）、`SliceGetLen`、`IndexAddress`（`activation.an:329-336` 的 ByteExtent/IndexOffset）；`cfg/passes/checks.an:77-79` 在 `IndexAddress` 基址上插入首个 `SafetyCheck.Live`，`llvm/pointer/checks.an:9` 经 `check_live` 以 `S002` 检查；`Read` 地址（`checks.an:55-57`）再有 Live/AccessBounds。模型 `derived_slice_read_needs_live` 对任意 `state.locks=locks` 证明无 live 时不存在成功 `Step.read_ok`/`write_ok` | 内建本身不做 live 检查；`sliceToReference` 是另一处早期 `sliceViewCheck` 检查；未证明 JIT/LLVM 实现与模型等价；`str` 自身 `Index<Range>` 路径（`str.an:579-592`）先检查边界/字符边界再调用 `bytes[range]` 触发本内建 |

| `View.subSlice`（派生切片模型） | `proof/YianSafety/Core/View.lean` 的 `subSlice`/`subSlice_within_parent`/`sliceToReference`；对应上述真实切片范围与 `str` 路径 | 纯视图派生；`subSlice` 不接收 `Locks`，不能成为活性证据；`sliceToReference` 检查 `sliceViewCheck`（含 `live`）；模型侧 `subSlice` 不检查 live，真实 `s[i]` 直接下标读通过 `SliceAccess` 的 `SliceGetPtr`/`IndexAddress`/`Read` 路径在 `cfg/passes/checks.an` 插入 `Live`（见上行），不是标准库 `Index<Range>`/`Index<u64>` 调用；`*p` 解引用由 `Step.read_ok`/`Step.write_ok` 的 `accessOK` 要求 live | `subSlice_result`、`subSlice_succeeds_of_range`、`subSlice_not_live`、`SliceContracts.derived_slice_first_live_check`、`derived_slice_read_needs_live`、`sliceToReference_empty_fails` | 父视图 `Within ... userRange`、子区间 `lo≤hi≤length`、地址 `origin.base+start+hi*stride` 可表示；`derived_slice_read_needs_live` 对任意 `state.locks = locks` 证明 token 不 live 时不存在成功 `read`/`write` Step | 空尾合法但不等于可解引用；失效凭据派生后 token 不变，`live` 仍为假，不能恢复；模型未证明完整编译器下所有下标 lowering |

| `SliceGetPtr`（`self.ptr()`） | `lib/src/core/slice.an:16-25` 经 lowering `builtins.an:137-147`：先把 `length * stride` 按 `R001` 检查，再生成零偏移完整指针，`extent=length*stride` | 仅编译器/库内部 lowering 的 `@slice_get_ptr`；受限原语资格沿用包权限 | `SliceContracts.sliceGetLen_on_slice`、`sliceGetPtr_succeeds`、`sliceGetPtr_parentExtent_fails`、`sliceGetPtr_succeeds` | `View.slice` 的 `authorized` 保证字节范围；`R001` 保证 32 位 extent 上界；结果字段 `offset=0` | `SliceGetPtr` 自身不做 64 位地址回绕检查，地址由后续指针算术/访问检查 |
| `@slice_from_parts(ptr,len)` | `yianc/src/analysis/lowering/builtins.an:242-249`、`yianc/src/codegen/llvm/builtins.an:86-100`、`cfg/passes/activation.an:279-284`：先 `ByteExtent` `R001`，后 `ViewParts` 校验 span 与 64 位地址 `S004` | `@` 受限内建；`std`/`allow_restricted=true` 包可调用；普通单文件包报 `E501` | `SliceContracts.sliceFromPartsChecked_result`、`sliceFromPartsChecked_succeeds`、`sliceFromPartsChecked_parentExtent_fails`、`sliceFromPartsChecked_pointerSpan_fails` | 完整指针的来源/范围由 `View`/`FatPtr.authorized` 提供；`R001` 先于 `S004`；成功结果带新 slice 授权 | 零大小/原始指针模式未建模；直接调用缺父指针范围时仍须完成全部检查 |
| `*p`、第二次读取 / Live 复用 | `yianc/src/codegen/cfg/passes/eliminate.an` 的 `word_of`、`word_inner`、`reaching_loads`、`stable_locals`、`intersect`/`merge_states`、`simulate_block`、`apply_effects`、`apply_block_decisions`；`docs/security.md §12.10`；读写锁保持 `YianSafety/Core/Invariant.lean:read_live_iff`、`write_live_iff` | `Live` 检查由每个胖指针解引用生成；`AccessBounds`、索引、视图、非空、拷贝及 raw 模式检查不参与 live 复用 | `LiveReuse.read_skip_equiv_of_live`、`read_second_same_credential_ok`、`read_retained_fails_without_live`、`read_spatial_failure_survives`、`rwSeq_preserves_live`、`rwSeq_live_of_live`、`rwSeq_factSound`、`retain_fact_sound`、`diamond_joined_fact_sound`、`exit_frame_kills_credential`、`scope_exit_removes_witness`、`first_check_failure_is_retained` | 保留检查与同一 word 凭据；直线读写经 `Step.read_ok`/`Step.write_ok` 保持锁表与 `FactSound`（由 `rwSeq_factSound` 推导），分支使用点活性由入口保留表和两条 `RWSeq` 状态转移推出而非假定分支 `FactSound`；实际 `exitFrame` 由 `exit_frame_kills_credential` 对应失效帧；空间/宽度检查独立保留；`same_address_reload_differs` 证明地址相同不能替代凭据相等 | 循环外提、全 CFG 固定点、迭代上限、词值/stable/loads 实现、LLVM 生成均未纳入；共享帧凭据不等于共享边界；已知调用摘要需单独信任；源码 `intersect` 跳过 `None` 前驱状态（L-01）；`ScopeExit` 只删除对应 frame word，模型未宣称其他仍引用该 frame token 的 word 自动失效 |

| 分支汇合与事实失效 | `eliminate.an:139-232`（intersect/merge）、`413-430`（operation_kills/apply_effects）、`689-761`（simulate_block）；`docs/security.md §12.10` | CFG 优化通道，仅在安全准备完成后运行；不删除非 live 检查 | `LiveReuse.joinTwo_has_same_witness`、`joinTwo_drops_single_witness`、`joinTwo_drops_different_witness`、`join_sound`、`diamond_joined_fact_sound`、`apply_scope_exit_sound`（无额外 frame 无见证前提）、`apply_delete_clears`、`apply_realloc_clears`、`apply_unknown_call_clears`、`apply_dynamic_call_clears`、`apply_scope_exit_removes_frame`、`invalidation_transitions`、`decide_omitted_has_sound_witness` | 相同 `CheckLocation` 见证必须在每个前驱成立；`Delete`/`Realloc`/未知调用/动态调用清空表；`ScopeExit` 只移除对应 `WordKey.Frame(scope)`，有见证的帧也同样移除并由 `apply_scope_exit_sound` 保持其余事实 sound；`exitFrame` 实参由 `exitFrame_old_not_live` 杀死；已知调用摘要可靠性是独立前提 | 模型未包含 `Invoke` 全部分支、循环、调用图不动点；源 `intersect` 对无状态前驱的处理与模型条件不同（L-01）；来源证明仍不作为运行时免费数据；`apply_scope_exit_sound` 固定 `resolve` 与 `locks`，仅证明移除对应 frame word 后事实 sound，未证明 `exitFrame` 改变锁表后其余别名或其他 word 仍有效（需对每个锁表转移单独用 `rwSeq_factSound`/重新检查） |

| `v.push(x)` | `lib/src/core/vec.an:61-65`、`358-373`（`prepare_slot`/`double`）；`@sizeof<T>` 决定 stride；`prepare_slot` 在 `len==cap` 时 `resize` 并检查容量字节上界 `R001` | `pub fn`；`Vec` 公开 API；元素 `T` 任意（模型要求正步长、布局前提） | `Vec.Operations.PushStep`（inPlace/grown）、`push_step_preserves_inv`、`push_slot_preserves_inv`、`push_step_len`、`push_then_pop_lengths`；`Vec.Allocation.AllocateResult`、`ResizeResult`、`GrowResult`、`ReserveStep`、`reserve_step_inv`、`no_growth_reserve_is_identity`、`reserve_step_storage_outside`、`reserve_step_preserves_independent_source`、`reserve_step_preserves_independent_source_cell`、`resize_result_preserves_independent_source`、`resize_result_preserves_independent_source_cell`、`ReleaseResult`、`releaseSequence`、`release_old_token_retired`、`release_old_alias_fails`、`allocate_result_inv`、`resize_result_inv`、`grow_result_preserves_outside`、`grow_result_prefix`；`VecContracts` 入口：`firstAppendAllocate`、`firstAppendReserveStep`、`first_append_with_independent_buffer` | 首分配与替换分配分开：`AllocateResult` 从 cap=0 dangling 经 `issue` 得新堆 token，不要求全局 storage 为空；`ResizeResult` 要求 `newTokenNe : new.token ≠ old.token`、实际 `issue`/`release` 序列、`resize_new_token_live`、`resize_old_token_retired`、`oldCellsCleared` 仅对 `i < old.mem.cap` 的旧分配槽清除、旧前缀 cell 内容相等（`prefixValues`）；`AllocateResult`/`ResizeResult` 的 `preservesOutside` 约束旧/新分配槽地址之外的 storage 不变；`resize_old_alias_fails` 返回旧 `storage=none ∧ ¬live new.locks old.token`；`ReserveStep` 将无需扩容/扩容建成操作转移，`no_growth_reserve_is_identity` 由转移证明状态/storage/token/可读性不变；`reserve_step_preserves_independent_source(_cell)` 与 `resize_result_preserves_independent_source(_cell)` 证明在共享存储且源与新旧分配均不相交时，reserve 前可读的源槽在操作后仍存有同一单元（含已有容量扩容）。该结论不涵盖任意指针的活性；`firstAppendAllocate`/`firstAppendReserveStep`/`first_append_with_independent_buffer` 给出共享存储具体例：空 Vec（cap=0/len=0）与地址 0 已写一字节的独立缓冲，首次 `issue` 分配、reserve 1 后保留源单元并追加长度 1、内容为该字节；`ReleaseResult` 含实际 `release` 锁转移，`release_old_alias_fails` 证明旧别名存储清除且旧 token 不 live；`push` 调用前 `VecInv`、容量/宽度/来源；`ResizeResult` 的 `allocationSequence` 对应 `reallocate_fat` 先新分配再复制再释放旧对象 | 未证明实际 allocator 函数与新 state 的具体生成（`ResizeResult`/`AllocateResult` 仍是关系契约，其 `preservesOutside`/`oldCellsCleared` 为契约字段；`allocationSequence` 以现有 `issue`/`release` 方程约束，未从 ribs 全部失败路径建模 R002/池耗尽）；对齐/填充字节、ZST/stride 0、析构/移动语义未验证 |

| `v.as_slice()` | `vec.an:56-58`：`@slice_from_parts(self.ptr(), self.raw_vec.len)`；`vec.ptr()` 处理 ZST/非 ZST | `pub fn`；普通切片类型 `T[]`；调用者之后访问切片受切片/引用检查约束 | `Vec.Operations.as_slice_view_exists`、`Vec.Operations.SliceReadable`、`Vec.Operations.pop_keeps_old_slice_readable`、`Vec.Operations.pop_old_last_still_readable`、`SliceContracts.derived_slice_read_needs_live` | `VecInv` 给出 layout/来源和 `len≤cap`；`View.slice origin token stride 0 len auth` 的授权范围由 `origin.requested = cap*stride` 推出；首次实际读取的 live 检查由 `derived_slice_read_needs_live`/`Step.read_ok` 所需 `accessOK` 承担 | 只证明构造形状与来源，未证明后续所有切片访问路径与 ZST；与 T002/T003 的 `SliceRange`/`subSlice` 对应是模型条件结论 |

| `v.spare(n)`、`v.advance_len(n)`（包内写/公布） | `vec.an:181-192`；唯一生产调用 `lib/src/core/string.an:87,103`（`String.push`）；拒绝夹具 `tests/basic/std/core/vec/{spare_denied,advance_len_denied}.err.an`，期望 `tests/output/basic/std/core/vec/*.ans` 报 `E399 method ... only visible within its defining package` | `pub(package)`：仅 `std` 包内模块可调用；`lib/package.anx` 声明 `allow_restricted=true` 与 `ffi=true`；包外直接调用编译失败 `E399`，作用域/权限不能证明初始化 | `Vec.Allocation.ReserveStep`、`Vec.Allocation.reserve_step_inv`、`Vec.Allocation.reserve_step_prefix`、`Vec.Operations.spare_result_of_reserve`、`Vec.Operations.SpareResult`、`Vec.Operations.advanceLen_preserves_inv`、`Vec.Operations.advanceLen_inv_implies_capacity`、`Vec.Operations.advance_without_write_breaks_inv`、`Vec.StringContracts.writeRange_spec`（`.shape`/`.inv`/`.readable`）、`writeRange_objects`、`writeRange_cap`、`writeRange_stride_owner`、`writeRange_written`、`writeRange_len`、`writeRange_base`、`writeRange_slotAddr`、`writeRange_storage_at`（原前提投影）、`writeRange_preserves_inv`、`writeRange_readable`、`Vec.StringContracts.string_push_from_code`、`Vec.StringContracts.string_push_composed` | `SpareResult` 由 `ReserveStep` 构造（`spare_result_of_reserve`），`pointerAddr = after.mem.slotAddr after.len`，token/owner 均取自 reserve 后状态；无需扩容由 `ReserveStep.noGrowth`/`no_growth_reserve_is_identity` 证明状态、storage、token 与旧可读性不变，扩容走 `GrowResult`；写满 `[old_len, old_len+n)` 后 `advance_len` 只增加长度，`string_push_from_code` 由 `stringPushLen code` 推出 1–4 分支并用 `string_push_spec` 完成写入/公布组合；`writeRange_storage_at` 定位写入地址 | 实际 reserve/allocator 函数未从源码构造（`ReserveStep` 是转移契约）；`writeRange` owner/值来源由模型前提给出 |

| `String.push(c)` | `lib/src/core/string.an:73-104`：按 `code` 选择 `n=1..4`，`spare(n)` 一次预留，分支写入 `p[0..n-1]`，最后 `advance_len(n)` | `pub fn`；`String` 持有 `Vec<u8>`；调用者只看到 `str` 不变量 | `Vec.StringContracts.stringPushLen`、`string_push_code_range`、`string_push_spec`、`string_push_from_code`、`string_push_composed`、`string_push_n_branch`、`writeRange_spec`；`Vec.Allocation.ReserveStep`；`Vec.Operations.spare_result_of_reserve`、`advanceLen_preserves_inv`、`advance_without_write_breaks_inv` | `string_push_composed` 从 `VecInv before` 与 `ReserveStep before reserved (stringPushLen code)` 出发，经 `spare_result_of_reserve` 导出 `SpareResult`/返回指针（`sp.pointerAddr = reserved.mem.slotAddr reserved.len`、token/owner 对应 reserve 后状态），不从调用点直接假设容量或 `VecInv reserved`；`stringPushLen` 从 code 分支推出 1≤n≤4；分支写入 `writeRange` 实际连续写入并置 written，`writeRange_storage_at` 证明写入单元格位于 `sp.pointerAddr + j * reserved.mem.stride` 且内容为 `bytes j`；最后 `advanceLen`；`VecInv`、容量 `len+n≤cap`、字节宽度 1 与 `ValueSourced` 先于公布；先写后 `advance_len` | 未证明 UTF-8 编码正确性、写入字节的数值编码、实际 `reserve`/分配器函数行为；`ReserveStep` 是模型转移契约；分支重排/其他写入缺失时不能套用 |

| `v.pop()` | `vec.an:91-99`：`len==0` 返回 None；否则先 `len -= 1`，再从旧末项读取 `*end` | `pub fn` | `Vec.Operations.pop_nonempty_result`（本行以下 pop 结论均在 `Vec.Operations`）、`pop_empty_none`、`pop_nonempty_result`、`pop_keeps_old_slice_readable`、`pop_old_last_still_readable` | `VecInv`、`len>0`：新长度前缀仍初始化；旧末项在物理存储中仍可按初始化事实读取；`popVec` 长度公布与读取顺序体现在 `popVec` 更新长度后读索引 | 未建模元素 Drop/析构；`Value` 仅宽度/视图来源；旧切片读取依赖底层分配未释放/未重分配，不是独立有效证明 |
| `v.extend_from_slice(slice)` | `vec.an:135-151`：注释要求源不指向目标（`reserve` 可能移动），`count==0` 返回；`reserve(count)`；逐元素 `Clone` 或按位复制后 `push` | `pub fn`；元素 `T` 可 `Clone` 或按位复制；切片来源由调用者提供 | `Vec.Append.ExtendSetup`、`extend_spec_requires_independent_source`、`overlapping_source_cannot_use_extend_spec`、`overlapping_old_target_cannot_use_extend_spec`、`appendFrom`、`appendFrom_step_some`、`appendFrom_shape`、`appendFrom_spec`、`appendFrom_old_prefix`、`extend_from_slice_contract`、`extend_spec_zero_count_keeps_length`、`extend_spec_new_values_sourced`（均在 `Vec.Append`）；`ReadContracts.ReadLoopRuns`、`readLoopRuns_round_facts`、`readLoopRuns_appended_from_round`、`readLoopRuns_bufferLayout`、`readLoopRuns_cap_same`、`readLoopRuns_rounds_bufferLayout`；`VecContracts` 入口：`callbackSource`、`callbackSource_inv`、`callbackSource_readSlotValue`、`callbackSource_value_width`、`cellContentAt`、`callbackValues`、`extend_from_callback_round`、`first_append_with_independent_buffer`；`Vec.Allocation.reserve_step_preserves_independent_source_cell` | `ExtendSetup` 只列输入：目标/源/预留后状态 `VecInv`、`count≤source.len`、`reserved.len=target.len`、容量、源与预留后及目标旧区域均不相交（`sourceDisjoint`/`sourceDisjointOld`）、`oldPrefixReserved`、`sourceValues`、`sourceWidth`、`sourceSourced`；`appendFrom` 递归读取源内容并逐槽 `writeVecSlot` 写入、最后更新 len；由引理推导结果 `VecInv`、长度、旧前缀内容保持、新槽内容等于源 cell 内容、目标范围外 storage 保持。`extend_from_callback_round` 增加共享存储前提 `hsharedStorage : target.mem.state.storage = r.after.state.storage`，从 `CallbackRun.after` + `thisCallFresh` + `BufferLayout` 构造 `callbackSource`/`callbackValues`，验证 `VecInv source`、源槽值/宽度/来源，接入 `ReserveStep` 并调用 `extend_from_slice_contract`，得出每个追加 cell 的内容等于该回调 trace 的 `lastWriteValue` 且索引在本轮 `wrote`，同时证明 `reserved` 与最终 `result` 在 `r.after.slotAddr j` 保留源单元存储；`first_append_with_independent_buffer` 给出空 Vec、独立缓冲一字节与首次追加 1 的具体例；`ReadLoopRuns` 的有限多轮组合保持 buffer layout/cap，逐轮追加取自该轮写入 | 实际 `reserve` 移动、Clone 回调与 allocator 行为未从真实 `Vec` 字节指针构造；`extend_from_callback_round` 的 `hscalar` 前提要求回调新增字节是标量 u8 值；元素析构、零大小元素、padding、FFI 未验证；源引用旧目标的别名由 `sourceDisjointOld` 排除；共享关系仅为 storage 投影相等，不证明完整原生状态/锁表等价 |

| `v.swap_remove/insert/remove` 及批量搬移 | `vec.an:103-129`、`310-317`（`move_bytes`/`@ffi_parts`/`memmove`）、`404-422`（`shift_tail`/`swap_remove`） | `pub fn`；`@memcpy` 非重叠要求由调用者保证；`memmove` 是 C `memmove` 外部契约；零字节提前返回 | `Vec.Bulk.SlotMoveSpec`（含 base/owner/len/stride frame；本行余下声明均在 `Vec.Bulk`）、`SlotCopySpec`、`nonzero_overlap_not_copy_spec`、`zero_count_no_destination_change`、`move_dest_snapshot`、`move_frame_outside_dest`、`InsertStep`、`insert_step_len`、`insert_step_value`、`insert_step_prefix`、`insert_step_tail`、`insert_oob_rejected`、`insert_tail_zero_move`、`RemoveStep`、`remove_step_len`、`remove_step_returned`、`remove_step_tail`、`remove_oob_rejected`、`remove_tail_zero_move`、`SwapRemoveStep`、`swap_remove_step_len`、`swap_remove_step_copy_dest`、`swap_remove_step_outside_untouched`、`swap_remove_copy_ranges_disjoint`、`swap_remove_last_no_copy` | 外部 `SlotMoveSpec` 只给 move 的 frame 契约；`InsertStep` 要求 `tailMove`、`shiftedLen`、容量、值宽度/来源并由 `insertWritten shifted index value` 实际写入和 len 更新，`insert_step_prefix/value/tail` 从 move frame+写入推出；`RemoveStep` 由 `tailMove`、读旧值、长度更新构造，`remove_step_tail/returned` 推出；`SwapRemoveStep` 分 last/copy，copy 用 last cell 实际 `writeVecSlot` 到 index 后 len-1；长度 3 的首项/末项 `swap_remove`、中间 `insert`、从头 `remove`、尾零移动、越界 `S001` 先于移动均有定理；`@memcpy` 非重叠/零字节与 C `memmove` 外部契约保留 | 未证明具体函数实现满足 `SlotMoveSpec`（关系作为 C/库契约模型）；部分元素、填充字节、任意位模式、析构回调、`memcpy` 重叠调用责任、ZST/stride0、实际 libc 行为未验证；overlap 时非重叠 `memcpy` 契约只拒绝、不做动态拒绝承诺 |

| `str.from_slice_unchecked` / `str.from_slice` | `lib/src/core/str.an:10-24`、`lib/src/core/string.an:43`、`lib/src/core/io.an:138`、`anx/src/driver/*`、`anx/src/package/*` 等调用；`from_slice` 先 `is_valid_utf8` 再 `@str_from_parts`；unchecked 直接构造 | `pub static fn`；任何模块可调用；`from_slice_unchecked` 的 UTF-8 与可读字节责任归调用者；`from_slice` 的 `None` 表示验证失败；`str` 切片路径上的 `@slice_get_ptr`/`@slice_get_len` 只读取当前视图 | 没有专用 Lean UTF-8 定理；其字节切片输入可复用 `SliceContracts`/`Vec.Operations` 的切片可读性/来源模型（`derived_slice_first_live_check`、`SliceReadable`） | 调用者保证 `from_slice_unchecked` 的字节是有效 UTF-8 且输入切片可读；`from_slice` 依赖 `is_valid_utf8` 算法正确性；返回 `str` 的后续读取依赖切片/引用检查 | UTF-8 验证与编码算法未证明；静态检索到的调用者包括 `lib/src/core/{path,string,str,io,fmt}.an`、`lib/src/num/{u64,format/fixed}.an`、`yianc/src/frontend/lexer.an`、`anx/src/driver/*`、`fmt/src/*`、`lsp/src/*`、`bootstrap/*` 和 多个 bench 测试；未逐一证明全部调用者满足 UTF-8/范围前提 |
| `std.ffi.memory.copy_from` / `copy_to` | `lib/src/ffi/memory.an:5-15`：`@ffi_parts(destination/source)` 取得 `(pointer,length)`；`count > length` 报 `S001`；`count != 0` 才调用 C `memcpy`；`bootstrap/ffi/src/bytes.an:12,30` 实际调用；`tests/package/ffi_scalar/src/main.an:32-39` 覆盖零/非零与空指针 | `pub(ffi) ffi fn`：只有 `ffi=true` 包内的获准 FFI 代码可调用（`docs/grammar/17.ffi.md`）；普通 YIAN 代码不可直接命名；`std` 有 `ffi=true`；导入 FFI 包不传播权限 | 静态审查；模式部分由 `SliceContracts` 的 `@ffi_parts`/切片范围规则对应；不含专门 Lean 函数模型 | YIAN 侧保证：`@ffi_parts` 只从 `u8[]` 视图取地址/长度；`count≤length` 的 `S001` 检查；零 `count` 不调用 C。仍需调用者/C 绑定保证：非零时 C 指针至少有 `count` 可读字节、`cptr` 不越界、`destination` 与 `source` 非重叠（`memcpy` 契约）、目标可写且长度 `count`；`@ffi_parts` 不做 C 指针解引用/有效性检查 | 未证明 C `memcpy` 调用责任、C 侧内存布局/对齐、C 指针来源生命周期、外部绑定是否满足条件；未附原生探针或原生 FFI 测试；该接口是 FFI 契约缺口，不宣称任意调用安全 |
| `Read.read_to_bytes` 默认实现 | `lib/src/core/io.an:110-134`：`buffer: u8[4096]`、`@assume_init(buffer)`；循环 `self.read(buffer.as_slice())`；`Ok(0)` 结束；错误 `output.drop()` 后传播；正常分支 `output.extend_from_slice(buffer[0..count])`；`read_fd` 在 `io.an:98-107`；File/Stdin/BufReader/PipeReader 实现见 `io.an:226,297,342`、`process.an:341`，测试夹具 `tests/basic/std/core/io/streams.an:5` | trait 默认方法对所有 `Read` 实现者可用；`Read` trait 公开，包外可写实现；`File`/`Stdin`/`BufReader`/`PipeReader` 的 `read` 是包内或公开实现；调用点 `fs.an:195,203`、`io.an:136,226`、`io.an:297,342`、测试夹具 | `ReadContracts.CallbackRun.trace`、`CallbackEvent`、`TraceRuns`、`CallbackValid.runs`（回调模型与下表 callback 结论均在 `ReadContracts`）、`read_before_write_rejected`、`write_then_read_executes`、`read_then_write_same_sets`、`callback_append_from_readability`、`callback_fresh_from_writes`、`over_capacity_action_fails`、`callback_read_requires`、`callback_effect_survives_error`（输出队列保留/清除语义）、`over_capacity_step_keeps_callback_effects`、`count_alone_not_readable`、`count_alone_not_fresh`、`Initialization.markAssumeInit_no_write`、`lastWriteValue`、`wroteIn_of_lastWriteValue`、`lastWriteValue_some_of_wroteIn`、`traceRuns_storage_lastWrite`、`ReadLoopRuns`、`readLoopRuns_round_facts`、`readLoopRuns_appended_from_round`、`readLoopRuns_bufferLayout`、`readLoopRuns_cap_same`、`readLoopRuns_rounds_bufferLayout`、`extend_from_callback_round`（`VecContracts` 入口；`first_append_with_independent_buffer` 同） | 模型用有序 `trace` 执行：`read i` 要求当时 `readable i`，`write i v` 要求容量/宽度/source 并实际更新存储；因此 `先读后写` 在未初始化槽被 `read_before_write_rejected` 拒绝，`先写后读` 由 `write_then_read_executes` 执行，同读写集合 `read_then_write_same_sets` 不能区分顺序；`callback_read_requires` 从 trace 推出读取需旧可读或本轮先写；`traceRuns_storage_lastWrite` 证明最终单元格内容等于 trace 的最后写入值；`ReadLoopRuns` 建模有限次回调复用同一缓冲并保持 layout/cap，`readLoopRuns_appended_from_round` 证明每个正追加轮次的源单元格内容来自该轮 `lastWriteValue` 且 `wrote`；`extend_from_callback_round` 在共享 storage 前提下进一步组合 reserve 与追加，证明最终追加字节来自本轮回调且独立缓冲单元在 reserve/追加后保持；首次正追加的首次分配不要求全局存储为空（`first_append_with_independent_buffer` 给出共享存储具体例）。`B=4096` 特化；`Ok(0)` 不进追加；`Err` 通过 `executeReadStep` 丢弃输出队列但保留回调产生的 buffer/effects；超容量经切片 `S001` 在追加前失败且保留 callback buffer | 未证明外部实现满足 `TraceRuns`/写入契约；trait 签名允许实现返回 `Ok(n)` 而不写 `n` 字节或读旧缓冲区；`@assume_init` 只是承诺，不产生写入/可读性；未证明 `read_fd`/OS C 行为及原生完整循环/重入；`extend_from_callback_round` 要求回调新增字节为标量 u8（`hscalar`）；UTF-8 组合未证明。R-01 仍为未决产品契约缺口，未宣称原生漏洞 |

| `Read.read_to_string` | `io.an:135-143`：调用 `read_to_bytes()`，`str.from_slice(data.as_slice())`；`None` 返回 `InvalidData`；成功 `String.from(text)`；`defer data.drop()` | trait 默认方法；所有 `Read` 实现；`fs.an:200` 调用 | 静态组合：依赖 `read_to_bytes` 边界与 `str.from_slice` 验证 | `read_to_bytes` 的条件结论 + `from_slice` 的 UTF-8 检查；错误传播/释放由 `defer` 源码约束 | `read_to_bytes` 未决缺口 R-01 传递到此路径；UTF-8 验证算法未证明；错误分支的 `data.drop` 与原生析构未建模 |

## 7. 候选简化决策表

| 候选 / 被去掉判断 | 结论 | 保持的检查与条件 | 等价 / 反例证据 | 兼容与成本转移 | 下一步证据 |
| --- | --- | --- | --- | --- | --- |
| 在已成功取得父指针的 `Index<Range>` 路径，省略 `SliceFromParts` 对子长度的 `R001` 字节上界判断 | **条件可省（仅本地模型）** | 仅当父 `SliceGetPtr` 已成功（父长度 ≤ `FAT_MAX_EXTENT_BYTES / stride`）且 `lo≤hi≤length`；保留 `S001` 顺序/上界、父 `R001`、指针偏移 `S004`、地址 span `S004` | `SliceContracts.sliceRangeShape_skip_child_equiv`、`sliceFromPartsShape_skip_equiv`（对任意正步长、合法与空区间、越界和地址回绕条件证明等价）；去掉父上界时父长度超过 `limit / stride` 会从父范围检查拒绝改为指针跨度检查拒绝（`parent_bound_check_must_remain` 对任意 `Stride` 构造使用该 `stride` 的切片见证，区分 `.parentExtent` 与 `.pointerSpan`，两分支都拒绝）；地址跨度失败由 `sliceFromPartsShape_overflow_fails` 与 `builtinSliceRange_address_span_fails` 证明 | 仅编译器优化；若移除判断，新构造路径或未来父范围不变量失效时会改变首个错误码；没有产品改动 | 需要对实际 lowering 的父范围证据、raw/ZST 与所有 `SliceRange` 路径审计，再另审优化 |
| `Live` 第二次检查省略（同一凭据直线读写 / 菱形同见证） | **条件可省（仅局部模型）** | 支配使用点的保留 witness、同一符号 word/凭据；读写不改变锁表；菱形合并仅当每个前驱同一见证；Delete/Realloc/未知/动态调用/退出帧使事实失效；空间/宽度检查始终保留 | `read_skip_equiv_of_live`、`read_second_same_credential_ok`、`read_retained_fails_without_live`、`read_spatial_failure_survives`、`rwSeq_live_of_live`、`join_sound`、`invalidation_transitions`；地址相同重载不同凭据反例 `same_address_reload_differs` | 仅编译器消除 pass；错误行为要求 live 首失败保持；循环外提、全 CFG、调用摘要、LLVM 生成未证明；源码 `intersect` 跳过无状态前驱的差异使实现条件未完全闭合；`apply_scope_exit_sound` 固定 `resolve`/`locks`，未证明锁表变化后其余别名仍有效；需对 CFG 固定点/收敛/word_of/loads 实现及 LLVM 生成建立独立证明或验证器；先处理 L-01 |
| `swap_remove` 的 `@memcpy` 非重叠约定 | **不可省为动态检查；作为调用方契约保持** | `swap_remove` 仅在 `index` 与 `last` 不同槽位间复制，槽位点范围不相交（`swap_remove_copy_ranges_disjoint`）；`stride!=0` 且 `index!=last` 才调用；零字节不访问 | `Vec.Bulk.SlotCopySpec`/`nonzero_overlap_not_copy_spec`、`Vec.Bulk.zero_count_no_destination_change`、`Vec.Bulk.swap_remove_last_no_copy` | `memcpy` 重叠调用是未定义行为；不能改为运行时拒绝而不改变产品 ABI/错误契约；需维持调用方证明 | 对 `move_bytes`/`shift_tail` 的 `memmove` C 契约、部分元素/析构调用继续审查；无产品改动 |
| `Read.read_to_bytes` 的缓冲区 `@assume_init` 与“计数即写入” | **未决（不省；契约缺口）** | 保留 `@assume_init`；保留 `Ok(0)`/`Err`/边界处理与追加前切片 `S001`；任意 `Read` 实现仍必须证明写出 [0,n) 与回调期间读取前提 | `Initialization.markAssumeInit_no_write`、`ReadContracts.count_alone_not_readable`、`ReadContracts.count_alone_not_fresh`、`ReadContracts.callback_read_requires`、`ReadContracts.over_capacity_action_fails`、`ReadContracts.over_capacity_step_keeps_callback_effects` | 若收窄接口或增加写约束会改变 trait/实现者兼容性；当前仅记录缺口，等待接口/契约产品决策 | 需要明确 `Read::read` 的写入/读取/计数契约、外部实现责任与 `@assume_init` 边界，再做接口审查（R-01） |
| `copy_from`/`copy_to` 的 FFI 源范围/重叠 | **未决（不省；契约缺口）** | 保留 YIAN 侧 `count > length → S001`、零 `count` 不调用 FFI；非零时保留 C 调用，但源 C 指针有效长度、非重叠、可写性由绑定/调用方负责 | 静态审查 `lib/src/ffi/memory.an:5-15`、`bootstrap/ffi/src/bytes.an:12,30`；模式对应 `SliceContracts` 的视图提取/检查 | 收窄 `pub(ffi)` 会影响 FFI 绑定兼容；不证明任意 FFI 调用安全，需要 C 绑定契约 | 需要 C 侧契约文档/接口设计评审；不在本库证明范围 |
| 完整指针 `offset`、`extent`、`word` 元数据删除 | **offset 保留 / extent 条件评估 / word 保留（均不做产品改动）** | 基线宽度 24/24/16。offset 有可达操作见证：`heapState_reachable` 经实际 `allocHeap_ok` 分配 `0x2000` 堆对象，`movedStep` 经实际 `move` 派生偏移 4 的可用视图；`rootPtrBits_fields`/`interiorPtrBits_fields` 将编码绑定到实际视图字段；`offset_deleteOK_separation` 证明两者 `pointerAvailable`、隐藏 offset 后观测与锁表查询相同，且同一 `movedState` 上 `release` 根视图存在成功 `Step` 而内部视图不存在成功 `Step`。extent、word 仅为字段级观察示例：不绑定可达可用视图，`word_separation` 的 `staleHeap` 是未证明曾签发的非 live 堆凭据（旧键未证明曾签发）；不作为可达操作结论 | `Metadata.baseline_widths`、`heapState_reachable`、`movedStep`、`rootPtrBits_fields`、`interiorPtrBits_fields`、`offset_deleteOK_separation`、`extent_separation`、`word_separation`、`metadata_hidden_fields_not_recoverable_for_operation` | 删除/重排字段需改变 ABI、恢复函数与错误行为；`extent` 仅在能提供分配元数据恢复且证明额外访问/错误/成本时可重评；未声称最小字节数；未把静态凭据或非法键当见证 | 需要实际运行时布局、恢复函数观察等价证明与分配器头访问成本/错误评审；保留候选表供产品评审；`heapState_reachable` 从 `initialState` 通过实际 `allocHeap_ok` 步构造 `heapState`，`movedStep` 取得可用内部视图，`offset_deleteOK_separation` 在同一可达状态上用 `Step.release_ok` 与 `deleteOK` 区分根/内部释放；extent/word 字段示例需补可达可用视图与已签发旧凭据证据，尚未证明与所有真实运行时状态一致 |


### 7.1 语义失败类别与具体错误码对应

Lean 模型按拒绝阶段使用语义失败类别，不携带诊断文案或告警位置；具体运行时错误码只在本文档映射：

| 模块 | 语义类别 | 对应运行时错误码 |
| --- | --- | --- |
| `SliceContracts` | `.bounds`（库范围检查；内建路径的区间条件） | `S001` |
| `SliceContracts` | `.parentExtent`（父切片的 32 位字节范围上界） | `R001` |
| `SliceContracts` | `.pointerSpan`（完整指针偏移/跨度与 32 位 extent 约束；`SliceFromParts` 视图跨度；非切片源形状） | `S004` |
| `SliceContracts` | `.addressSpan`（编译器 `SliceRange` 的 64 位地址上界） | `S001` |
| `Vec.Allocation` | `ResizeFailure.exceedsBounds`（容量字节上界） | `R001` |
| `Vec.Bulk` | `BulkFailure.outOfBounds`（`insert`/`remove` 下标越界先于搬移） | `S001` |
| `ReadContracts` | `ReadFailure.capacity`（回调计数超过缓冲容量） | `S001` |
| `LiveReuse` | `AccessFailure.notLive` / `.spatial` | `S002`（非引用视图）或 `S003`（引用视图） |

### 7.2 指针元数据产品候选评审表

以下指针元数据候选用于产品评审，不参与 Lean 证明消费者：

| 字段 | 状态 | 保留可见信息 | 重评要求 |
| --- | --- | --- | --- |
| `offset` | 保留 | `data`、`word`、`extent` | 仅当根释放/移动仍能区分根位置时，才可把 `data` 重基到有效地址 |
| `extent` | 条件隐藏 | `data`、`word`、`offset` | 需从分配元数据恢复，并给出额外访问/成本证明以及陈旧地址上的定义错误行为 |
| `word` | 保留 | `data`、`offset`、`extent` | 需以等价观察替换锁表身份查询并证明旧凭据拒绝 |

`offset` 有可达操作见证；`extent` 与 `word` 仅是隐藏指定字段后的字段级读取判定分离，不主张完整可达执行，也不推出任意编码都无法缩小。产品优化另行评审。

## 8. Stdlib 与 Analysis 声明概览

`Stdlib` 与 `Analysis` 的声明均为私有，需在各自声明文件作用域检查。当前主要声明分组如下：

- `SliceContracts`：`SliceFailure` 语义失败类别（`.bounds`、`.parentExtent`、`.pointerSpan`、`.addressSpan`），`checkedByteExtentWith_ok`/`_error_of_exceeds`、`sliceGetPtr_succeeds`/`_parentExtent_fails`/`_authorized_any`、`sliceFromPartsChecked_result`/`_succeeds`/`_parentExtent_fails`/`_pointerSpan_fails`、`sliceRangeShape_ok`/`_bounds_fails`/`_parentExtent_fails`/`_error_not_ok`/`_iff_subSlice`/`_skip_child_equiv`、`sliceFromPartsShape_skip_equiv`/`_overflow_fails`、`builtinSliceRange_checks`/`_iff_subSlice`/`_view`/`_address_span_fails`、`derived_slice_first_live_check`、`derived_slice_read_needs_live`、`parent_bound_check_must_remain`（对任意 `Stride` 构造同一步长的切片，结论绑定该步长）、`address_span_overflow_exists`。
- `Initialization`：`SlotMemory`、`BufferLayout`、`writeSlot_readable_self`、`writeSlot_readable_other_iff`、`writeSlot_storage_self`/`_other`、`writeSlot_bufferLayout`、`newRound_readable_iff`、`markAssumeInit_no_write`、`declareWritable_no_write`、`slotAddr_ne`。
- `ReadContracts`：`CallbackEvent`、`TraceRuns`、`CallbackRun`/`CallbackValid`、`CallbackRun.thisCallFresh`、`ReadLoopRuns`、`lastWriteValue`/`traceRuns_storage_lastWrite`、`read_before_write_rejected`/`write_then_read_executes`/`read_then_write_same_sets`、`callback_read_requires`/`callback_fresh_from_writes`/`callback_append_from_readability`、`count_alone_not_readable`/`count_alone_not_fresh`（任意缓冲/槽位条件）、`ReadFailure.capacity`、`over_capacity_action_fails`、`over_capacity_step_keeps_callback_effects`、`callback_effect_survives_error`、`ok_zero_finishes`/`err_propagates`/`within_capacity_appends`、`readLoopRuns_round_facts`/`readLoopRuns_appended_from_round`/`readLoopRuns_bufferLayout`。标准库 `read_to_bytes` 使用 `u8[4096]` 缓冲的实现对应留在本节说明；库内超容量拒绝对任意 `cap`、`n` 成立，不固定 4096。
- `Vec.Basic`：`VecState`、`VecInv`、`emptyVec_inv`、`writeVecSlot_storage_self`/`_other`、`writeVecSlot_readable_self`/`_other`、`writeVecSlot_preserves_inv`、`lenSucc_preserves_inv`、`readSlotValue` 基础引理。
- `Vec.Allocation`：`AllocateResult`/`ResizeResult`/`GrowResult`/`ReserveStep`/`ReleaseResult`、`ResizeFailure.exceedsBounds`、`resize_overflow_rejected`/`resize_failure_unpublished`、`resize_preserves_prefix`、`resize_old_alias_fails`/`resize_old_token_retired`/`resize_new_token_live`、`grow_result_inv`/`grow_result_len`/`grow_result_prefix`、`no_growth_reserve_is_identity`、`reserve_step_inv`/`_len_same`/`_capacity`/`_storage_outside`/`_prefix`、`release_old_token_retired`/`release_makes_old_slots_unreadable`/`release_old_alias_fails`、`slotAddr_ne_of_disjoint`、`reserve_step_preserves_independent_source`/`_cell`、`resize_result_preserves_independent_source`/`_cell`。
- `Vec.Operations`：`PushStep`/`push_step_preserves_inv`/`push_step_len`/`push_slot_preserves_inv`、`popVec`/`pop_empty_none`/`pop_nonempty_result`/`pop_keeps_old_slice_readable`/`pop_old_last_still_readable`、`push_then_pop_lengths`、`as_slice_view_exists`、`SliceReadable`、`advanceLen_preserves_inv`/`advanceLen_inv_implies_capacity`/`advance_without_write_breaks_inv`、`SpareResult`/`spare_result_inv`/`spare_result_len_same`/`spare_result_capacity`/`spare_result_of_reserve`。
- `Vec.Bulk`：`SlotMoveSpec`/`SlotCopySpec`、`nonzero_overlap_not_copy_spec`、`zero_count_no_destination_change`、`move_dest_snapshot`、`move_frame_outside_dest`、`swap_remove_copy_ranges_disjoint`/`swap_remove_last_no_copy`、`BulkFailure.outOfBounds`、`insertIndexCheck`/`insert_oob_rejected`、`InsertStep` 与 `insert_step_len`/`_value`/`_prefix`/`_tail`、`insert_tail_zero_move`、`removeIndexCheck`/`remove_oob_rejected`、`RemoveStep` 与 `remove_step_len`/`_returned`/`_tail`、`remove_tail_zero_move`、`SwapRemoveStep` 与 `swap_remove_step_len`/`_last_branch`/`_copy_dest`/`_outside_untouched`。
- `Vec.Append`：`appendFrom`、`appendFrom_step_some`/`appendFrom_step_none`/`appendFrom_zero`、`AppendShape`/`AppendFacts`、`appendFrom_shape`、`appendFrom_spec`、`appendFrom_old_prefix`、`ExtendSetup`、`extend_spec_requires_independent_source`、`overlapping_source_cannot_use_extend_spec`、`overlapping_old_target_cannot_use_extend_spec`、`extend_from_slice_contract`、`extend_spec_zero_count_keeps_length`、`extend_spec_new_values_sourced`。
- `StringContracts`：`writeRange`、`WriteRangeShape`/`WriteRangeFacts`、`writeRange_all`/`writeRange_shape`/`writeRange_spec`、弱前提投影 `writeRange_objects`、`writeRange_cap`、`writeRange_stride_owner`、`writeRange_preserves_inv`、`writeRange_readable`、`writeRange_written`、`writeRange_len`、`writeRange_base`、`writeRange_slotAddr`、`writeRange_storage_at`、`stringPushStep`/`string_push_spec`/`stringPushLen`/`string_push_code_range`/`string_push_from_code`/`string_push_composed`/`string_push_n_branch`（1–4 字节编码分支）。
- `VecContracts` 入口：`callbackSource`/`callbackSource_inv`/`callbackSource_readSlotValue`/`callbackSource_value_width`、`callbackValues`、`cellContentAt`、`firstAppendAllocate`、`firstAppendReserveStep`、`first_append_with_independent_buffer`、`extend_from_callback_round`；保留 `public import YianSafety.Core.Safety` 的传递接口。
- `LiveReuse`：`LiveWord`、`CheckLoc`、`FactState`、`FactEffect`、`AccessFailure.notLive`/`.spatial`、`AccessResult`、`witnessDominates`、`readBody`/`readRetained`/`readSkipped`、`read_skip_equiv_of_live`/`read_second_same_credential_ok`/`read_retained_fails_without_live`/`read_spatial_failure_survives`/`read_storage_missing_survives`、`same_address_reload_differs`、`RWSeq`/`rwSeq_preserves_live`/`rwSeq_live_of_live`/`rwSeq_factSound`、`retain_fact_sound`、`joinTwo`/`joinTwo_has_same_witness`/`joinTwo_drops_single_witness`/`joinTwo_drops_different_witness`/`join_sound`、`diamond_joined_fact_sound`、`exit_frame_kills_credential`/`scope_exit_removes_witness`、`decideCheck`/`decide_omitted_has_sound_witness`/`decide_kept_without_witness`、`first_check_failure_is_retained`/`skipped_read_still_checks_space`、`invalidation_transitions`（每类失效各一项）。
- `Metadata`：`baseline_widths`、`reachableOrigin_fresh`、`heapState_reachable`、`movedStep`、`rootPtrBits_fields`/`interiorPtrBits_fields`、`root_interior_hidden_offset`、`moved_lockQuery_equal`、`offset_deleteOK_separation`、`extent_separation`（字段级）、`word_separation`（字段级）、`metadata_hidden_fields_not_recoverable_for_operation`。产品评审候选见 §7.2。

证明库的局部检查不等同于原生实现或全部源码路径的验证。

## 9. 前端权限边界（Authority.Permission）

[Permission.lean](YianSafety/Authority/Permission.lean) 是 `middle-end` 前端权限分类的可执行精简模型。它把源码路径字符串与图内包身份分开表示，由包图和单元登记计算两个权限位，并按阶段检查受限内建、声明访问、FFI 使用、派生展开及内部 lowering 事件。模块使用 `module`、默认标准环境、`namespace YianSafety`，全部声明均为 `private`；入口 `YianSafety.lean` 仅追加 `import YianSafety.Authority.Permission`，不扩展、删除或修改公开 API。声明只在该文件作用域内可见，外部 `import YianSafety` 或 `import YianSafety.Authority.Permission` 均不可直接访问其内部结论。

### 9.1 局部检查与公理

在 `proof/` 内用固定 Lean 4.37.0 运行（先核对 `lake env lean --version` 与 `lean-toolchain`）：

```bash
lake env lean YianSafety/Authority/Permission.lean
```

也可在同一文件作用域追加下列检查（private 名称只在拼接后的文件作用域可见）：

```bash
file=YianSafety/Authority/Permission.lean
{ cat "$file"; printf '\nnamespace YianSafety\n#check owner_unique\n#check permissions_local\n#check builtin_partition\n#check scanRestrictedExpr_none_iff\n#check checkRestrictedExpr_none_iff\n#check scan_authorized\n#check visible_authorized\n#check ffi_use_authorized\n#check generic_authorized\n#check generated_rechecked\n#check internal_origin\n#check accepted_authorized\n#check accepted_nonempty_witness\n#check accepted_ffi_builtin_requires_function_ffi\n#check accepted_extern_reference_requires_function_ffi\n#check accepted_declaration_requires_package_ffi\n#check accepted_prelude_import_source_valid\n#check restricted_branch_occurrence_rejected\n#check sequence_pattern_internal_events\n#print axioms accepted_authorized\nend YianSafety\n'; } | lake env lean --stdin
```

`#print axioms accepted_authorized` 依赖标准逻辑公理 `propext`、`Classical.choice`、`Quot.sound` 的子集；未使用 `sorry`、`admit`、自定义公理或 `native_decide`。所有声明保持私有。

### 9.2 模型结论与调用方式

| 领域 | 主要定义与私有结论 | 含义 |
| --- | --- | --- |
| 包归属与权限位 | `Graph`、`Package`、`permissionsAtLocation`、`permissionsOfUnit`、`WellFormed`、`owner_unique`、`permissions_local`、`permissions_owner_consistent`、`same_name_owner_same_package`、`permissions_ignore_dependency_change`、`ownerless_import_lookup_no_permission` | 权限只由当前图中单元位置 → 唯一 owner → 该 owner 的两个布尔标志给出；无 owner 或未登记单元默认两位为假；依赖边只影响导入查找与依赖资格，不授予来源权限，也不随依赖传播。`permissions_local` 说明固定位置、owner 和包标志时，改依赖、其他包权限、调用者或别名不改变该单元两位。 |
| 接受/拒绝抽象 | `CheckResult := Option Unit`（`none` 接受，`some ()` 拒绝）、`CheckOutcome`（构造子 `accepted`、`rejected`）、`checksInOrder`、`checksThen` | 仅保留接受/拒绝结果，不编码诊断结构、错误码、阶段或失败位置；保留安全检查顺序、短路与各阶段、每个 `Expr` 构造子的接受条件。 |
| 受限预检与扫描 | `BuiltinKind`（30 个构造子）、独立分类谓词 `isRestricted`/`isFfiBuiltin`/`isUnrestricted` 与分组列表、`builtin_partition`、独立归纳关系 `OccursRestricted`、`scanRestrictedExpr`/`scanRestrictedList`、`checkRestrictedExpr`、`scanRestrictedExpr_none_iff`、`scanRestrictedList_none_iff`、`checkRestrictedExpr_none_iff`、`check_false_none_no_occ`、`occurs_unit`、`scan_authorized` | 分类不接受调用方填写的“安全”标志；`builtin_partition` 由独立列表与直接谓词核对 10+4+16=30、全构造子、互斥与两两不相交。扫描器按源码顺序先查本节点再递归子树；`scanRestrictedExpr_none_iff` 证明无权限时扫描成功当且仅当不存在任何受限出现，覆盖全部构造子（嵌套参数、未选 `comptime` 分支、`sequencePattern`、`callableBody` 等）。模型不构造有序首错诊断；权限位为真时短路跳过专门扫描，规格侧由 `scan_authorized`/`Authorized.restricted` 对原树与派生树全部受限出现独立量化。 |
| 可见性与导入 | `AccessMode`、`DeclKind`、`Decl`、`visibleFrom`、`VisibleCondition`、`visible_from_condition`/`visible_condition_to_from`、`same_package_visibility_requires_owner`、`ImportRoute`、`ImportSite`、`PreludeSourceValid`、`checkPreludeSource`/`checkPreludeSource_none_valid`、`isStdUnit`、`preludeEntries` | 同单元始终可见；`pub` 跨单元可见；`private` 仅同单元；`pub(package)` 仅在两个单元均有位置、均归属同一包时允许（两个无 owner 单元不视为同包，见 `same_package_visibility_requires_owner`）。导入先查目标包、单元与依赖，再检查可见性与 `ffi_only` 导入权限；`checkImportAfterEntry` 要求声明所属包绑定目标包编号，再由 `checkImport` 按真实目标包检查依赖。`prelude` 仅当 `checkPreludeSource` 证明目标为 `std` 包固定名称、同 owner/package、使用方不是 `std` 自身且 `(loc, symbol)` 属于 `preludeEntries` 的 13 个静态条目时通过；`preludeEntries` 用源模块/符号命名身份静态对应 `imports.an` 的 `inject_prelude` 列表，只按相等性使用抽象键。 |
| 声明与 FFI | `DeclAuthorized`、`checkDecl`、`checkDeclarations`/`checkDeclarations_none`、`needsFfiDeclaration`、`invalidDeclarationModifier`、`signatureInvalid`、`checkCurrentFfi`/`checkCurrentFfi_none`、`FunctionFfiAuthorized`、`ReferenceFfiAuthorized`、`FfiAuthorized`、`ffi_use_authorized`、`no_function_ffi_authorized_none` | 声明 `ffi`/`pub(ffi)`、`extern`、`opaque` 需要所属包 `ffi=true`；`pub`/`pub(package)` 签名不得暴露 C ABI 类型（`pub(ffi)`/私有 FFI 可保留）；`trait` 方法必须公开且无显式可见性修饰符。FFI 内建、`extern` 调用和 `ffi_only` 调用要求当前函数 `is_ffi`；`pub`/`pub(package)` 安全签名的普通调用不要求调用者成为 FFI，也不把包权限传给调用方。`ffi_use_authorized` 从当前函数 `is_ffi` 与声明检查推出所属包的 FFI 位。 |
| 派生、实例化与内部生成 | `Program`（`decl`/`declIds`/`trees`/`imports`/`derives`）、`DefinitionBody`、`rootBody`、`findBodyInTrees`/`findDefinitionBody`、`checkGenericCallBody`、`ReferenceSafe`/`ReferenceGenericAuthorized`、`checkDerive`、`checkDerives`、`DeriveAuthorized`、`generated_rechecked`、`checkAccess`、`walkSelected`/`walkSelectedList`、`factsOfExpr`、`indexInternalEvents`/`patternInternalEvents`、`internal_origin`、`accepted_authorized` | 函数体与源码树统一存在 `Program.trees` 的 `.callableBody` 节点，不另维护可彼此脱节的 `Program.body`/`Program.instances` 表。`DefinitionBody p d unit body` 表示树根存在 `unit = d` 且 `selected = true` 的 `callableBody` 定义；选中的泛型调用（`d.generic = true` 且 `RefUse` 属 `isCallLikeUse`）必须由 `findDefinitionBody p target` 找到同树定义体且 `unit = d.unit`，否则拒绝；调用点可见性由 `checkAccess` 检查，定义体受限出现由 `scan_authorized`/`OccursRestricted` 在定义单元权限下覆盖。`walkSelected` 对每个选中节点产出 `ReferenceSafe` 与 FFI 证据；`ReferenceGenericAuthorized` 绑定定义体受限权限。派生请求必须明确 `failed`（拒绝）或 `expanded tree`，生成树按目标单元权限先做独立完整受限扫描，再检查自由名与依赖；生成树受限出现由 `generated_rechecked` 覆盖。内部 `SliceRange`、`Alloc`、`SliceGetPtr`/`SliceGetLen`、`Panic` 由源码形状和 lowering 分支导出，包含 `Expr.sequencePattern` 模式匹配合成的 `SliceGetLen`/`SliceGetPtr`；直接 `@slice_range` 仍按 AST 受限内建处理。`accepted_authorized` 将各阶段成功合成 `Authorized`，`generic_authorized` 与 `accepted_generic_call_has_definition_body` 覆盖调用点与定义单元归属。 |

调用总定理的示意（外部消费者不依赖私有名称；在文件作用域内私有声明可用）：

```lean
-- 在 Permission.lean 文件作用域内：
-- have hs := accepted_authorized hcheck
-- have hr := hs.restricted occurrence hocc
-- have hv := hs.visible ⟨reference, refMem⟩
-- have hf := hs.ffi ⟨operation, opMem⟩
-- have hg := hs.generic ⟨reference, refMem⟩
```

`Accepted` 只表示在该精简模型下任意 `Graph` 与 `Program` 的检查通过蕴含独立的 `Authorized` 条件；不推出反向命题，也不证明原生编译器完整正确性。`accepted_nonempty_witness` 给出非空已接受程序，同时包含普通调用、受信泛型定义体内的受限出现和实际检查成功；`restricted_occurrence_without_permission_rejected`、`generated_occurrence_without_permission_rejected`、`invisible_reference_rejected`、`generic_call_without_body_rejected`、`import_package_mismatch_rejected` 从总定理投影推出一般否定结论，不以空拒绝列表作证。

### 9.3 30 个内建的核对分组

对照 `yianc/src/frontend/ast/atoms.an` 的 `BuiltinKind` 全部 30 个构造子、`spelling()`、`from_text()` 和 `analysis/passes/restricted.an` 的 `RestrictedVisitor`：

| 分类 | 数量 | 构造子（`BuiltinKind`） | 预检行为 |
| --- | --- | --- | --- |
| 非受限（仍递归检查嵌套表达式） | 10 | `SizeOf`、`AlignOf`、`Implements`、`Panic`、`Append`、`Write`、`Print`、`Println`、`Eprint`、`Eprintln` | 不要求 `allow_restricted`，继续遍历参数 |
| FFI 专用 | 4 | `FfiAddr`、`FfiParts`、`FfiNull`、`FfiPtrCast` | 不由 E501 受限扫描拦截；另由 FFI lowering 要求当前函数 `is_ffi`（E499） |
| 受限 | 16 | `Undef`、`Dangling`、`BitCast`、`Alloc`、`Realloc`、`RuntimeFail`、`AssumeInit`、`MemCopy`、`SliceFromParts`、`SliceRange`、`SliceGetPtr`、`SliceGetLen`、`StrFromParts`、`StrGetPtr`、`StrGetLen`、`ArgBytes` | 直接出现在源 AST 时要求所属单元包的 `allows_restricted`，否则 E501 并指向该节点位置 |

`from_text` 对完整 30 个拼写都有对应，未知拼写由解析阶段报错而不是作为普通内建通过预检。`builtin_partition` 证明 10+4+16=30、全构造子覆盖，并用独立的分类谓词 `isRestricted`/`isFfiBuiltin`/`isUnrestricted` 与独立分组列表核对每项归属和互斥；模型以一般定理覆盖嵌套出现、未选分支仍被扫描及权限独立性：`restricted_occurrence_rejected` 对任意出现推导拒绝，`restricted_branch_occurrence_rejected` 覆盖条件的任一分支，`ffi_permission_does_not_allow_restricted` 证明 `perm.ffi = true` 且 `perm.restricted = false` 仍拒绝受限内建；FFI 内建不属受限分组由 `builtin_partition` 的互斥性及 `scanRestrictedExpr_none_iff` 推出。

### 9.4 源码对应与阶段边界

模型与生产路径的静态对应如下（README 只记录当前源码事实；未列出的布局/类型算法属于外部前提）：

| 主题 | 生产源码与检查位置 | 阶段、首个诊断与拒绝位置 | 模型对应与核对要点 |
| --- | --- | --- | --- |
| 包图与权限来源 | `yianc/src/package/model.an`（`add_package`、`declare_module`、`owner`、`visible`、`location_key`、`is_entry`）；`package/source_info.an`（`allows_restricted`、`allows_ffi`、`imports_allowed`）；`analysis/driver.an:63-81`；`analysis/permissions.an`；`package/resource.an`/`metadata.an`/`unit.an` 与 `preprocess/unit.an`；`anx` 清单读写权限位 | `classify_sources` 在编译开始按 `UnitId` 从 `unit.file.path` 查当前 `SourceInfo`；无 owner 返回两位 false。图/清单/产物真实性由构建方保证 | `Graph` 的 `package`、`locationOwner`、`unitLocation` 分别对应 `PackageMap` 的包、模块位置表与单元表；`permissionsOfUnit` 仅查当前 owner；`WellFormed` 包名唯一、owner 指向真实包；`permissions_local` 证明依赖/其他包改动不改变权限；`same_package_visibility_requires_owner` 证明两个不同单元没有 owner 时不能视为同包；`ownerless_import_lookup_no_permission` 证明无 owner 导入查找不授予权限。 |
| 受限预检顺序 | `yianc/src/analysis/passes/restricted.an:15-70`（`RestrictedVisitor.enter`、`check_program`、`check_restricted`）；`frontend/ast/walk.an:37-126`（进入本节点、递归字段/列表、Stop/错误传播）；`frontend/parse/expr.an:436-471`（`builtin_expr`）；`analysis/driver.an:77-81` | 原始 AST 在 `collect_declarations` 之前按单元索引扫描；无权限时首个受限节点返回 `DiagnosticCode.Restricted`（E501），阶段 Restricted；允许时短路不扫描 | 模型保留相同短路检查顺序与拒绝条件；不编码失败顺序位置或诊断码。`OccursRestricted` 是覆盖全部 `Expr` 构造子的独立归纳出现关系；`scanRestrictedExpr_none_iff` 证明无权限时扫描成功当且仅当无受限出现，覆盖全部嵌套分支；`checkOriginalRestricted` 按原树逐单元运行，`checkDerive` 对展开树按目标单元权限重新扫描；`scan_authorized`/`Authorized.restricted` 对原树和派生树出现位置独立量化权限归属。 |
| 声明可见性与成员 | `analysis/resolution/context.an:105-143`（`visible_from`、recipe `lookup`）；`declarations.an:22-63,95-155`；`methods.an:29-130`；`definitions.an:129-297`；`ty/method_lookup.an:145-160,315-327`（成员隐藏 E399）；`lowering/aggregate.an:422-446`（字段访问 E399）；`ty/impl_check.an` 与 `resolution/derive.an` 处理默认方法/派生 | 顶层函数、常量、typedef、结构体、枚举、trait、字段读写/构造、固有静态/实例方法都按声明定义单元与使用单元比较；`pub(package)` 需要双方 owner 同时存在且为同包；两个不同单元均无 owner 时拒绝。导入不可见为 E305，`pub(package)`/私有成员调用/字段为 E399，非依赖 E309，入口模块 E307，产物/声明缺失 E304 | `visibleFrom`、`VisibleCondition` 与 `visible_from_condition`/`visible_condition_to_from` 表达同一三态规则；`ImportAuthorized`/`checkImport` 覆盖显式、别名、prelude、传播路径，先检查目标包/单元/依赖/入口，再确认目标声明单元并绑定 `packageOfUnit g d.unit = some site.targetPkg`，随后检查可见性与 `ffi_only` 导入权限。`prelude` 仅当 `checkPreludeSource` 匹配 `std` 包、固定 owner/package、非 std 自身和 `preludeEntries` 13 项之一时通过。一般结论：`accepted_import_authorized`、`import_package_mismatch_rejected`、`accepted_prelude_import_source_valid`、`checkPreludeSource_none_valid`、`same_package_visibility_requires_owner`、`visible_authorized`、`invisible_reference_rejected`。 |
| FFI 声明、导入、调用 | `analysis/resolution/declarations.an`（属性检查与 `extern`）；`methods.an:43-121`；`definitions.an:138-167,271-291`；`imports.an:56-105,150-170`；`lowering/calls.an:210-320`；`lowering/builtins.an:108-116`；`lowering/literals.an:106-168`；`lowering/types.an:22-24`；`passes/type_check.an:132-163` | 声明需要包 `ffi=true` 才允许 `ffi`/`pub(ffi)`/`extern`/`opaque`；`pub`/`pub(package)` 的 C ABI 签名报 E399/E499；导入 `ffi_only` 符号需要导入方包 `ffi`；FFI 内建、`extern` 与 `ffi_only` 调用必须当前函数 `is_ffi`，否则 E499 | `DeclAuthorized`、`checkDecl` 分别检查声明修饰符、FFI 包位和 C 签名；`FunctionFfiAuthorized` 绑定当前 `cur` 指向当前单元且 `isFfi=true` 的函数；`no_function_ffi_authorized_none` 与 `ffi_use_authorized` 证明无当前 FFI 函数或包权限不足不能调用；`ReferenceFfiAuthorized`、`FfiAuthorized`、`checkAccess`、`walkSelected` 覆盖普通调用、公开安全包装和包内调用；`accepted_declaration_requires_package_ffi` 从总定理投影声明方包许可；`accepted_ffi_builtin_requires_function_ffi`、`accepted_extern_reference_requires_function_ffi` 与 `no_function_ffi_authorized_none` 推出即使包 `ffi=true`，非 FFI 函数也不能直接调用 FFI 内建或 `extern`；`checkCurrentFfi_rejects_non_ffi`、`selected_ffi_builtin_rejected_without_ffi_function` 与 `condition_walks_only_selected_branch` 表达选中分支的 FFI 检查。 |
| 函数体、泛型、trait 与回调 | `analysis/passes/type_check.an:132-163`；`analysis/ty/impl_check.an`；`analysis/resolution/methods.an`；`lowering/closure.an` | 接收者/参数/类型先解析，函数体以登记的 `Procedure.unit` 和 `CallableDefinition.is_ffi` 检查；默认方法属于 trait，显式 impl 属于 impl 所在单元；跨包调用和回调不改变调用方权限 | `DefinitionBody` 通过 `Program.trees` 的 `callableBody` 节点查找声明，`Program` 不另存 body/instances 表；`checkCurrentFfi` 要求声明单元与当前单元一致且 `isFfi=true`；选中泛型调用由 `checkGenericCallBody` 要求 `findDefinitionBody p target = some (unit, _)` 且 `unit = d.unit`，`ReferenceSafe`/`ReferenceGenericAuthorized` 把调用—定义体对应接入总定理；`accepted_generic_call_has_definition_body`、`generic_call_without_body_rejected`、`invisible_reference_rejected` 与 `generic_authorized` 验证上述否定规则并绑定定义单元；`mixed_generic_call_authorized` 在非空已接受程序上展示该路径。 |
| 派生配方与生成树 | `analysis/resolution/derive.an:59-203`（`derive_one`：`expand_methods` → `validate_propagation` → `check_program(unit, generated)` → `validate_propagation_imports` → `resolve_import` → `resolve_methods`）；`resolution/context.an:123-143`；`frontend/derive.an` | 生成树关联派生目标 `unit`；先按目标单元权限做受限检查（E501），再检查传播导入/名字；自由名在配方定义作用域绑定，但按使用派生单元检查可见性（E305）、`ffi_only` 包许可（E399）与依赖（E499）；展开失败或显式失败不得由空列表替代 | `DeriveRequest` 要求 `DeriveResult.failed`（拒绝）或 `expanded tree`；`checkDerive` 先 `checkRestrictedExpr`（目标权限）再 `walkSelected`；`generated_rechecked` 与 `generated_occurrence_without_permission_rejected` 证明生成树每个受限出现均有目标包权限；配方依赖与可见性由 `recipeFreeCheck_none`、`checkAccess_none_reference_ffi` 与 `visible_authorized`/`invisible_reference_rejected` 覆盖。 |
| lowering 合成与内部事件 | `analysis/lowering/pointers.an:131-146`；`analysis/lowering/builtins.an:57-328`；`analysis/lowering/format.an:250-255,796-820` 与 `source_control.an:78-100`；`codegen/lowering/expression.an:280-299,359-370`；`codegen/lowering/patterns.an:245-260`；`analysis/lowering/conversion.an` | 原始受限预检只针对 AST，不把生成阶段插入的内部操作当成调用方 AST 节点；直接 `@slice_range`/`@slice_from_parts` 仍受 E501。`s[lo..hi]` 由源码分支与接收者/索引类型形状生成内部 `SliceRange`；`s[i]`/切片模式测试生成 `SliceGetPtr`/`SliceGetLen`；`dyn` lowering 合成 `Alloc`；格式化/断言合成 `Panic`。内部事件不带调用方“权限”标签，且不得由任意输入字段直接指定 `internal` 内建 | `factsOfExpr` 统一选支遍历并产出引用、FFI 与内部事件；`Expr.indexExpr` 由 `ValueShape` 导出：slice+u64Range→`SliceRange`；slice+integer→`SliceGetPtr`/`SliceGetLen`；pointer 两种下标不归为 `SliceRange`；`Expr.dynValue`/`dynBuffer`→`Alloc`；`formatSite`→`Panic`；`Expr.sequencePattern`（shape=slice）→`SliceGetLen`/`SliceGetPtr`。`internal_origin` 证明事件具有匹配的源码形状和来源；`sequence_pattern_internal_events`、`restricted_occurrence_rejected`、`mixed_program_internal_event_nonempty`、`mixed_program_internal_events_valid` 展示可反查；`restricted_occurrence_without_permission_rejected` 等一般否定推论覆盖仅改操作归属或包权限时的拒绝。 |
| 指针/切片路径（与 proof 既有模型对接） | `docs/security.md §5`、`docs/grammar/08.expressions.md`、`16.runtime_errors.md`、`yianc/docs/dev/10.cfg_ir.md`、`12.llvm_codegen.md`、`codegen/llvm/memory.an` | 运行时 `S001`（越界/顺序/长度）、`S002`（live/访问）、`S004`（位移/偏移/地址回绕/视图范围）由后续代码生成与运行时检查负责；fat 指针步进可暂时越过末端但需可表示，范围构造在构造点核对 | 本模块只判定源码/生成归属及 A 的权限资格，不证明地址语义；`s[lo..hi]` 的内部 `SliceRange` 允许语法形状而不要求调用方受限位；`p[lo..hi]` 重载与 `s[i]`/`p[i]` 不误归为受限 AST 节点。运行时安全分别交给 B/D/E/F；常量偏移/端点/范围检查不在本模型输入中（结果不依赖运行时偏移）。 |

静态核对的仓内夹具包括 `tests/basic/error/lib/restricted_path.err.an`、`tests/basic/type/implements_unselected_restricted.err.an`、`tests/package/restricted_permission/src/main.an`、`tests/package/ffi_*`、`tests/package/visibility*`、`tests/basic/std/core/vec/{spare_denied,advance_len_denied}.err.an` 与 `tests/package/errors/package_*`；测试夹具的输出文本仅作为静态实现对照，不由本地 Lean 检查运行原生程序或测试驱动。

### 9.5 结论层级、未覆盖范围与后续交接

`accepted_authorized` 的结论是该精简模型内的条件定理：对任意图 `g` 和程序 `p`，若 `checkProgram` 返回 `.accepted`，则 `Authorized` 的受限、可见性、FFI、声明、导入、派生、泛型调用定义体对应和内部事件条件全部成立；`accepted_nonempty_witness` 证明该接受集合非空且包含普通调用、受信定义体内的受限出现和实际检查成功；上述一般否定推论说明缺权限、缺定义体、不可见、包绑定错误或生成树越权时不可能接受。该结论不声称编译器等价、解析器/类型检查器正确性或运行时内存安全。

未覆盖或作为外部前提的事项：

- 词法/解析、未知拼写拒绝、宏/传播展开到实际 AST、完整类型推断、重载与 trait 选择、ABI 类型分类、布局/常量求值、源码到精简程序的投影忠实性；模型只假设引用已指向真实声明、C 类型种类已判定，类型/解析错误不属于本模型证明。
- 清单、包图与已编译产物的真实性；`PackageMap` 同名冲突的 AX007 与编译器内部断言是不同检查层，模型以 `WellFormed` 引理和 `same_package_visibility_requires_owner` 区分；`ffi`/`allow_restricted` 的最终来源仍由构建/清单信任方提供。`preludeEntries` 以命名后的 `LocKey × symbol` 抽象对应 13 项 std 条目，源码模块位置/符号编码的最终对应由外部前提保证。
- 运行时指针范围、fat 步进、地址回绕、切片范围和执行时错误 S001/S002/S004 的模型结论由 §10 的 B 模块给出，剩余 C/D/E/F 工作项继续负责字节覆盖、受限实现、库包装和整程序对应；§9 本身不修改 `Core`、`Stdlib`、`Analysis`、原生编译器、清单、测试夹具或构建配置，也不减弱既有证明范围。
- 包装函数内部是否按预期初始化、`Read`/回调是否写满缓冲、`@assume_init`/`unsafe` 责任和 FFI 外部 C 内存有效性，属于 D/E/F 的契约与后续验证；本模块只证明 A 侧的源码权限归属与授予边界。

交接：`B` 已在 §10 对 §9.4 的切片路径与合成事件清单核对指针范围与来源；`D` 使用 30 项内建和 FFI 判定表；`E` 使用公开包装、包内调用与回调的归属/可见性结论；`F` 使用 `Authorized`/`accepted_authorized` 的投影假设边界。任何新的合成受限路径、公开接口或清单权限语义变化都需重新审查本模型；后续工作项需要各自的授权与验证范围。

### 9.6 入口与导入

`proof/YianSafety.lean` 追加 `import YianSafety.Authority.Permission` 与 `import YianSafety.Provenance.Closure`；从入口或直接导入各自模块后，`YianSafety.accepted_authorized`、`YianSafety.trace_provenance` 等私有名称均不可见（仅报 `unknownIdentifier`），公开入口的 `YianSafety.memory_safety` 仍可检查且公理为 `[propext, Classical.choice, Quot.sound]`。

## 10. 指针来源封闭性（Provenance.Closure）

[Closure.lean](YianSafety/Provenance/Closure.lean) 是普通数据指针、切片和引用的来源封闭性
私有模型。它复用 `Core.Semantics` 的 `State`、`View`、`Op`、`Effect`、`Outcome`、`Step` 与
`Core.Invariant`/`Core.Safety` 的不变量和安全性，不改变公开接口；入口只追加一条模块导入。
本节记录主张、量化前提、实际定理、剩余假设与实现依据，分开标明模型证明、静态源码对应与
未覆盖范围。

### 10.1 主张 → 量化前提 → 定理 → 剩余假设 → 实现依据

| 主张 | 量化前提 | 定理/定义 | 剩余假设 | 实现依据 |
| --- | --- | --- | --- | --- |
| 每个成功前缀的指针操作数来自前态值位置 | `CatalogInitial start grants`；`RevTrace start state events`；`state.values[index]? = some (.pointer view)` | `ResolvedOp`、`selected_pointer_available`、`resolved_operands_available`、`trace_pointer_origin` | 词法/类型检查保证操作数是值而非字面量；`Step` 仅建模已解析操作 | 成功事件的 `ResolvedOp` 选择位置进入 `HistoryStep.inputs`；解析不到位置则 `history_step_no_resolution` 排除 |
| 静态完整指针授权受表示与地址边界约束 | `GrantShape.pointer offset extent`；`toView? origin token shape = some view` | `GrantShape.toView?`、`grant_pointer_address_fits`、`grantValues_contains` | `base + offset` 与 `base + extent` 的 64 位可表示性独立检查；授权区间必须包含视图 | `toView?` 同时检查 `fullPointerFieldsFit32`、`Within`、`addressFits64 (origin.base + offset)` 与 `addressSpanFits64 origin.base 0 extent`；`grantValues_contains` 把目录授权定位到初始值池 |
| 任意前缀的临时值可追到目录或分配根 | `CatalogInitial`、`RevTrace`、`TempOrigin` | `trace_provenance`、`provenance_preserves_step`、`temp_origin_root_chain`、`temp_origin_chain`、`trace_pointer_root` | 初始目录的静态对象登记真实；`StaticGrant` 的表示与授权检查覆盖静态视图 | `TempOrigin.initial`/`allocHeap`/`allocStack` 为根，复制、移动、派生、读取沿父位置或写入单元回溯；复制、移动、派生和指针写入的父位置由 `HistoryStep.inputs` 绑定；根结论由实际 `SourceChain` 单调性推出 |
| 存储中的指针载荷能追到有效写入，读出追到该单元 | `CellOrigin` 与 `RevTrace`；`state.storage address = some cell` | `trace_storage_origin`、`trace_storage_pointer_root`、`cell_origin_pointer_payload_traced`、`read_step_origin` | 模型只覆盖按起始地址索引的完整单元；字节级重叠和初始化由 C1/运行时负责 | `CellOrigin` 的 `writePointer`/`writeScalar` 绑定写入事件与当时选中输入位置；`carry` 通过 `PreservesCellAt` 排除目标地址写入与清除，连续同内容写入仍取最后一次事件 |
| 写后可读到写入值，读值沿写入输入继承来源，且条件有合法初态见证 | `ResolvedOp` 写操作、成功 `Step.write`、后态 `accessOK` | `write_then_read_succeeds`、`read_after_write_succeeds`（Core）、`initial_write_read_derivation`、`write_read_conditions_have_instance`、`initial_allocation_derivation_nonempty` | 读还需后态 `pointerAvailable`（由选中写视图留在 values 提供）与同址完整单元；见证从 `initialState` 的实际 `allocHeap` 出发并继续写读传播 | `initial_write_read_derivation` 构造 `RevTrace initialState` 的三步轨迹并给出 `Reachable pre` 与写读条件；`revTrace_initial_reachable` 给出终态可达；结合 `catalog_initial_initialState` 与 `trace_provenance` 在该迹上得到 `TempOrigin`/`CellOrigin`，排除脱离对象历史的任意值池构造 |
| 任意分量平面选择保持原快照对应、允许重排/重复且缺分量失败 | 有限 `items : List (Nat × View)` 或 `Component` 列表；每项源位置在快照中为指针 | `copy_list_executes`、`copy_list_executes_aux`、`pointerItems?_sound`、`pointerItems?_complete`、`component_missing_cannot_execute`、`component_copy_executes` | 源码调用/返回/聚合的扁平化由源码 lowering 产生；模型只证明给定位置列表的复制序列 | 每步选 `copied.length + sourceIndex`，旧快照值在头插后仍可定位；新插入值不会误作原输入；标量分量不在 `items` 中不引入来源；列表位置复用标准库 `List.mem_of_getElem?`、`List.getElem?_append_right` 与 `List.getElem?_drop` |
| 任意实际来源子链保持 origin/token 与区间包含 | 任意 `SameChain`、实际事件关系 `SourceStep`/`SourceChain`、`moveResult`、`applyDerivation`、`ViewSteps` | `sameChain_refl`、`sameChain_trans`、`sourceStep_monotone`、`sourceChain_monotone`、`sourceChain_trans`、`move_edge_chain`、`derive_edge_chain`、`steps_edge_chain`、`moveResult_monotone`、`applyDerivation_monotone` | 纯 `moveResult` 仅对完整指针；切片/引用移动不在模型接受边内 | `Occurrence` 以状态/事件/位置区分重复相等值，`SourceStep` 记录实际事件边（含复制、移动、派生、读写、单元格保持），`SourceChain` 为其传递闭包；任意祖先到后代不依赖根节点替代 |
| 可表示越界移动、末尾空切片、越末尾拒绝与往返恢复 | 任意正 `Stride`、有符号元素数、可表示偏移/地址及分 `inBounds` 条件 | `stepOK_of_signedByteDelta`、`stepOK_of_conditions`、`moveResult_exists_of_conditions`、`moveResult_exists_of_signedDelta`、`moveResult_roundtrip`、`moveResult_roundtrip_accessOK`/`_live`/`_readCheck`/`_writeCheck`、`fullPointerToSlice_at_extent_empty`、`fullPointer_past_extent_fails`、`slice_empty_reference_fails` | `offset ≤ extent` 不是存储不变量；访问、引用、字段和转换点按 `inBounds`/`accessOK` 检查；往返仅在两次移动均成功时成立 | 复用 `View`/`Semantics` 公共引理，不复制 Core 私有证明；越界保存只允许位置，不允许形成引用/字段/空切片；读写在恢复后仍要求单元/载荷条件 |
| 撤销后任意后缀旧凭据不复活，失败不发布 | `Step.release` 或 `Step.exitFrame` 成功；任意 `RevTrace` 后缀 | `revTrace_heapSteps`、`revTrace_frameSuffix`、`released_token_never_live`、`exited_frame_never_live`、`frameSuffix_retired`、`dead_token_rejects_success_ops`、`dead_token_operations_terminate`、`not_succeeds_terminates`、`released_old_view_moves_with_dead_token`、`released_old_copy_succeeds`、`exitFrame_none_step_preserves_outer` | 堆槽复用、其他堆/帧操作与后缀形如 `HeapSteps`/`FrameSuffix`；`exitFrame none` 不撤销外层凭据；旧复制仍可移动/复制但不能访问 | 堆凭据由 `retired_never_live` 覆盖；帧凭据由 `frameSuffix_retired` 与 `exitFrame_retired_never_live` 这类公开引理组合；失败步统一由 `failed_step_no_effect` 排除效果和后继 |
| 可信片段必须给出输入、逐步操作数约束、展开，并限制输出来源 | `FragmentContract grants pre post steps`（含 `inputs`/`input_valid`、`operands_allowed`）、已有前缀 `RevTrace start pre older` | `FragmentContract`、`OperandsAllowedList`、`StepOperandsAllowed`、`fragment_step_operand_allowed`、`OutputSpec`、`fragment_attaches`、`revTrace_append`、`revTrace_drop`、`trusted_fragment_outputs` | 外部调用的实际输入位置与效果必须由调用点/源码给出展开；不能展开的路径不设通过构造器 | 单一 `RevTrace` 组合片段与已有前缀；每步选中的指针操作数必须为片段已产生头位置、平移后的声明输入位置或静态目录授权；`transferred` 只能指向声明输入位置并核对前态视图，`granted` 只能取固定目录授权，`produced` 必须位于片段实际产生的头位置；任意前态值池位置不能直接冒充操作数或转移输出 |
| 原生实现与工作区限制 | 仅静态源码对照；无原生测试或外部验证 | §10.4–§10.6 | 词法/解析、类型推断、宏/derive 展开、ABI、分配器、运行时字节覆盖和 FFI 由其他工作项负责 | `proof/` 私有 Lean 证明与 README 对应表；入口导入仅增加私有模块 |

### 10.2 语义组织与关键不变量

- **目录与初态**：`GrantShape` 以 `pointer`/`slice`/`reference` 三种形状经 `toView?` 生成
  `View`，完整指针分支同时检查 32 位偏移/范围、授权区间、`addressFits64 (origin.base + offset)`
  与 `addressSpanFits64 origin.base 0 extent`（`grant_pointer_address_fits` 直接取出该地址前提）；
  `StaticGrant` 经 `GrantValid` 核对静态对象登记、kind、origin 与 token。`CatalogInitial` 要求
  初始 locks/frames/storage、静态对象约束、底层 `Inv` 与由 `grantValues` 生成的全部值；
  `catalog_initial_initialState` 证明空目录恰为 `initialState`，`catalog_initial_exists_of_base`
  给出非空静态目录构造，`grantValues_preserves_inv` 逐项复用 `values_prepend_preserves_inv`，
  `grantValues_contains` 把目录授权视图定位到初始值池。静态目录本身不声称为 `Core.Reachable`；
  从 `initialState` 出发的成功迹由 `revTrace_reachable` 投影到 `Core.Reachable`。
- **解析独立于安全结论**：`ResolvedOp` 为 11 类 `Op` 指定指针操作数位置（写操作区分指针值
  位置与标量字面量）；`OpOperandsAvailable` 从选择推出 `pointerAvailable`/`valueAvailable`，
  `resolved_operands_available` 对所有分支给出投影。`HistoryStep` 记录 pre/op/inputs/post/effect，
  `HistoryStep.Valid` 等于 `ResolvedOp ∧ Core.Step`，因此每个有效事件都以同一前后状态投影成
  `Core.Step`，而终止事件不会成为历史步。`RevTrace` 是唯一执行迹表示，前缀与可信片段都在同一
  关系上组合；`totalPrepends`、`revTrace_drop`、`revTrace_append` 给出头插位置计数、值池保持与
  片段拼接。
- **P1 双向溯源**：`TempOrigin` 与 `CellOrigin` 是互归纳关系。`TempOrigin.initial` 以目录
  授权为根，`allocHeap`/`allocStack` 以分配产生的规范视图为根；`copy`/`move`/`derive` 除父
  来源证明外要求 `step.inputs = [pos]`，`CellOrigin.writePointer` 要求
  `step.inputs = [posView, pos]`，因此父位置就是该成功事件实际选中的操作数而非同值他处；
  `read` 指向读前存储单元的 `CellOrigin`；`carry`/`shift` 处理值列表头插时的位置平移。
  `CellOrigin.writePointer`/`writeScalar` 记录写入事件、目标地址、覆盖后的单元与选中输入；
  `carry` 要求 `PreservesCellAt` 且地址存储不变，因此目标写/清除不能沿用旧来源。
  `ProvenanceInv` 同时维护所有当前临时值、所有存储单元及 `Inv`，`provenance_preserves_step`
  按 11 个成功 `Step` 分支维持它，`trace_provenance` 从初始目录归纳到任意前后缀。
- **P2/P3 同链结论**：`SameChain` 把共同 origin/token 与 `Within` 绑定在一处；`Occurrence`
  记录状态、事件列表、位置、临时/存储种类与视图，`SourceStep` 以实际成功事件、实际输入
  位置和已证父来源生成复制、移动、派生、读写与存储保持边，`SourceChain` 是其传递闭包。
  `sourceStep_monotone` 对每类边给出 `SameChain`，`sourceChain_monotone` 对任意祖先到后代
  的实际子链归纳；`temp_origin_root_chain`/`cell_origin_root_chain` 给出根到当前节点的
  `SourceChain`，`temp_origin_chain`/`cell_origin_value_chain` 再得到根结论与 `SameChain`。
  移动构造按 `signedByteDelta`/`stepOK` 的条件给出，恰好末尾零长度切片与越末尾失败分开处理；
  往返恢复偏移、origin、token、字节区间并保持/传递访问条件（读写的 `pointerAvailable`、单元
  存在等前提仍明确保留）。`frameSuffix` 允许堆更新改变整个 `Locks` 时跳过 `FrameSteps.refl`
  的缺口，专门证明帧字段不变与 `FrameStep` 并存时 `frameLive` 的保持。
- **失败与片段闭合**：所有终止结果通过 `failed_step_no_effect` 排除 effect 和 next state。
  `FragmentContract` 必须声明 `inputs : List Nat` 与逐项 `input_valid`，并给出同一 `RevTrace`
  的成功展开、`OperandsAllowedList grants inputs steps` 与 `OutputRef`；`OperandsAllowedList`
  对每个片段步要求 `step.inputs` 中的位置属于此前片段产生的头位置（`totalPrepends older`）、
  平移后的声明输入位置，或该位置视图为静态目录授权 `GrantValue`，`fragment_step_operand_allowed`
  直接展开单步结论。`transferred inputIndex` 必须解析到 `inputs` 中的位置且前态该位置恰为该
  视图，`granted` 必须满足 `GrantValue grants view`，`produced position` 必须满足
  `position < totalPrepends steps` 且为片段后态实际值。`fragment_attaches` 把片段迹接到已有
  前缀，`trusted_fragment_outputs` 对三种输出来源分别给出位置与 `TempOrigin`；不存在“调用
  受信”、任意前态值池位置、未声明输入或未获许可的片段内复制放行。
- **合法初态见证**：`initial_write_read_derivation` 从 `initialState` 的实际成功 `allocHeap`
  出发，在该可达状态写入分配视图并读回同一值，得到 `RevTrace initialState final events`、
  `events ≠ []`、可达前态/后态以及写/读条件；结合 `catalog_initial_initialState` 与
  `trace_provenance` 可在这条迹上得到 `TempOrigin`/`CellOrigin` 链。
  `write_read_conditions_have_instance` 与 `initial_allocation_derivation_nonempty` 分别暴露
  读写条件实例与标准初态非空推导，替代脱离对象历史的任意值池构造。

### 10.3 局部核查方式

`Closure` 的声明均为 `private`；在 `proof/` 下直接检查源码文件并在同一文件作用域追加查询：

```bash
file=YianSafety/Provenance/Closure.lean
{ cat "$file"; printf '\nnamespace YianSafety\n#check grant_pointer_address_fits\n#check temp_origin_root_chain\n#check sourceChain_monotone\n#check trace_provenance\n#check trace_pointer_root\n#check trace_storage_pointer_root\n#check read_step_origin\n#check write_then_read_succeeds\n#check write_read_conditions_have_instance\n#check initial_allocation_derivation_nonempty\n#check component_copy_executes\n#check trusted_fragment_outputs\n#check fragment_step_operand_allowed\n#check moveResult_roundtrip\n#check released_token_never_live\n#check exited_frame_never_live\n#check dead_token_operations_terminate\n#print axioms trace_provenance\n#print axioms sourceChain_monotone\n#print axioms trusted_fragment_outputs\n#print axioms moveResult_roundtrip\n#print axioms released_token_never_live\nend YianSafety\n'; } | lake env lean --stdin
```

本地检查须退出 0、无新增警告，公理仅为无公理或 `propext`、`Classical.choice`、`Quot.sound`
的子集；`Closure` 声明全部为 `private`，只在声明文件作用域可见。

### 10.4 正向源码映射（产生端 → 下游）

路径从仓库根算起；下表按“先产生端向下游追”列出静态对应。未列出的解析/类型规则是外部前提，
不把文本名称当作证明。

| 产生端/路径 | 符号与成功/失败条件 | 本模型对应/证据 | 保证方与未覆盖 |
| --- | --- | --- | --- |
| `yianc/src/analysis/lowering/literals.an` | `integer_literal`/`literal`/`identifier` 生成字面量与变量，`Var`/`Parameter` 保留引用；失败在范围/未知标识符检查返回 `AnalysisError` | 标量字面量在 `ResolvedOp` 只允许 `writeScalar`，不进入 `TempOrigin`；指针变量位置由 `ResolvedOp` 的 `values[pos]?` 选中 | `lowering` 保证字面量不冒充指针；范围/标识符诊断不进入成功事件 |
| `yianc/src/analysis/lowering/expression.an` | `expression`/`expression_expected`/`expression_argument` 处理 `Var`、`Return`、`Defer`、`DynValue`、`Delete`、`FieldAccess`、块/条件/loop；`Return` 携带返回 `HirId` | 返回值按所选分量复制/移动；`Delete` 对应 `Op.release`，`DynValue`/`DynBuffer` 对应分配/内部置零路径；条件选支与字段读进入操作数提取 | lowering 负责 HIR 类型/强制转换；模型不证明解析失败或 HIR 生成正确 |
| `yianc/src/analysis/lowering/pointers.an` | `pointer_binary`/`index`：普通指针整数加减生成 `Binary`，范围索引生成 `BuiltinKind.SliceRange`，`ArrayAccess`/`SliceAccess`/`TupleAccess` 与 `AddrOf`；指针赋值要求 place，C 指针算术要 `ffi` 函数和完整 C ABI 元素 | `moveResult`/`stepOK` 覆盖完整指针偏移（允许 `next > extent` 的可表示移动）；`SliceRange` 直接作为受限内建节点；`TupleAccess`/`FieldAccess` 按字段布局选择；C 指针与 FFI 不在模型结论内 | `lowering` 生成 HIR 节点；指针比较/跨对象规则由 D/F/FFI 工作项负责；受限预检由 `Permission` 负责 |
| `yianc/src/analysis/lowering/operations.an` | `unary`/`binary` 保留普通运算，赋值为左值写回；指针操作委托 `pointer_binary`，比较/返回路径不改变指针来源 | `copy` 对应分量浅复制；`write`/`move`/`derive` 分别由 Core 成功分支处理；比较不产生 `TempOrigin` 边 | `lowering` 区分 `place`/值；模型不把比较结果当作指针 |
| `yianc/src/analysis/lowering/sequences.an` | `dynamic_buffer` 在无 `@alloc` 权限时降级（“未初始化堆分配…否则逐元素初始化”），成功生成 `DynBuffer`；`tuple`/`array`/`repeated_array` 生成聚合值 | `allocHeap`/`allocStack` 为 `RootOrigin`；`DynBuffer`/聚合分量按 `copy_list_executes` 与 `ResolvedOp` 传播；初始化写/清存储由 `clearStorageRange` 与 `write` 事件建模 | `lowering` 保证数组/元组初始化顺序；运行时分配器/未初始化初始化状态由后续契约负责 |
| `yianc/src/analysis/lowering/conversion.an` | `convert` 做字面量/数值转换、聚合强制与 `AddrOf`/`BitCast`；`convert_function_address` 生成函数地址 | 相同完整视图转换可保持 `SameChain`；重设基址/位转换（`BitCast`）不硬套同源结论，仅作为受限/FFI 外部路径 | `convert` 的语义转换由源码类型规则保证；重解释与函数地址不在普通指针结论 |
| `yianc/src/analysis/lowering/arguments.an`、`calls.an`、`methods.an` | `borrow_arguments` 把调用实参借出为 `SourceArgument`；`call`/`invoke`/`call_with_receiver`/`call_values` 生成 `Call`/`Invoke`/`MethodCall`；`method`/`method_arguments`/`method_receiver` 显式构造接收者 `AddrOf` 并适配 `apply_deref_path` | 形式参数/返回/接收者按 `Component` 列表扁平化为同一输入快照位置，`component_copy_executes` 覆盖重排/重复；缺分量由 `pointerItems?_sound`/`pointerItems?_complete` 与 `component_missing_cannot_execute` 排除在完整执行之外 | `lowering/calls` 与绑定规则保证调用约定；递归/未知外部调用不得仅凭“调用受信”直接通过，需 `FragmentContract` 展开 |
| `yianc/src/analysis/lowering/aggregate.an`、`patterns.an`、`closure.an`、`trait_object.an`、`control_flow.an` | `construct`/`variant`/`field` 生成构造与 `FieldAccess`；`pattern_binding`/`test_pattern` 生成模式绑定/条件；`closure` 生成 `HirKind.Closure` 捕获；`make_trait_object`/`dynamic_method` 生成 trait object 调用；`branch` 合并分支 | 字段选择由 `fieldReference`/`ResolvedOp` 承接；捕获、模式绑定和分支合流按 `Component` 的选定分量复制；动态方法调用的接收者与实参按位置传播；分支不改变已选输入集合 | 模式测试/条件分支的运行时选择由源码语义保证；闭包环境布局与 trait object 分派实现由后续工作项核对 |
| `yianc/src/analysis/lowering/builtins.an` | `builtin` 处理 `SizeOf`/`Implements`/`Append`/`Write`/`Print`/`Panic` 与 FFI/受限内建、`SliceRange`/`SliceFromParts` 等；返回 `HirKind.Builtin` | 普通内建不产生指针来源；受限 `Alloc`/`Realloc`/`SliceRange`/`SliceFromParts`/`SliceGet*` 的 AST 节点由 `Permission` 判权限；内部生成的 `SliceRange` 由 lowering 形状产生，不能伪造 `internal` 标签 | `Permission` 的 E501/FFI 边界；原生内建实现/内存效果由 D/E/F |
| `lib/src/core/pointer.an`、`slice.an`、`str.an` | `pointer.index(Range)` 用 `@slice_from_parts(start,len)`；`Slice.as_struct` 取 `@slice_get_ptr`/`@slice_get_len`，`index`/`get`/`first`/`last` 及 `str.as_slice`/`from_slice_unchecked` 走受限内建或公开包装 | `SliceContracts`/`VecContracts`/`StringContracts` 契约；`Provenance` 对普通 `slice` 视图、空尾、越界与返回/回调来源给出模型链；受限内建建视图必须由调用边界建立有效跨度 | 标准库包装的实现对应由 E；`@slice_from_parts`/`@str_from_parts` 的入口合法性由权限边界与库不变量共同承担 |
| `yianc/src/analysis/lowering/control_flow.an`、`yianc/src/codegen/cfg/model.an` | CFG `Operation`：`Load`/`Store`/`Call`/`Invoke`/`Address`/`Extract`/`FieldAddress`/`EnumPayloadAddress`/`PointerOffset`/`PointerDifference`/`IndexAddress`、`Return`、`Drop`、`Alloc`/`Release` 等；`GuardSite`（`AfterAllocation`/`BeforeRelease`/`AfterArgumentLoad`/`SliceRange` 等） | `HistoryStep` 的 `allocHeap`/`allocStack`/`release`/`move`/`derive`/`read`/`write` 对应 CFG 语义操作；`Address`/`FieldAddress`/`IndexAddress` 按 `Initial`/`fieldReference`/`copy` 的模型边界；指针算术/比较不产生新授权链 | CFG 生成与类型化操作保持由编译器前端；CFG 优化（inline/eliminate/cleanup）未在模型内证明 |
| `yianc/src/codegen/llvm/pointer/allocation.an`、`memory.an`、`lifetimes.an` | `allocate_fat` 检查 `FAT_HEAP_MAX_BYTES` 并写 8 字节头/返回 fat 地址；`checked_heap_base` 只允许根偏移 0 释放；`release_fat`/`reallocate_fat` 释放旧槽并发新凭据；`pointer_offset` 计算 `stepOK` 并检查 `S004`；`lifetimes.build`/`escaped`/markers 跟踪局部和返回生命周期 | `allocHeap`/`release`/`moveResult`/`FrameSuffix`/`exitFrame`/`released_token_never_live` 对应成功与失败边界；释放后根偏移非 0 由 `checked_heap_base`/`release` 拒绝；`realloc` 旧视图失败由 `FrameSuffix`/堆步进覆盖；`lifetimes` 的事件边界对应栈帧撤销 | LLVM lowering 的内存/ABI 正确性与运行时 C 锁表由 D/F/运行时负责；模型不证明 LLVM 位级实现 |
| `yianc/src/codegen/llvm/pointer/representation.an`、`safety.an`、`checks.an` | `make_full_pointer`/`make_view`/`make_place_pointer` 构造 24/16/16 B 视图；`pointer_cast` 区分引用/切片/指针与 `BitCast`；`check_pointer_span`/`live`/`check_access`/`check_in_bounds`/`check_view`/`enter_frame`/`frame_lock`/`end_frame` 执行 offset≤extent、extent、64 位地址与 live 检查；`safety_check` 插入访问/边界/复制检查 | `Core.Semantics` 的 `Step` 成功条件、`View` 的 `authorized`/`accessOK`、`Provenance` 的 `moveResult_roundtrip_*`、`read_step_origin`、`released_token_never_live` 对应其模型；末尾/越末尾拒绝与 `S001`/`S002`/`S003`/`S004`/`S006`/`S007` 语义分离见 §7.1 | LLVM IR 生成与运行时检查实现保持为外部保证；C1 负责字节级覆盖、未初始化与 `memcpy` 两端范围 |
| `yianc/src/analysis/resolution/...`、`yianc/src/analysis/passes/restricted.an`、`Authority/Permission.lean` | `inject_prelude`/`derive`/`restricted` 生成与重检；`accepted_authorized`/`scan_authorized`/`generated_rechecked`/`walkSelected`/`internal_origin` 给出前端权限归属 | `Permission` 的 `Grant`/`Authorized`/`InternalOrigin` 模型与 §9 表；普通生成节点不伪造 `internal` 来源；FFI/受限节点须经 A 的包权限与目标单元权限 | A 只保证权限归属；B 的普通来源链不替代 A 的 E501/FFI 判定，D/E/F 继续核对运行语义 |

### 10.5 反向源码映射（LLVM 构造、装载与返回点反查）

| 反向观察点 | 应能反查到 | 对应模型结论/未覆盖 |
| --- | --- | --- |
| `make_full_pointer`/`make_view`/`make_place_pointer` 构造结果 | 构造前完整视图的来源、同一 origin/token、子区间包含或新分配根 | `TempOrigin`/`CellOrigin` 的构造与 `sameChain_trans`；新增完整根只能由 `allocHeap`/`allocStack` 的规范结果或初始授权产生；`pointer_cast` 重设表示时若不属于可投影复制则列为外部路径 |
| `index_address`/`IndexAddress`/`PointerOffset` 装载并生成地址 | `stepOK` 的 `base+next` 地址条件、`stepOK_fitsOffset32`、`stepOK_offset_eq`；越界保存不生成访问 | `moveResult_exists_of_conditions`、`moveResult_roundtrip`；`fullPointer_past_extent_fails`；访问点再由 `accessOK`/`inBounds` 检查 |
| `FieldAddress`/`FieldAccess`/`EnumPayloadAddress`/`FieldAt` | `FieldLayout`、基元素对齐/步长、`fieldReference` 授权包含 | `Core.View.fieldReference_preserves`/`fieldReference_slice_element`、`ResolvedOp` 字段操作；字段布局的 ABI 对齐由源码映射假设 |
| `Load` 从 `storage` 读取类型化单元 | 最近仍生效的 `write` 事件及其选中输入值 | `CellOrigin` 的 `writePointer`/`writeScalar` 与 `Carry.PreservesCellAt`；`trace_storage_origin`、`read_step_origin`；宽度不匹配/未写入在 `ReadCheck` 失败；字节级重叠留给 C1 |
| `Store`/`memcpy`/`@memcpy` 写入与复制 | 被写入的 `value` 是否从前态值位置选中；源的独立来源保持 | `write_then_read_succeeds`、`moveResult`/`TempOrigin` 仅对指针值传播；`SlotCopySpec`/`Vec`/`String` 契约处理库层复制；重叠/部分字节覆盖不由本模型推出 |
| `Return`/调用返回/回调返回值 | 调用的形式输出是否来自声明的输入位置、调用前值或本次分配；闭包捕获与回调状态 | `Component`/`component_copy_executes`、`FragmentContract`/`OperandsAllowedList`/`trusted_fragment_outputs`；每步操作数限于片段产生头位置、平移后的声明输入或静态目录授权；`transferred` 输出必须经 `inputs` 定位到实际输入，静态授权输出须为 `GrantValue`，新产生输出只来自 `totalPrepends` 头位置；未展开的外部调用明确未覆盖 |
| `release_fat`/`end_frame` 后的旧值装载 | 旧凭据不再 live，旧视图的读/写/释放终止；成功 move 不检查 live 但不能因此复活访问 | `released_token_never_live`、`exited_frame_never_live`、`dead_token_operations_terminate`、`released_old_view_moves_with_dead_token`、`released_old_copy_succeeds`；`end_frame` 未取得凭据时 `exitFrame_none_preserves_outer_live` |
| `safety_check`/`check_access`/`check_in_bounds`/`check_view` 插入的运行时检查 | `View.accessOK`、`inBounds`、`live`、`CellValid` 的前提 | `Core.Semantics`/`Core.Invariant` 检查与 §7.1 语义错误映射；运行时 `S001`/`S002`/`S003`/`S004` 不进入来源事实，只拒绝访问；B 不代替 LLVM/C 实现验证 |

### 10.6 剩余假设、未覆盖项与保证方

- **模型内已证**：在 `CatalogInitial` 与合法成功 `RevTrace` 下，任意前缀临时值与存储单元有
  目录/分配根；实际 `SourceChain` 的任意子链保持 origin/token 与区间包含；来源边父位置与
  `HistoryStep.inputs` 绑定；静态完整指针授权检查 `base + offset` 与 `base + extent` 地址；
  可表示移动/往返/末尾/越末尾边界；撤销后任意后缀旧凭据不 live，失败步无效果/后继；复制
  分量、可信片段的逐步操作数限制与拒绝、输入/目录/产生位置输出定位；`initialState` 的迹
  投影到 `Core.Reachable` 并有实际分配后写读的非空推导。
- **源码对应依赖**：词法/解析、类型检查、宏/derive 展开、声明解析和 lowering 的 HIR 构造由
  前端保证；`convert` 中的 `BitCast`/地址重设、C 指针、FFI 地址及 raw 模式不在普通指针模型内；
  分配器真实地址/对齐/隔离、LLVM 位级布局、运行时 S001/S002/S003/S004 检查及 C 回调外部内存
  由编译器和运行时工作项承担。原生测试、全量回归、基准与工具链刷新不在本次执行授权内。
- **边界**：本模型只把普通源码/生成路径投影到 `State`/`Step`；受限内建、FFI 和公开包装的
  权限准入由 §9 的 A 负责，字节覆盖、字节级初始化/重叠、受限实现、库包装和整程序对应分别
  交给 C/D/E/F；`FragmentContract` 不接受无展开的外部调用，也不把历史对象相同或输出满足
  局部安全性当作通过条件。
