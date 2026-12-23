# YIAN 内存安全形式化

`YianSafety` 是用于建模 YIAN [内存安全机制](../docs/security.md) 的 Lean 4 库。
通过 [YianSafety.lean](YianSafety.lean) 统一导入整个库。所有公开声明都位于 `YianSafety` 命名空间。

| 目录 | 职责 | 模块 |
| --- | --- | --- |
| [Core](YianSafety/Core/) | 定义内存模型，证明每一步操作和有限执行轨迹的安全性 | [Lifetime](YianSafety/Core/Lifetime.lean) → [View](YianSafety/Core/View.lean) → [Semantics](YianSafety/Core/Semantics.lean) → [Invariant](YianSafety/Core/Invariant.lean) → [Safety](YianSafety/Core/Safety.lean) |
| [Analysis](YianSafety/Analysis/) | 分析 Live 检查的复用条件和指针元数据的必要性 | [LiveReuse](YianSafety/Analysis/LiveReuse.lean)、[Metadata](YianSafety/Analysis/Metadata.lean) |
| [Authority](YianSafety/Authority/) | 前端包归属、受限预检、声明可见性、FFI 与派生/内部生成权限边界 | [Permission](YianSafety/Authority/Permission.lean)（全部声明为 `private`，在声明文件作用域核查） |
| [Provenance](YianSafety/Provenance/) | 普通指针的产生、传播、来源回溯、范围边界与撤销后缀 | [Closure](YianSafety/Provenance/Closure.lean)（全部声明为 `private`，在声明文件作用域核查） |

阅读核心证明时可按箭头顺序从 `Lifetime` 开始。`Analysis`、`Authority`、`Provenance` 与 `Core` 新增辅助定理和分类均保持 `private` 并通过模块内 `import all` 复用；只有 `ByteRange.disjoint`、`ReadKind`、`Value.readKind` 是新增公开声明（另有 `View.pointer` 的 `dataAt` 坐标迁移及既有公开定理的签名迁移）。`proof/YianSafety.lean` 导入 Core、Analysis、Authority 与 Provenance 模块，普通导入不暴露私有声明。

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

`Analysis`、`Authority` 与 `Provenance` 下的声明均为私有，在各自声明文件内核查。所有定理只使用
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
| `YianSafety.Core.View` | `ByteRange`、`Within`、`Origin`、`View`（`pointer` 含对象内 `dataAt`，授权区间为 `[dataAt, dataAt+extent)`；`bytes` 从 `dataAt` 起，`rootOffset = dataAt + offset`，`accessOK` 的 `accessOffset` 为对象坐标且 `inBounds` 基址为 `origin.base + dataAt`）、`ViewStep`、`ViewSteps`；新增公开判据 `ByteRange.disjoint`；交叠分类 `ByteRange.OverlapClass`、`byteRange_overlap_classification`、`byteRange_disjoint_iff_contains`、区间保持与 `strideRange_disjoint` 辅助引理为 `private`（文件作用域核查）；`stepOK`、`inBounds`、`fullPointer_slice_within`/`pointer_reference_within`/`fullPointerToSlice`/`fullPointerToReference`（均按 `dataAt` 平移）、`sliceToReference`、`fieldReference`；`view_monotone`、`view_steps_monotone`、`access_within_view`、`access_within_origin`、`fieldReference_slice_element`、`sliceToReference_none_of_not_live`、`sliceToReference_succeeds` |
| `YianSafety.Core.Semantics` | `ObjectId`、`Object`、`Cell`、`State`、`Initial`、`Op`、`Effect`、`Outcome`、`Step`、`Reachable`、`StepSucceeds`；新增公开 `ReadKind`、`Value.readKind`；`Value.width`/`View.storageWidth`；完整半开区间语义的 `setStorageAt`/`clearStorageRange` 及其查询/更新辅助引理为 `private`（文件作用域核查）；共享操作检查 `AllocHeapCheck`、`ReadCheck`（含 `expected`）、`WriteCheck` 等；`pointerAvailable`、`valueAvailable`、`accessOK`、`deleteOK`、`ActiveId`；`initialState`、`initialState_reachable` |
| `YianSafety.Core.Invariant` | 具名结构 `Inv`（17 个字段）；`StoragePositive`/`StorageCellsDisjoint`/`StorageWellFormed`、`initial_storageWellFormed`、`reachable_storageWellFormed`、存储保持辅助引理为 `private`（文件作用域核查）；`initial_inv`、`preserve`、`reachable_inv`、`live_iff_active`、`unique_delete_root`、各操作 `*_preserves_inv`、`write_ok_strict_region`、`write_storage_other`（含 `ByteRange.disjoint` 前提）、`read_after_write_succeeds`、`pointer_write_read_source`、`stale_view_ops_fail`、`release_after_release_fails`、`e3_alias_release_fails` |
| `YianSafety.Core.Safety` | `SafeEffect`（读取分支按效果值推导预期种类）、`SafeOutcome`、`TraceSafe`、`Run`；`safe_effect_of_step`、`step_safe`、`run_traceSafe`、`memory_safety`、`step_total`、`step_terminated_of_not_succeeds`、`memory_safety_nonempty` |
| `YianSafety.Provenance.Closure` | `StaticGrant`/`GrantShape`、`CatalogInitial`、`ResolvedOp`、`HistoryStep`/`RevTrace`（`HistoryStep.PreservesCellAt address width`）、`TempOrigin`/`CellOrigin`/`RootOrigin`、`Occurrence`/`SourceStep`/`SourceChain`、`ProvenanceInv`；`trace_provenance`、`temp_origin_chain`、`sourceChain_monotone`、`trace_pointer_root`、`trace_storage_origin`、`read_step_origin`、`write_then_read_succeeds`、`initial_write_read_derivation`、`initial_allocation_derivation_nonempty`、`copy_list_executes`、`component_copy_executes`、`trusted_fragment_outputs`、`moveResult_roundtrip`、`released_token_never_live`、`exited_frame_never_live`、`dead_token_operations_terminate` |

其中 `Inv` 包含对象身份唯一、临时值与存储中指针的来源、类型化存储单元归属与载荷来源、
锁帧/键约束、活动记录与凭据对应、活动区间隔离、历史堆/帧键上界以及非活动堆键严格落后
当前槽键。历史对象表、活动表与快照仅用于证明；运行时可见的 `Step` 检查不查询历史表。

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
  - `read` 要求 `pointerAvailable`、`accessOK`、存储地址处有单元且
    `cell.content.width = byteCount`、`cell.content.readKind = expected`，并显式要求
    `0 < byteCount`；`expected` 由操作请求显式给出，不从读取结果反推；
  - `write` 要求 `pointerAvailable`、`valueAvailable`、`value.width = byteCount`、
    `0 < byteCount` 与 `accessOK`；正宽写入在目标起点建立新单元并移除所有与写入区间相交的旧单元，
    零宽写入不改变存储但成功步仍被 `0 < byteCount` 拒绝。
- `ProvenanceInv` 另以 `CatalogInitial` 固定初始静态授权目录：初始锁为 `initialLocks`、帧为空、存储为 `emptyStorage`、对象全为静态登记且底层注册态满足 `Inv`，`values` 必须由目录中的 `GrantShape` 生成并经 `grantValues_preserves_inv` 建立 `Inv`；`GrantShape.toView?` 对完整指针独立检查 `offset`/`extent` 位宽、授权区间 `[dataAt, dataAt + extent)`、`base + dataAt + offset` 与 `base + dataAt + extent` 的 64 位可表示性。空目录与 `initialState` 兼容，非空目录只由 `catalog_initial_exists_of_base` 构造，不把静态目录声称为 `Core.Reachable`；从 `initialState` 出发的成功迹通过 `revTrace_reachable` 投影到 `Core.Reachable`。历史记录 `ResolvedOp` 要求每个指针操作数由前态 `values` 的某个位置选出，标量字面量不引入来源；`TempOrigin`/`CellOrigin` 的复制、移动、派生与指针写入把父位置绑定到该步记录的 `HistoryStep.inputs`。
- `memory_safety` 不要求调用者预先知道 `Inv`、活动表、历史对象表或来源关系；这些由
  `reachable_inv`、`live_iff_active`、`initial_inv` 与 `preserve` 从初态和步进推出。
