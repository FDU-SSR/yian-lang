# YIAN 内存安全形式化

`YianSafety` 是用于建模 YIAN [内存安全机制](../docs/security.md) 的 Lean 4 库。
`YianSafety.lean` 是唯一的库入口，依赖方向为：

```text
Lifetime → View → Semantics → Invariant → Safety
```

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
#print axioms YianSafety.memory_safety
EOF
```

当前工作区已验证：`lake build YianSafety` 退出 0（15 jobs）；已对 5 个模块的 283 条显式定理逐条执行
`#print axioms`。其中 57 条无公理，72 条仅依赖 `propext`，90 条依赖
`propext` 与 `Classical.choice`，2 条依赖 `propext` 与 `Quot.sound`，62 条依赖
`propext`、`Classical.choice`、`Quot.sound` 的子集；没有 `sorryAx`、自定义公理、
`sorry`、`admit`、`unsafe` 或 `native_decide`。`memory_safety` 依赖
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
| `YianSafety.Lifetime` | `Key`、`Slot`、`Token`、`Locks`；`advance`、`issue`、`release`、`live`；`retired_never_live`、`exitFrame_retired_never_live_of_reachable`、`issue_none_of_key_limit`、`acquireFrame_none_of_key_limit` |
| `YianSafety.View` | `ByteRange`、`Within`、`Origin`、`View`、`ViewStep`、`ViewSteps`；`stepOK`、`inBounds`、`sliceToReference`、`fieldReference`；`view_monotone`、`view_steps_monotone`、`access_within_view`、`access_within_origin`、`fieldReference_slice_element`、`sliceToReference_none_of_not_live`、`sliceToReference_succeeds` |
| `YianSafety.Semantics` | `ObjectId`、`Object`、`Cell`、`State`、`Initial`、`Op`、`Effect`、`Outcome`、`Step`、`Reachable`、`StepSucceeds`；`Cell.content : Value` 与共享宽度 `View.storageWidth`/`Value.width`；共享操作检查 `AllocHeapCheck`、`ReadCheck`、`WriteCheck` 等；`pointerAvailable`、`valueAvailable`、`accessOK`、`deleteOK`、`ActiveId`；`initialState`、`initialState_reachable` |
| `YianSafety.Invariant` | 具名结构 `Inv`（17 个字段）、`initial_inv`、`preserve`、`reachable_inv`、`live_iff_active`、`unique_delete_root`、各操作 `*_preserves_inv`、`write_ok_strict_region`、`read_after_write_succeeds`、`pointer_write_read_source`、`stale_view_ops_fail`、`release_after_release_fails`、`e3_alias_release_fails` |
| `YianSafety.Safety` | `SafeEffect`、`SafeOutcome`、`TraceSafe`、`Run`；`safe_effect_of_step`、`step_safe`、`run_traceSafe`、`memory_safety`、`step_total`、`step_terminated_of_not_succeeds`、`memory_safety_nonempty` |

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
  `View` 的授权关系由 `View.authorized` 和 `View.accessOK` 表达。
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

以下不在本库的数学结论内，不能由 `memory_safety` 单独推出：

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
| 完整指针 | 24 B；`stepOK` 有符号步进、32 位偏移/范围、64 位地址跨度；`inBounds` 访问 |
| 切片 | 24 B；`fullPointerToSlice`、`subSlice`、`sliceToReference` 的 `sliceViewCheck`；末尾空切片允许但不能转引用 |
| 单元素引用 | 16 B；`fullPointerToReference`、`sliceToReference`、`fieldReference`；访问要求完整元素跨度 |
| 字段引用 | `FieldLayout`、`View.fieldBaseOK`、`fieldReference_slice_element`；基元素步长/对齐/下标/布局一致才可生成 |
| 任意有限派生 | `ViewStep`/`ViewSteps` 与 `view_steps_monotone`、`view_monotone`：来源、凭据和范围逐级保持 |

### 4.3 执行轨迹 E1–E3

下表列出库内可直接查询的局部支撑定理：

| 轨迹 | 库内支撑定理 |
| --- | --- |
| E1 | `stale_view_ops_fail`、`release_then_read_keeps_old_invalid`、`release_then_write_keeps_old_invalid`、`release_keeps_old_copy_available`、`read_after_write_succeeds`、`pointer_write_read_source`；同址同槽复用后旧别名失效，新对象读写成功 |
| E2 | `e2_local_instance`、`e2_end_reference_fails`、`e2_end_empty_slice`、`inBounds_at_extent_nonempty_fails`、`stepOK_above_extent_fails`；偏移 16 可形成空切片，末尾读/转引用失败，退回 12 读 4 字节成功 |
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
| 跨元素字段取址 | `View.fieldBaseOK` 检查完整基元素可访问、切片基步长一致、起点不越过切片、对齐与元素下标；`fieldReference_slice_element` 将字段锁定在所选基元素内 | V2；字段布局与范围保持 |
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