- 操作数、存储单元与效果在步前状态解释；`SafeEffect` 不读取后态，也不添加额外的运行时
  历史检查。

### 3.2 明确的实现/布局契约

- 固定合法布局与 ABI 宽度：完整指针 24 字节、切片/`str` 24 字节、普通引用 16 字节；具体布局与
  `View` 的授权关系由 `View.authorized` 和 `View.accessOK` 表达。完整指针的两个 32 位字段只约束
  偏移与范围位宽（`fullPointerFieldsFit32`）；`offset ≤ extent` 不是存储不变量，而由 `inBounds`
  在访问、引用、字段和切片构造点要求。`View.pointer` 的对象内位置由 `dataAt` 表示，授权区间为
  `[dataAt, dataAt + extent)`；移动以 `origin.base + dataAt` 为基址，`next` 仍为局部偏移，
  `rootOffset = dataAt + offset`，`accessOK` 的对象坐标不重复加 `dataAt`。`initialView` 以
  `dataAt=0`、偏移 0 和请求范围构造，`moveResult` 保留 origin/token/dataAt/extent 与原授权并
  以 `stepOK` 约束结果局部偏移；越界偏移可暂时保存并在退回后恢复范围/凭据。读取种类 `ReadKind` 区分标量、
  完整指针、切片（带 `Stride`）和引用（带 `Stride`）；`Value.readKind` 由值的视图形态导出。
- 分配器返回的原点满足 `fitsExtent32 origin.requested`，且与所有活动对象满足
  `FreshOrigin`（源不同且请求区间与活动对象请求区间按 `OriginsDisjoint` 隔离）。分配清理
  `clearStorageRange` 删除起点落入清理区间或旧单元与清理区间相交的所有记录，并保留与清理区间
  不相交的记录；清理长度为零是恒等变换。
- 存储是地址到类型化单元的部分函数，单元按完整半开区间 `[address, address + width)` 占据空间。
  `setStorageAt` 正宽写入在自身地址原样安装新单元并删除其他与写区间相交的旧单元；地址相同且
  原为空时可以新建单元，非相交写入保持旧单元；`clearStorageRange` 删除起点落入范围及从前方
  跨入范围的单元。正常可达存储不含零宽记录且单元两两不重叠（`StorageWellFormed`）。读取要求
  步前在目标地址有同宽、同种类单元；不同种类的等宽值不能互读，写入后读回已知值时由
  `value.readKind` 选择预期种类。模型不追踪字节级未初始化状态；未写入地址由 `Step.read_fail`
  终止。
- 指针值整体复制；指针的来源在对象历史中表示，来源身份与活动记录分离。运行时 `live`
  按凭据类别检查且不查询历史表：堆凭据比较槽保存键与凭据键；帧凭据要求
  `token.key.val ≠ 0 ∨ token.depth.val ≠ 0`（凭据字非零）且对应深度槽保存键等于凭据键；
  静态槽比较固定 `staticKey` 与凭据键。
- 证明核为 Lean 4.37.0 标准库；所有定理只使用无公理或 Lean 标准逻辑公理
  `propext`、`Classical.choice`、`Quot.sound` 的子集。

### 3.3 未验证与未建模范围

本库覆盖 Core 的 11 类操作与有限执行轨迹、`Analysis.LiveReuse`/`Metadata`、前端权限模型 `Authority.Permission` 和普通指针来源模型 `Provenance.Closure`；不证明原生实现、外部 C 执行、FFI、受限原语包装或标准库安全：

- 原生实现、LLVM/C 位向量语义与机器码等价性；本库与源码的对应为静态核对，未运行或验证原生程序。核心模型的 `ReadKind` 是证明层的表示种类，不是新增运行时标签；原生 `Load`/`Read` 与 `Store`/`Write` 的 LLVM 指令按前端选定的静态类型生成，错读、部分重写、非法别名及未初始化读取由前端类型/确定赋值规则或可信调用方排除，本库不声称存在额外运行时种类检查。
- 初始指针/布局可信性、分配器地址对齐与物理隔离的实现正确性、真实 LLVM/ABI 字段与枚举布局的机器映射、word 位宽编码的单射性以及运行时清理/初始化状态跟踪的实现正确性；库内只能使用上述显式契约与 `FreshOrigin` 前提。`View` 构造不蕴含任意 `Nat` 地址满足 `addressFits64`，抽象状态上的完整字段保持定理不假设机器表示前提。
- 零大小元素的存取、任意字节重解释、分散字段写合并、字节拆解再组装与真实编码往返、逐字节搬移的中间态、并发、raw 模式、FFI、受限原语、检查消除、完整源码类型检查与前端类型健全性。
- 运行时初始化状态跟踪、对象比较/求差，以及标准库包装、受限实现、FFI 和整程序对应；这些属于后续工作或外部实现范围。
- `Provenance.Closure` 未证明原生编译器把源码投射为精简 `State`/`Op`/`Step` 的忠实性：初始授权目录的真实性、`borrow_arguments` 的分量扁平化、宏/派生生成、ABI 布局、FFI/raw 以及指针比较的跨对象行为由源码对应与外部假设承担；`FragmentContract` 对无法展开的外部调用不提供通过构造器。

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
| `read` | `read_ok` | `read_fail` | `read_preserves_inv`；`StorageTyped`/`CellValid`；要求同址、正宽度、宽度匹配与 `readKind = expected`；`read_after_write_succeeds` 按已知写入值种类回读；`read_ok_value_width`/`read_ok_positive_width`/`read_succeeds_ignores_objects` |
| `write` | `write_ok` | `write_fail` | `write_preserves_inv`；`write_stores_cell`、`write_storage_other`（要求旧单元与写区间 `ByteRange.disjoint`）、`write_ok_strict_region`；正宽写入清除所有相交旧单元；`pointer_write_read_source` |

`Step` 共 21 个构造子：11 个成功分支与 10 个终止分支；`step_total` 对 11 类 `Op` 给出
成功或终止二分，`failed_step_no_effect` 对全部终止分支给出无用户效果与无后继。

### 4.2 视图形态与派生覆盖

| 对象/视图 | 覆盖内容 |
| --- | --- |
| 完整指针 | 24 B；`stepOK` 有符号步进、32 位结果偏移、64 位地址；`fullPointerFieldsFit32` 只约束偏移/范围位宽；`inBounds` 在访问与转换点要求 `offset ≤ extent` 与完整跨度；相反成功步进恢复原偏移，越界保存不能形成引用、字段或空切片；`ReadKind.pointer` 读取需存储单元种类匹配 |
| 切片 | 24 B；`fullPointerToSlice`、`subSlice`、`sliceToReference` 的 `sliceViewCheck`；末尾空切片允许但不能转引用；`ReadKind.slice stride` 同时核对步长 |
| 单元素引用 | 16 B；`fullPointerToReference`、`sliceToReference`、`fieldReference`；访问要求完整元素跨度；`ReadKind.reference stride` 同时核对步长 |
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
| R001 | `CatalogInitial` 固定初始授权，`GrantShape.toView?` 检查表示位宽、授权区间及 `base + offset`/`base + extent` 地址；`ResolvedOp` 只从前态值位置选择指针操作数，标量不引入来源；所有成功操作投影为同一前后状态的 `Core.Step`，解析失败不生成有效事件；从 `initialState` 的迹投影到 `Core.Reachable`；`Core` 的完整区间存储更新与 `ByteRange.disjoint` 是这些事件和保留条件的公共语义 | `selected_pointer_available`、`resolved_operands_available`、`grant_pointer_address_fits`、`trace_event_core_step`、`provenance_initial`、`revTrace_reachable` |
| R002 | 临时位置和存储单元分别沿 `TempOrigin`/`CellOrigin` 回溯源到目录授权或规范分配结果；复制、移动、派生和指针写入的父位置绑定到实际事件 `step.inputs`，写入载荷追到该次写入选中的输入，读取追到读前最近仍生效的存储单元；`HistoryStep.PreservesCellAt address width` 要求后续步不与该完整区间相交，`CellOrigin.carry`/`SourceStep.cellCarry` 共享同一条件；任意分量平面选择按原快照执行复制，缺少分量不能完成；合法分配后的写读见证与标准初态非空推导存在 | `provenance_preserves_step`、`trace_provenance`、`trace_pointer_origin`、`trace_storage_origin`、`cell_origin_pointer_payload_traced`、`read_step_origin`、`write_read_conditions_have_instance`、`initial_allocation_derivation_nonempty`、`copy_list_executes`、`component_missing_cannot_execute`、`component_copy_executes` |
| R003 | 实际传播事件构成 `SourceStep`/`SourceChain`；任意祖先到后代的来源子链保持 origin/token 与 `Within`；允许可表示越界移动、恰在末尾形成空切片并拒绝转换，越末尾拒绝全部构造，往返恢复范围和访问条件 | `sourceStep_monotone`、`sourceChain_monotone`、`temp_origin_chain`、`cell_origin_value_chain`、`move_edge_chain`、`derive_edge_chain`、`sameChain_trans`、`moveResult_exists_of_conditions`、`moveResult_roundtrip`、`fullPointerToSlice_at_extent_empty`、`fullPointer_past_extent_fails`、`slice_empty_reference_fails` |
| R004 | 堆释放和栈帧退出后，沿任意后续后缀旧凭据永不 live；旧凭据的读、写、释放均终止且无效果/后继，而已复制的旧视图仍可移动或复制 | `released_token_never_live`、`exited_frame_never_live`、`frameSuffix_retired`、`dead_token_rejects_success_ops`、`dead_token_operations_terminate`、`released_old_view_moves_with_dead_token`、`released_old_copy_succeeds` |
| R005 | 复用 Core 的 `State`/`Step`/`Inv`/`pointerAvailable`，新增模块全为私有，入口仅导入；可信片段必须给出实际输入位置、展开迹、每步合法操作数约束和显式输出定位 | `FragmentContract`、`OperandsAllowedList`、`StepOperandsAllowed`、`fragment_step_operand_allowed`、`trusted_fragment_outputs`、`fragment_attaches`、`revTrace_append`、`revTrace_drop`、`trace_provenance`；公开入口检查见 §1 |

## 5. Analysis 声明概览

`Analysis` 的声明均为私有，需在各自声明文件作用域检查。

- `LiveReuse`：`LiveWord`、`CheckLoc`、`FactState`、`FactEffect`、`AccessFailure.notLive`/`.spatial`、`AccessResult`、`witnessDominates`、`readBody`/`readRetained`/`readSkipped`（均检查 `width`、`0 < byteCount` 与 `cell.content.readKind = expected`）、`read_skip_equiv_of_live`/`read_second_same_credential_ok`/`read_retained_fails_without_live`/`read_spatial_failure_survives`/`read_storage_missing_survives`/`read_kind_mismatch_survives`/`read_kind_mismatch_both_paths`/`read_width_mismatch_survives`/`read_width_mismatch_both_paths`/`skipped_read_still_checks_kind`、`same_address_reload_differs`、`RWSeq`/`rwSeq_preserves_live`/`rwSeq_live_of_live`/`rwSeq_factSound`、`retain_fact_sound`、`joinTwo`/`joinTwo_has_same_witness`/`joinTwo_drops_single_witness`/`joinTwo_drops_different_witness`/`join_sound`、`diamond_joined_fact_sound`、`exit_frame_kills_credential`/`scope_exit_removes_witness`、`decideCheck`/`decide_omitted_has_sound_witness`/`decide_kept_without_witness`、`first_check_failure_is_retained`/`skipped_read_still_checks_space`、`invalidation_transitions`（每类失效各一项）。
- `Metadata`：`baseline_widths`、`reachableOrigin_fresh`、`heapState_reachable`、`movedStep`、`rootPtrBits_fields`/`interiorPtrBits_fields`、`root_interior_hidden_offset`、`moved_lockQuery_equal`、`offset_deleteOK_separation`、`extent_separation`（字段级）、`word_separation`（字段级）、`metadata_hidden_fields_not_recoverable_for_operation`。

## 6. 前端权限边界（Authority.Permission）

[Permission.lean](YianSafety/Authority/Permission.lean) 是 `middle-end` 前端权限分类的可执行精简模型。它把源码路径字符串与图内包身份分开表示，由包图和单元登记计算两个权限位，并按阶段检查受限内建、声明访问、FFI 使用、派生展开及内部 lowering 事件。模块使用 `module`、默认标准环境、`namespace YianSafety`，全部声明均为 `private`；入口 `YianSafety.lean` 普通导入该模块，不扩展、删除或修改公开 API。声明只在该文件作用域内可见，外部 `import YianSafety` 或 `import YianSafety.Authority.Permission` 均不可直接访问其内部结论。

### 6.1 局部检查与公理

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

### 6.2 模型结论与调用方式

| 领域 | 主要定义与私有结论 | 含义 |
| --- | --- | --- |
| 包归属与权限位 | `Graph`、`Package`、`permissionsAtLocation`、`permissionsOfUnit`、`WellFormed`、`owner_unique`、`permissions_local`、`permissions_owner_consistent`、`same_name_owner_same_package`、`permissions_ignore_dependency_change`、`ownerless_import_lookup_no_permission` | 权限只由当前图中单元位置 → 唯一 owner → 该 owner 的两个布尔标志给出；无 owner 或未登记单元默认两位为假；依赖边只影响导入查找与依赖资格，不授予来源权限，也不随依赖传播。`permissions_local` 说明固定位置、owner 和包标志时，改依赖、其他包权限、调用者或别名不改变该单元两位。 |
| 接受/拒绝抽象 | `CheckResult := Option Unit`（`none` 接受，`some ()` 拒绝）、`CheckOutcome`（构造子 `accepted`、`rejected`）、`checksInOrder`、`checksThen` | 仅保留接受/拒绝结果，不编码诊断结构、错误码、阶段或失败位置；保留安全检查顺序、短路与各阶段、每个 `Expr` 构造子的接受条件。 |
| 受限预检与扫描 | `BuiltinKind`（30 个构造子）、独立分类谓词 `isRestricted`/`isFfiBuiltin`/`isUnrestricted` 与分组列表、`builtin_partition`、独立归纳关系 `OccursRestricted`、`scanRestrictedExpr`/`scanRestrictedList`、`checkRestrictedExpr`、`scanRestrictedExpr_none_iff`、`scanRestrictedList_none_iff`、`checkRestrictedExpr_none_iff`、`check_false_none_no_occ`、`occurs_unit`、`scan_authorized` | 分类不接受调用方填写的“安全”标志；`builtin_partition` 由独立列表与直接谓词核对 11+4+15=30、全构造子、互斥与两两不相交。扫描器按源码顺序先查本节点再递归子树；`scanRestrictedExpr_none_iff` 证明无权限时扫描成功当且仅当不存在任何受限出现，覆盖全部构造子（嵌套参数、未选 `comptime` 分支、`sequencePattern`、`callableBody` 等）。模型不构造有序首错诊断；权限位为真时短路跳过专门扫描，规格侧由 `scan_authorized`/`Authorized.restricted` 对原树与派生树全部受限出现独立量化。 |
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

`CheckOutcome.accepted` 结论只表示在该精简模型下任意 `Graph` 与 `Program` 的检查通过蕴含独立的 `Authorized` 条件；不推出反向命题，也不证明原生编译器完整正确性。`accepted_nonempty_witness` 给出非空已接受程序，同时包含普通调用、受信泛型定义体内的受限出现和实际检查成功；`restricted_occurrence_without_permission_rejected`、`generated_occurrence_without_permission_rejected`、`invisible_reference_rejected`、`generic_call_without_body_rejected`、`import_package_mismatch_rejected` 从总定理投影推出一般否定结论，不以空拒绝列表作证。

### 6.3 30 个内建的核对分组

对照 `yianc/src/frontend/ast/atoms.an` 的 `BuiltinKind` 全部 30 个构造子、`spelling()`、`from_text()` 和 `analysis/passes/restricted.an` 的 `RestrictedVisitor`：

| 分类 | 数量 | 构造子（`BuiltinKind`） | 预检行为 |
| --- | --- | --- | --- |
| 非受限（仍递归检查嵌套表达式） | 11 | `SizeOf`、`AlignOf`、`Implements`、`Panic`、`RuntimeFail`、`Append`、`Write`、`Print`、`Println`、`Eprint`、`Eprintln` | 不要求 `allow_restricted`，继续遍历参数 |
| FFI 专用 | 4 | `FfiAddr`、`FfiParts`、`FfiNull`、`FfiPtrCast` | 不由 E501 受限扫描拦截；另由 FFI lowering 要求当前函数 `is_ffi`（E499） |
| 受限 | 15 | `Undef`、`Dangling`、`BitCast`、`Alloc`、`Realloc`、`AssumeInit`、`MemCopy`、`SliceFromParts`、`SliceRange`、`SliceGetPtr`、`SliceGetLen`、`StrFromParts`、`StrGetPtr`、`StrGetLen`、`ArgBytes` | 直接出现在源 AST 时要求所属单元包的 `allows_restricted`，否则 E501 并指向该节点位置 |

`from_text` 对完整 30 个拼写都有对应，未知拼写由解析阶段报错而不是作为普通内建通过预检。`builtin_partition` 证明 11+4+15=30、全构造子覆盖，并用独立的分类谓词 `isRestricted`/`isFfiBuiltin`/`isUnrestricted` 与独立分组列表核对每项归属和互斥；模型以一般定理覆盖嵌套出现、未选分支仍被扫描及权限独立性：`restricted_occurrence_rejected` 对任意出现推导拒绝，`restricted_branch_occurrence_rejected` 覆盖条件的任一分支，`ffi_permission_does_not_allow_restricted` 证明 `perm.ffi = true` 且 `perm.restricted = false` 仍拒绝受限内建；FFI 内建不属受限分组由 `builtin_partition` 的互斥性及 `scanRestrictedExpr_none_iff` 推出。

### 6.4 源码对应与阶段边界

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
| 指针/切片路径（与 proof 既有模型对接） | `docs/security.md §5`、`docs/grammar/08.expressions.md`、`16.runtime_errors.md`、`yianc/docs/dev/10.cfg_ir.md`、`12.llvm_codegen.md`、`codegen/llvm/memory.an` | 运行时 `S001`（越界/顺序/长度）、`S002`（live/访问）、`S004`（位移/偏移/地址回绕/视图范围）由后续代码生成与运行时检查负责；fat 指针步进可暂时越过末端但需可表示，范围构造在构造点核对 | 本模块只判定源码/生成归属及 A 的权限资格，不证明地址语义；`s[lo..hi]` 的内部 `SliceRange` 允许语法形状而不要求调用方受限位；`p[lo..hi]` 重载与 `s[i]`/`p[i]` 不误归为受限 AST 节点。运行时安全由 Core、Provenance 及外部实现承担；常量偏移/端点/范围检查不在本模型输入中（结果不依赖运行时偏移）。 |

静态核对的仓内夹具包括 `tests/basic/error/lib/restricted_path.err.an`、`tests/basic/type/implements_unselected_restricted.err.an`、`tests/package/restricted_permission/src/main.an`、`tests/package/ffi_*`、`tests/package/visibility*`、`tests/basic/std/core/vec/{spare_denied,advance_len_denied}.err.an` 与 `tests/package/errors/package_*`；测试夹具的输出文本仅作为静态实现对照，不由本地 Lean 检查运行原生程序或测试驱动。

### 6.5 结论层级、未覆盖范围与后续交接

`accepted_authorized` 的结论是该精简模型内的条件定理：对任意图 `g` 和程序 `p`，若 `checkProgram` 返回 `.accepted`，则 `Authorized` 的受限、可见性、FFI、声明、导入、派生、泛型调用定义体对应和内部事件条件全部成立；`accepted_nonempty_witness` 证明该接受集合非空且包含普通调用、受信定义体内的受限出现和实际检查成功；上述一般否定推论说明缺权限、缺定义体、不可见、包绑定错误或生成树越权时不可能接受。该结论不声称编译器等价、解析器/类型检查器正确性或运行时内存安全。

未覆盖或作为外部前提的事项：

- 词法/解析、未知拼写拒绝、宏/传播展开到实际 AST、完整类型推断、重载与 trait 选择、ABI 类型分类、布局/常量求值、源码到精简程序的投影忠实性；模型只假设引用已指向真实声明、C 类型种类已判定，类型/解析错误不属于本模型证明。
- 清单、包图与已编译产物的真实性；`PackageMap` 同名冲突的 AX007 与编译器内部断言是不同检查层，模型以 `WellFormed` 引理和 `same_package_visibility_requires_owner` 区分；`ffi`/`allow_restricted` 的最终来源仍由构建/清单信任方提供。`preludeEntries` 以命名后的 `LocKey × symbol` 抽象对应 13 项 std 条目，源码模块位置/符号编码的最终对应由外部前提保证。
- 运行时指针范围、fat 步进、地址回绕、切片范围和执行时错误 S001/S002/S004 的模型结论由 §7 的 `Provenance.Closure` 与 Core 模型给出；完整区间存储更新、按种类读取、实际写入分解以及受限原语和标准库包装的实现对应不在本库范围内；§6 本身不修改 `Core`、`Analysis` 或 `Provenance` 模型，也不减弱既有证明范围。
- 包装函数内部是否按预期初始化、`Read`/回调是否写满缓冲、`@assume_init`/`unsafe` 责任和 FFI 外部 C 内存有效性属于库包装与外部契约范围；本模块只证明 A 侧的源码权限归属与授予边界。

本模块的结论只覆盖源码权限归属与授予边界；切片范围与来源模型见 §7，受限原语实现、标准库包装、回调与整程序对应由后续工作或外部实现承担。任何新的合成受限路径、公开接口或清单权限语义变化都需重新审查本模型。

### 6.6 入口与导入

`proof/YianSafety.lean` 导入 `YianSafety.Authority.Permission` 与 `YianSafety.Provenance.Closure`；从入口或直接导入各自模块后，`YianSafety.accepted_authorized`、`YianSafety.trace_provenance` 等私有名称均不可见（仅报 `unknownIdentifier`），公开入口的 `YianSafety.memory_safety` 仍可检查且公理为 `[propext, Classical.choice, Quot.sound]`。
## 7. 指针来源封闭性（Provenance.Closure）

[Closure.lean](YianSafety/Provenance/Closure.lean) 是普通数据指针、切片和引用的来源封闭性
私有模型。它复用 `Core.Semantics` 的 `State`、`View`、`Op`、`Effect`、`Outcome`、`Step` 与
`Core.Invariant`/`Core.Safety` 的不变量和安全性，不改变公开接口；入口只追加一条模块导入。
本节记录主张、量化前提、实际定理、剩余假设与实现依据，分开标明模型证明、静态源码对应与
未覆盖范围。

### 7.1 主张 → 量化前提 → 定理 → 剩余假设 → 实现依据

| 主张 | 量化前提 | 定理/定义 | 剩余假设 | 实现依据 |
| --- | --- | --- | --- | --- |
| 每个成功前缀的指针操作数来自前态值位置 | `CatalogInitial start grants`；`RevTrace start state events`；`state.values[index]? = some (.pointer view)` | `ResolvedOp`、`selected_pointer_available`、`resolved_operands_available`、`trace_pointer_origin` | 词法/类型检查保证操作数是值而非字面量；`Step` 仅建模已解析操作 | 成功事件的 `ResolvedOp` 选择位置进入 `HistoryStep.inputs`；解析不到位置则 `history_step_no_resolution` 排除 |
| 静态完整指针授权受表示与地址边界约束 | `GrantShape.pointer dataAt offset extent`；`toView? origin token shape = some view` | `GrantShape.toView?`、`grant_pointer_address_fits`、`grantValues_contains` | `base + dataAt + offset` 与 `base + dataAt + extent` 的 64 位可表示性独立检查；授权区间从 `dataAt` 起必须包含视图 | `toView?` 同时检查 `fullPointerFieldsFit32`、`Within {start:=dataAt, extent:=extent}`、`addressFits64 (origin.base + dataAt + offset)` 与 `addressSpanFits64 origin.base dataAt extent`；`grantValues_contains` 把目录授权定位到初始值池 |
| 任意前缀的临时值可追到目录或分配根 | `CatalogInitial`、`RevTrace`、`TempOrigin` | `trace_provenance`、`provenance_preserves_step`、`temp_origin_root_chain`、`temp_origin_chain`、`trace_pointer_root` | 初始目录的静态对象登记真实；`StaticGrant` 的表示与授权检查覆盖静态视图 | `TempOrigin.initial`/`allocHeap`/`allocStack` 为根，复制、移动、派生、读取沿父位置或写入单元回溯；复制、移动、派生和指针写入的父位置由 `HistoryStep.inputs` 绑定；根结论由实际 `SourceChain` 单调性推出 |
| 存储中的指针载荷能追到有效写入，读出追到该单元 | `CellOrigin` 与 `RevTrace`；`state.storage address = some cell` | `trace_storage_origin`、`trace_storage_pointer_root`、`cell_origin_pointer_payload_traced`、`read_step_origin` | 模型覆盖完整半开区间单元；正常可达存储正宽且两两不重叠；字节级初始化、字段布局和整体复制由 库外表示模型与运行时实现责任分工 | `CellOrigin` 的 `writePointer`/`writeScalar` 绑定写入事件与当时选中输入位置；`carry` 通过 `PreservesCellAt address cell.content.width` 排除与完整区间相交的写入、分配清理与清除；相同内容再次整写仍以最后一次事件为来源 |
| 写后可读到写入值，读值沿写入输入继承来源，且条件有合法初态见证 | `ResolvedOp` 写操作、成功 `Step.write`、后态 `accessOK`；读请求使用 `value.readKind` | `write_then_read_succeeds`、`read_after_write_succeeds`（Core）、`initial_write_read_derivation`、`write_read_conditions_have_instance`、`initial_allocation_derivation_nonempty` | 读还需后态 `pointerAvailable`（由选中写视图留在 values 提供）与同址完整单元且种类等于 `value.readKind`；见证从 `initialState` 的实际 `allocHeap` 出发并继续写读传播 |
| 任意分量平面选择保持原快照对应、允许重排/重复且缺分量失败 | 有限 `items : List (Nat × View)` 或 `Component` 列表；每项源位置在快照中为指针 | `copy_list_executes`、`copy_list_executes_aux`、`pointerItems?_sound`、`pointerItems?_complete`、`component_missing_cannot_execute`、`component_copy_executes` | 源码调用/返回/聚合的扁平化由源码 lowering 产生；模型只证明给定位置列表的复制序列 | 每步选 `copied.length + sourceIndex`，旧快照值在头插后仍可定位；新插入值不会误作原输入；标量分量不在 `items` 中不引入来源；列表位置复用标准库 `List.mem_of_getElem?`、`List.getElem?_append_right` 与 `List.getElem?_drop` |
| 任意实际来源子链保持 origin/token 与区间包含 | 任意 `SameChain`、实际事件关系 `SourceStep`/`SourceChain`、`moveResult`、`applyDerivation`、`ViewSteps` | `sameChain_refl`、`sameChain_trans`、`sourceStep_monotone`、`sourceChain_monotone`、`sourceChain_trans`、`move_edge_chain`、`derive_edge_chain`、`steps_edge_chain`、`moveResult_monotone`、`applyDerivation_monotone` | 纯 `moveResult` 仅对完整指针；切片/引用移动不在模型接受边内 | `Occurrence` 以状态/事件/位置区分重复相等值，`SourceStep` 记录实际事件边（含复制、移动、派生、读写、单元格保持），`SourceChain` 为其传递闭包；任意祖先到后代不依赖根节点替代 |
| 可表示越界移动、末尾空切片、越末尾拒绝与往返恢复 | 任意正 `Stride`、有符号元素数、可表示偏移/地址及分 `inBounds` 条件 | `stepOK_of_signedByteDelta`、`stepOK_of_conditions`、`moveResult_exists_of_conditions`、`moveResult_exists_of_signedDelta`、`moveResult_roundtrip`、`moveResult_roundtrip_accessOK`、`moveResult_roundtrip_live`、`moveResult_roundtrip_readCheck`、`moveResult_roundtrip_writeCheck`、`fullPointerToSlice_at_extent_empty`、`fullPointer_past_extent_fails`、`slice_empty_reference_fails` | `offset ≤ extent` 不是存储不变量；访问、引用、字段和转换点按 `inBounds`/`accessOK` 检查；往返仅在两次移动均成功时成立 | 复用 `View`/`Semantics` 公共引理，不复制 Core 私有证明；越界保存只允许位置，不允许形成引用/字段/空切片；读写在恢复后仍要求单元/载荷条件 |
| 撤销后任意后缀旧凭据不复活，失败不发布 | `Step.release` 或 `Step.exitFrame` 成功；任意 `RevTrace` 后缀 | `revTrace_heapSteps`、`revTrace_frameSuffix`、`released_token_never_live`、`exited_frame_never_live`、`frameSuffix_retired`、`dead_token_rejects_success_ops`、`dead_token_operations_terminate`、`not_succeeds_terminates`、`released_old_view_moves_with_dead_token`、`released_old_copy_succeeds`、`exitFrame_none_step_preserves_outer` | 堆槽复用、其他堆/帧操作与后缀形如 `HeapSteps`/`FrameSuffix`；`exitFrame none` 不撤销外层凭据；旧复制仍可移动/复制但不能访问 | 堆凭据由 `retired_never_live` 覆盖；帧凭据由 `frameSuffix_retired` 与 `exitFrame_retired_never_live` 这类公开引理组合；失败步统一由 `failed_step_no_effect` 排除效果和后继 |
| 可信片段必须给出输入、逐步操作数约束、展开，并限制输出来源 | `FragmentContract grants pre post steps`（含 `inputs`/`input_valid`、`operands_allowed`）、已有前缀 `RevTrace start pre older` | `FragmentContract`、`OperandsAllowedList`、`StepOperandsAllowed`、`fragment_step_operand_allowed`、`OutputSpec`、`fragment_attaches`、`revTrace_append`、`revTrace_drop`、`trusted_fragment_outputs` | 外部调用的实际输入位置与效果必须由调用点/源码给出展开；不能展开的路径不设通过构造器 | 单一 `RevTrace` 组合片段与已有前缀；每步选中的指针操作数必须为片段已产生头位置、平移后的声明输入位置或静态目录授权；`transferred` 只能指向声明输入位置并核对前态视图，`granted` 只能取固定目录授权，`produced` 必须位于片段实际产生的头位置；任意前态值池位置不能直接冒充操作数或转移输出 |
| 原生实现与工作区限制 | 仅静态源码对照；无原生测试或外部验证 | §7.4 | 词法/解析、类型推断、宏/derive 展开、ABI、分配器、真实 LLVM/运行时字节效果和 FFI 由其他工作项负责；模型层完整区间与复制条件不在本库范围 | `proof/` 私有 Lean 证明与 README 对应表；入口导入仅增加私有模块 |

### 7.2 语义组织与关键不变量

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
  `carry` 要求 `PreservesCellAt address cell.content.width` 且地址存储不变，因此与完整区间相交
  的目标写、分配清理或清除不能沿用旧来源；实际写入分解与无破坏后缀的定理不在本库模型中展开。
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
  存在等前提仍明确保留）。`FrameSuffix` 允许堆更新改变整个 `Locks` 时跳过 `FrameSteps.refl`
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

### 7.3 局部核查方式

`Closure` 的声明均为 `private`；在 `proof/` 下直接检查源码文件并在同一文件作用域追加查询：

```bash
file=YianSafety/Provenance/Closure.lean
{ cat "$file"; printf '\nnamespace YianSafety\n#check grant_pointer_address_fits\n#check temp_origin_root_chain\n#check sourceChain_monotone\n#check trace_provenance\n#check trace_pointer_root\n#check trace_storage_pointer_root\n#check read_step_origin\n#check write_then_read_succeeds\n#check write_read_conditions_have_instance\n#check initial_allocation_derivation_nonempty\n#check component_copy_executes\n#check trusted_fragment_outputs\n#check fragment_step_operand_allowed\n#check moveResult_roundtrip\n#check released_token_never_live\n#check exited_frame_never_live\n#check dead_token_operations_terminate\n#print axioms trace_provenance\n#print axioms sourceChain_monotone\n#print axioms trusted_fragment_outputs\n#print axioms moveResult_roundtrip\n#print axioms released_token_never_live\nend YianSafety\n'; } | lake env lean --stdin
```

本地检查须退出 0、无新增警告，公理仅为无公理或 `propext`、`Classical.choice`、`Quot.sound`
的子集；`Closure` 声明全部为 `private`，只在声明文件作用域可见。

### 7.4 剩余假设、未覆盖项与保证方

- **模型内已证**：在 `CatalogInitial` 与合法成功 `RevTrace` 下，任意前缀临时值与存储单元有
  目录/分配根；实际 `SourceChain` 的任意子链保持 origin/token 与区间包含；来源边父位置与
  `HistoryStep.inputs` 绑定；静态完整指针授权检查 `base + offset` 与 `base + extent` 地址；
  可表示移动/往返/末尾/越末尾边界；撤销后任意后缀旧凭据不 live，失败步无效果/后继；复制
  分量、可信片段的逐步操作数限制与拒绝、输入/目录/产生位置输出定位；`initialState` 的迹
  投影到 `Core.Reachable` 并有实际分配后写读的非空推导。
- **源码对应依赖**：词法/解析、类型检查、宏/derive 展开、声明解析和 lowering 的 HIR 构造由
  前端保证；`convert` 中的 `BitCast`/地址重设、C 指针、FFI 地址及 raw 模式不在普通指针模型内；
  分配器真实地址/对齐/隔离、LLVM 位级布局、运行时 S001/S002/S003/S004 检查及 C 回调外部内存
  由编译器和运行时工作项承担；`ReadKind` 的存储种类匹配由抽象模型检查，前端静态类型/确定赋值
  规则负责保证原生 `Load`/`Read` 使用预期种类、正宽度与完整单元，原生没有新增运行时种类检查。
- **边界**：本模型只把普通源码/生成路径投影到 `State`/`Step`；受限内建、FFI 和公开包装的
  权限准入由 §6 的前端权限模型负责；完整区间存储更新、类型化读取、来源分解以及布局/初始化/整体复制
  的抽象条件不在本库模型中，原生实现、真实 ABI 布局、字段分散写合并、字节拆解重组与整程序对应
  交给后续工作或外部实现；`FragmentContract` 不接受无展开的外部调用，也不把历史对象相同或输出满足
  局部安全性当作通过条件。

# YIAN 类型推断规则一致性（`YianTypeSystem`）

`YianTypeSystem` 是对 YIAN 类型推断核心规则（判定、目标传播、转换边界、调用与构造、数值与默认值、候选与失败、以及判例）的 Lean 4 声明式建模。它不实现推断算法、统一器、搜索队列或可执行参考推断器，也不证明编译器实现、运行语义、类型保持、进展或内存安全。所有声明均为 `private`，通过 [`YianTypeSystem.lean`](YianTypeSystem.lean) 汇集；普通导入不暴露内部定理。

| 模块 | 内容 |
| --- | --- |
| [Core.lean](YianTypeSystem/Core.lean) | 位置、基类型与规范类型、声明与环境、表达式/语句/模式、可观察动作树 `ActNode`、约束与绑定记录、求值替换 |
| [Targets.lean](YianTypeSystem/Targets.lean) | 带授权与来源路径的目标树 `ATy`、`MatchEq` 结构匹配、七类转换行与无环多步上下文解引用、`DeliverValue`、方程/数值约束/声明默认/数值默认与 `Step.Closed` |
| [Typing.lean](YianTypeSystem/Typing.lean) | `Synth`/`Check`（折叠判断 `Judge`）、目标传播行、调用与构造共用规则、返回目标匹配、语句与块闭合、`if`/`match`/`loop`/`break`、数组/重复数组/元组、结构体/枚举/字段/索引、取址/解引用/显式转换、函数项/闭包/内建运算、`methodE`（接收者链、`Self&` 调整、实参上下文解引用回退轮、impl 条件）与输入/完成解释 |
| [Resolution.lean](YianTypeSystem/Resolution.lean) | 完整候选的优先级与支配序、有限非空极大元与排列无关性、方法优先级、可见性过滤的投影解析（活跃链循环、兄弟分支已完成查询、外部资源上限耗尽）、限定/静态/动态/生成/信息/零参查询的输入证据 `QueryKind`/`QueryAuthority` |
| [Properties.lean](YianTypeSystem/Properties.lean) | 动作树可观察等价、外层优先的支配序、严格偏序性质、接受/歧义/空结果及其互斥与唯一性 |
| [ConversionFacts.lean](YianTypeSystem/ConversionFacts.lean) | 转换行分类与唯一性、`MatchEq` 功能性、无环多步解引用路径、`DeliverValue` 的无条件交付唯一性（在合法 `ConvCtx` 与闭合解引用目标下） |
| [AuthorizationFacts.lean](YianTypeSystem/AuthorizationFacts.lean) | 授权事件来源、形状引导只产生 `guided`、`promoteConstruct`/`authForMatch` 行为、目标构造来源与严格目标不得转换的局部归纳 |
| [AuthorizationTree.lean](YianTypeSystem/AuthorizationTree.lean) | 证明携带的 `Conversion` 字段、整棵动作树（含嵌套调用、分支与合成操作数）的转换授权/检查/来源根定理 `R003_conversion_tree`、严格权限不可能携带转换 |
| [Candidates.lean](YianTypeSystem/Candidates.lean) | 方法候选的局部可行关系与四类状态（资格失败/参数失败/结果失败/已满足）、`Judge` 推导到已满足候选的桥接、候选优先级与方法轮次比较 |
| [Verification.lean](YianTypeSystem/Verification.lean) | 将完成解释接入支配与选择理论；四项性质的集成定理、近/远方法与同层歧义桥接、转换授权局部事实、投影与方法优先序事实、聚合定理 `all_final_properties` |
| [Final.lean](YianTypeSystem/Final.lean) | 四项性质、无条件交付唯一性、候选状态与查询证据、投影失败分类、非法转换条件的最终汇总 `final_all` 等 |

## 构建与复现

在 `proof/` 目录内使用固定工具链：

```bash
cd proof
lake build YianTypeSystem
printf 'import YianTypeSystem\n' | lake env lean --stdin
```

最终构建只编译上述模块，不构建 `YianSafety`。根入口导入全部 11 个最终模块；内部定理因 `private` 不可见，例如普通导入后 `#check YianTypeSystem.accepted_action_tree_unique` 只会因不可见而报未知标识符。局部检查在声明文件作用域内追加查询：

```bash
file=YianTypeSystem/Verification.lean
{ cat "$file"; printf '\nnamespace YianTypeSystem\n#check accepted_action_tree_unique\n#check accepted_fields_equal\n#check accepted_not_ambiguous_input\n#check finite_input_dichotomy\n#check all_final_properties\n#print axioms all_final_properties\nend YianTypeSystem\n'; } | lake env lean --stdin
```

`ConversionFacts.lean`、`AuthorizationFacts.lean` 与 `Typing.lean` 的局部事实同样在各自文件作用域检查，例如：

```bash
file=YianTypeSystem/ConversionFacts.lean
{ cat "$file"; printf '\nnamespace YianTypeSystem\n#check convRow_unique\n#check deliverValue_unique\n#check deliverValue_conv_none_vs_some_false\n#print axioms deliverValue_unique\nend YianTypeSystem\n'; } | lake env lean --stdin

file=YianTypeSystem/AuthorizationFacts.lean
{ cat "$file"; printf '\nnamespace YianTypeSystem\n#check authorization_provenance_summary\n#check target_provenance_summary\n#print axioms authorization_provenance_summary\nend YianTypeSystem\n'; } | lake env lean --stdin

file=YianTypeSystem/Typing.lean
{ cat "$file"; printf '\nnamespace YianTypeSystem\n#check synth_var_read\n#check synth_var_self\n#check check_var_read\nend YianTypeSystem\n'; } | lake env lean --stdin

file=YianTypeSystem/AuthorizationTree.lean
{ cat "$file"; printf '\nnamespace YianTypeSystem\n#check R003_conversion_tree\n#check complete_step_conversions_authorized\n#print axioms R003_conversion_tree\nend YianTypeSystem\n'; } | lake env lean --stdin

file=YianTypeSystem/Candidates.lean
{ cat "$file"; printf '\nnamespace YianTypeSystem\n#check candidate_status_total\n#check method_judge_status_satisfied\n#check result_fail_not_complete\n#print axioms candidate_status_total\nend YianTypeSystem\n'; } | lake env lean --stdin

file=YianTypeSystem/Final.lean
{ cat "$file"; printf '\nnamespace YianTypeSystem\n#check final_all\n#check final_R001_R002\n#check final_R003\n#check final_R004\n#check final_candidates\n#check final_query_evidence\n#print axioms final_all\nend YianTypeSystem\n'; } | lake env lean --stdin
```

上述定理与 `Verification.lean` 中列出的投影/方法优先序/转换唯一性定理只依赖无公理或标准逻辑公理 `propext`、`Classical.choice`、`Quot.sound` 的子集；不使用 `sorry`、`admit`、`native_decide` 或自定义公理。

## 四项性质及当前证明范围

- **R001/R002 确定性与一致性。** `CompleteAct` 是完成解释的可观察动作树集合。`AcceptedInput` 要求一个完整解释按外层优先的支配序支配或等价于所有完整解释；`accepted_action_tree_unique` 证明同输入任意两个接受解释的动作树相等，`accepted_fields_equal` 投影出结果类型、声明、实现、类型/常量实参、数值定型、转换、检查顺序、分支与清理结构相等。`finite_input_dichotomy` 对有限非空完整候选集给出“存在接受解释”或“歧义且无接受解释”的二分；接受与歧义互斥（`accepted_not_ambiguous_input`）。`D004_near_method_accepted`、`D004_far_method_accepted`、`D004_same_level_ambiguous` 在两个候选的完整性与互不可比前提下给出近/远选择与同层歧义的选择结论（定理名保留为代码中的实际名称）。
- **R003 转换授权。** `Conversion` 是证明携带的记录：除位置、源/目标类型、种类、静态长度、检查序列与来源路径外，还携带目标授权 `auth = allowed`、来源根 `origin.Rooted` 以及 `ConvChecks`（检查项与静态长度符合转换表）的证明。因此 `R003_conversion_tree` 对**任意动作树的任意深度**（根节点、子节点、清理、嵌套调用与合成操作数）直接给出：每个转换的目标授权为 `allowed`、来源根为真实接收位置、检查/长度符合表格；`strict_conversion_impossible` 证明 `strict` 权限不可能携带转换。`DeliverValue` 的表行与上下文解引用只在目标授权为 `allowed` 时产生转换；`strict_target_no_conversion` 与 `AuthorizationFacts` 的 `auth_strict_target_no_conversion` 证明裸等式位置不能产生隐式转换，`never_delivery_no_conversion` 证明 `!` 不产生转换；`AuthorizationFacts` 还证明形状事件只产生 `guided`，`promoteConstruct` 与 `authForMatch` 只在非 `strict` 时允许 `allowed`，严格构造目标内部不存在任何允许节点，`paramTarget`/`constructTarget` 的授权和来源路径按构造保持，`authorization_provenance_summary` 汇总这些事实。当前剩余缺口是“某个 `allowed` 目标在具体判断规则中是否只能来自合法接收路径”的规则级归纳（尤其是组合目标与 `MatchEq` 形状事件）；输出树上的转换节点覆盖、目标授权、检查与来源根已经闭合。
- **R004 互斥、覆盖与失败分类。** 严格支配序自反/传递/反对称及严格部分序性质、等价解释可互换、有限非空极大元存在、排列无关性、接受与歧义互斥由 `Properties.lean` 证明。投影重复在活跃链上必为循环（`projection_repeat_is_cycle`），同一投影在兄弟分支完成后复用不构成循环（`sibling_query_not_cycle`），活跃链无重复且外部上限到达、仍有可改变结论的候选分支时为耗尽（`growing_projection_chain_exhausted`），循环与耗尽互斥（`projection_cycle_not_exhaustion`），同一环境/外部上限/活跃链/查询的解析结果唯一（`projection_outcome_deterministic`）；投影候选按 `env.visible` 过滤，失败结果显式分为 `noImpl`、`insufficient`、`ambiguous`、`cycle`、`exhausted`。方法优先序满足普通实参轮优于实参上下文解引用轮、近处接收者优于远处、同一位置固有方法优于 trait（`method_priority_order`）；`methodE` 按实参根转换是否使用上下文解引用计算 `round`，`Candidates.lean` 把候选轮次、距离与类别接入同一 `Priority` 比较，并证明 `resultFail` 候选不参与完整候选比较。`Candidates.lean` 定义每个方法候选的局部可行关系与四类互斥状态（`ineligible`/`paramsFail`/`resultFail`/`satisfied`），`candidate_status_total` 证明状态完备，`method_judge_status_satisfied` 证明任意完整方法推导的候选必为 `satisfied`；`instMethodParams`/`instMethodResult` 处理 impl 泛型与类型级方法泛型实例化，条件输出绑定与唯一投影输出严格一致。`Resolution.QueryKind`/`QueryAuthority` 保留限定调用、静态/动态分派、生成调用、无实参信息查询与零参调用的各自证据（`qualified_fixes_trait`、`static_dispatch_fixes_decl`、`dynamic_dispatch_fixes_trait`、`generated_call_retains_operands`、`info_query_no_authority`、`zero_arg_call_not_info_query`）。转换行分类、`MatchEq` 功能性与交付唯一性在 `ConversionFacts.lean` 中证明：`deliverValue_conv_none_vs_some_false` 对同源同目标的无转换与有转换交付互斥；`deliverValue_unique` 在合法上下文（`ConvCtx.fnSigNoSelf`）与闭合解引用目标（`DeliverValue.deref` 的 `CtmClosed` 前提）下无条件给出 `delivered/eqs/events/conv` 一致。失败分类在模型内显式化：方法候选状态对应资格/参数/结果失败，投影结果对应无实现/不足/歧义/循环/耗尽，允许目标无可用交付由 `IllegalConversion` 表示；`final_all` 汇总 R001–R004、无条件唯一性、候选/查询/投影分类。具体表达式诊断码与错误位置文本不属于本模型。

## 模型边界与未证明事项

- **前提。** 名称、别名和常量在进入模型前已解析；类型使用展开后的规范表示，模型不实现别名展开或名称解析。`Sem` 固定提供已解析环境、指针模式、转换子判断与合法内建/转换签名。声明默认值按声明参数顺序只引用前序参数；类型/常量泛型模板约定、impl 头匹配与条件投影解析见 `Resolution.lean` 与 `Typing.lean` 的说明。
- **目标与来源。** 目标以带授权和来源路径的树表示；裸变量位置的授权分为 `allowed` / `guided` / `strict`。非裸模式对已知值源的结构匹配给出 `guided` 证据；裸等式位置为 `strict` 且不允许隐式转换；形状引导只在构造尚未完成的表达式时提升为构造内部授权。**裸目标变量的 `E.ty` 不是形状证据**：`constructTarget` 只对非 `strict` 的裸变量做形状展开；`strict` 裸变量上的数组/元组/重复数组/取址构造走先综合再按严格等式交付（`eqVar`），因此数值默认仍能生效、空/全发散构造不会被任意地面类型自证。对非 `strict` 裸变量，形状优先使用整组证据所确定的地面类型；若其他形状位置未提供任何证据（例如发散的 `ValueLike` 实参），存在把数值元素定成任意地面类型而非数值默认的模型近似，属于尚未闭合的整组求解边界。
- **已建模的表达式与控制流行。** 变量/常量/数值字面量与数值运算、括号/块（`let`、赋值、独立语句、`return`、`defer`）、`if`（含缺 else 与条件发散）、`match`（`wild`/`bind`/命名变体/元组模式，含嵌套）、带标签的 `loop`/`break`（含无值 break、带值 break、全无正常 break 的发散）、数组/重复数组/元组、结构体/枚举变体、字段/索引、函数/方法调用共用的声明规则、新鲜取址（保留原取址与目标所指临时值）、显式解引用/转换、函数项/闭包、内建运算符、panic/发散。循环正常出口由可达且值正常的 break 判定；闭包体在 `loops := []`、返回目标为闭包结果的上下文中检查；`defer` 操作数在 `loops := []`、无返回目标的上下文中检查；发散语句不要求局部闭合（`ClosedOrNever`），其变量可由循环目标或其它出口固定。
- **方法范围。** `methodE` 建模带接收者表达式的点调用：接收者先无目标综合，沿无环 `Deref` 链按距离 `priorityDistance` 适配到方法实现目标，并以 `Self&` 记录接收者调整（`steps` 为解引用步数，`toTy = target&`）；同一位置固有方法类别为 0，trait 方法类别为 1；`traitSel` 只按 trait 限制候选；实参根转换使用上下文解引用时 `round = 1`，否则为 0。实现头按 `TSubst.matchTy` 把 impl 类型泛型（`.mvar`）和 impl 常量泛型（`.param impl.id`）与接收者端点匹配；方法类型泛型约定为 `.rigid impl.id i`，支持显式、整表省略与尾随默认实例化（`buildInstInfo`），未定方法变量由实参/返回目标/默认在闭合处确定；`methodMvarsOK` 要求结果和形参中剩余局部类型变量均属于本次方法泛型。impl 条件通过 `ConditionsResolveBindings` 在同一活跃链上解析，条件输出绑定与唯一投影输出的结果严格一致；不建模由唯一输出反向确定尚未绑定的局部参数。方法常量泛型、trait 默认方法展开、静态方法、限定调用把接收者作为首位置实参且不自动借用的语法和 trait object 动态分派未接入 `methodE`；限定调用只通过 `traitSel` 限制候选，静态/动态分派、生成调用、信息查询和零参调用的输入证据由 `Resolution.QueryKind`/`QueryAuthority` 保留，但不作为独立类型判断规则。条件目标/实参中的投影未在进入 `ResolveProj` 前归一化；方法接收者调整以链步数与端点类型记录，不展开为逐项转换/检查节点。
- **模式与匹配范围。** `Core.Pattern` 只含 `wild`、`bind`、命名 `variant`、`tuple`；不建模字面量/范围/结构/序列/或模式/守卫/`@`/`..`/引用模式，也不证明模式穷尽性或报告不可达分支。被匹配值发散时，只有 `wild`/`bind` 模式能给出推导（变体/元组模式因无法由 `.never` 匹配而拒绝）。
- **聚合与发散。** 数组/元组/重复数组按分量综合：元素类型为 `!` 的分量不使整个聚合类型坍缩为 `!`（例如 `(panic(), 1)` 的类型为 `(!, i32)`，`!` 可满足任意目标）；空数组综合引入局部元素变量，无目标或其它等式证据时因不闭合而拒绝；对 `strict` 裸变量目标的全发散聚合通过综合后 `eqVar` 交付。
- **数值与长度。** 数值字面量以取值与整数/浮点类别建模，范围为整数位宽/符号与浮点可表示；运行时算术语义、舍入细节与真实地址/长度运算不进入模型；转换资格与元素大小无关，故未建模元素字节大小与零大小布局，仅建模模式（fat/raw）、静态长度来源与检查项。`DerefReach` 为无环路径，路径端点唯一性按同一访问列表证明；不同长度路径可有不同端点，交付出唯一性由 `MatchEq` 确定。
- **转换的证明字段。** `Conversion`/`ConvInfo` 的授权、来源根与检查证明字段是命题字段，Lean 的证明不可区分性使两个数据相同的转换等价；动作树的可观察字段仍是位置、源/目标类型、种类、静态长度、检查、来源路径与授权等级。`Origin.equality` 仍保留在来源构造器中，但转换只能以 `allowed` 授权构造，因此 `strict` 的等式权限不能携带转换；规则级“允许只能来自非 strict 目标或非裸形状”的局部来源由 `AuthorizationFacts` 证明。
- **合法环境与前提。** 合法 `ConvCtx` 要求 `fnSignature` 不把函数项映射到自身（`fnSigNoSelf`）；上下文解引用交付要求目标不含局部常量变量（`DeliverValue.deref` 的 `CtmClosed` 前提）。这两项是环境/规则前提，不再作为交付唯一性定理的附加条件；`ConvCtx` 的 `derefTarget` 无环/唯一与 `fnSignature` 唯一仍由环境提供。`TSubst.matchTy`/`fnSignature` 的抽象子判断须由使用者按环境给出。
- **其他未证明/未使用项。** `ActNode.synthTy` 字段未由当前规则填充（保持 `none`）；`Judge` 的 `va` 参数未在规则中直接使用，授权由目标树和局部事件计算；`Ctx.retTargetAt`/`Ctx.loopTarget` 为辅助定义未在规则中调用。`basicSem` 的 `derefTarget`/`traitObjectOK`/`fnSignature`/`builtinSig`/`castOK` 为空关系，具体子判断须由使用者按环境提供。显式常量泛型实参列表不在表达式语法中表示（整表省略与尾随默认已建模）；方法泛型只支持类型泛型。
- **不证明的事项。** 不证明统一算法存在或正确、搜索终止、预算函数最优、编译器与本模型等价、完整运行语义、类型保持与进展、内存安全、ABI、后端或性能。接受解释的唯一性定理在已建模的判断与动作语义上进行；未覆盖规则行、方法/投影/条件子判断的接入缺口与规则级 `allowed` 目标来源归纳缺口按上文列出，不据此声称整个语言或所有程序均已证明。
