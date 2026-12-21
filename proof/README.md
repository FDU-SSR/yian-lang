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
| [Representation](YianSafety/Representation/) | 完整存储区间、带预期表示读取、实际写入来源以及布局、初始化与整体复制 | [Integrity](YianSafety/Representation/Integrity.lean)（全部声明为 `private`，在声明文件作用域核查） |
| [Restricted](YianSafety/Restricted/) | 受限视图/重解释/占位、初始化与区间复制、分配与重分配以及参数/FFI/终止边界和 30 内建逐项契约索引 | [Address](YianSafety/Restricted/Address.lean)、[Views](YianSafety/Restricted/Views.lean)、[Copy](YianSafety/Restricted/Copy.lean)（[Layout](YianSafety/Restricted/Copy/Layout.lean)、[Transfer](YianSafety/Restricted/Copy/Transfer.lean)、[Witness](YianSafety/Restricted/Witness/Copy.lean)）、[Allocation](YianSafety/Restricted/Allocation.lean)（[Heap](YianSafety/Restricted/Allocation/Heap.lean)、[Realloc](YianSafety/Restricted/Allocation/Realloc.lean)、[Witness](YianSafety/Restricted/Witness/Allocation.lean)）、[Boundary](YianSafety/Restricted/Boundary.lean)、[Contracts](YianSafety/Restricted/Contracts.lean)（全部声明为 `private`，在声明文件作用域核查） |

阅读核心证明时可按箭头顺序从 `Lifetime` 开始。`Stdlib`、`Analysis`、`Authority`、`Provenance`、`Representation` 和 `Restricted` 下的声明均为 `private`，在各自声明文件内用 `#check` 核查；Core 新增辅助定理与分类也保持 `private` 并通过模块内 `import all` 复用，只有 `ByteRange.disjoint`、`ReadKind`、`Value.readKind` 是新增公开声明（另有 `View.pointer` 的 `dataAt` 坐标迁移及既有公开定理的签名迁移）；`SliceContracts` 改为 `module` 并 `public import YianSafety.Core.Safety` 保留转发；`VecContracts` 保留原入口文件并转发 `Core.Safety` 的公开接口；`proof/YianSafety.lean` 追加 `import YianSafety.Restricted.Contracts`，普通导入不暴露私有声明。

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

`Stdlib`、`Analysis`、`Authority`、`Provenance` 与 `Representation` 下的声明均为私有，在各自声明文件内核查。所有定理只使用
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
| `YianSafety.Representation.Integrity` | `read_step_has_complete_write_source`、`read_requires_matching_write`、`read_without_write_impossible`、`partial_or_wrong_kind_writes_cannot_satisfy_read`、`cell_origin_head_write_source`、`preserved_write_read_succeeds`、`short_write_rejects_old_read_then_full_write_restores`、`read_pointer_payload_root`、`copy_view_preserves_all_fields`、`CopyComponent`/`CopyComponent.Ready`（源/目标 `FieldProjection` 与 `sourceBranch`/`targetBranch`）、`CopyComponent.source_cell_valid`、`CopyComponent.target_cell_valid`、`applyCopyComponents_targets`、`applyCopyComponents_outside`、`stepwiseCopy_failure_applies_only_ready_prefix`、`fieldProjection_within_outer`、`fieldProjection_ranges_disjoint`、`padding_not_field_source`、`copy_preserves_pointer_width_and_kind`、`pointer_offset_past_extent_roundtrip_exists` 等（全部私有） |
| `YianSafety.Restricted.Views` | `sliceFromParts`/`strFromParts`（复用 `SliceContracts.sliceFromPartsChecked`）、`sliceFromParts_*`、`sliceRange_*`、`sliceGetPtr_*`/`sliceGetLen_*`、`internal_child_pipeline`/`tail_empty_range_pipeline`/`step_ok_then_fromParts_fails`、`bitCastPointerIdentity_*`/`bitCastReferenceToPointer_*`/`arrayPointerDecay_*`/`bitCast_zero_branch_*`、`Placeholder`/`view_forms`/`placeholder_zero_range`/`literalEmptyPlaceholder_*`/`danglingOutcome_*`/`danglingPlaceholder_*`/`dangling_placeholder_no_positive_access`/`dangling_outcome_cases`、本族 `SliceFromPartsRule`/`StrFromPartsRule`/`SliceRangeRule`/`SliceGetPtrRule`/`SliceGetLenRule`/`BitCastRule`/`DanglingRule` 及对应 `*_rule`（全部私有） |
| `YianSafety.Restricted.Address` | `View.absAddress`、`memCopyRange`、`memCopyRange_disjoint_of_within_disjoint`（Copy、Allocation 与 Boundary 共用） |
| `YianSafety.Restricted.Copy.Layout` | `CopyEntry`/`component?`、`collectCopyComponents`、`QualifiedField`、`StoredSourceCell`、`CopyLayoutEvidence`、`EvidenceComponentFacts`/`evidence_component_facts`、`evidence_components_*`、`evidence_components_complete_bijection`、`evidence_components_unique_source`、`span_disjoint_implies_*`（全部私有） |
| `YianSafety.Restricted.Copy.Transfer` | `clearedCopyBase`、`memCopyApply`、`applyCopyComponents_frame`/`memCopyApply_locks`/`values`/`objects`、`memCopyApply_preserves_inv`/`_storageWellFormed`/`_plan`、`memCopyApply_targets`/`_qualified_field`/`_outside_disjoint`/`_hole_not_readable`/`_overlapping_cell_removed`/`_pointer_payload_unchanged`（全部私有） |
| `YianSafety.Restricted.Copy` | `undefValue`/`undef_no_value`/`undef_not_readable`、`assumeInit`/`assume_init_*`、`slot_lifecycle_readability`、`write_slot_readable`、`CopyFailure`/`MemCopyPlan`/`MemCopyResult`/`memCopyChecks`/`memCopyRun` 及 `memCopyRun_*`、`memCopyRun_copied_qualified_bijection`、本族 `UndefRule`/`AssumeInitRule`/`MemCopyRule` 及 `*_rule`（全部私有） |
| `YianSafety.Restricted.Allocation.Heap` | `PoolBlock`/`PoolBlockFacts`/`blockOrigin`/`blockHeapView_*`、`AllocEvent`/`AllocStage`/`AllocResult`/`allocRun` 及 `allocRun_*`、`AllocPublishedContract`/`allocRun_published_contract`（全部私有） |
| `YianSafety.Restricted.Allocation.Realloc` | `PoolMeta`/`headerWrite`/`rootViewFacts`、`reallocRootCheck`/`reallocPrecheck`/`reallocRecheck`/`ReallocCopyPlan`/`reallocRun`、`reallocCopyBytes_*`、`realloc_copy_*`/`realloc_shrink_copy_within_new`/`realloc_growth_tail_uninitialized`/`realloc_zero_extent_identity`、`ReallocRecheckFacts`/`reallocRecheck_after_copy`、`reallocRun_*` 失败前缀、`realloc_lock_failure_no_publish`、`ReallocPublishedOutcome`/`ReallocLockFailureOutcome`（操作定理与规则共用；全部私有） |
| `YianSafety.Restricted.Allocation` | `realloc_copy_then_release`、`realloc_publish_obtains_release`、`realloc_old_alias_invalid`、`realloc_copied_self_pointer_remains_dead`、`addressRange_disjoint_of_fresh`/`realloc_copy_ranges_disjoint`、`reallocRun_published_contract`、`realloc_zero_sized_no_allocation`、本族 `AllocRule`/`ReallocRule` 及 `alloc_rule`/`realloc_rule`（全部私有） |
| `YianSafety.Restricted.Boundary` | `ArgEnvironment`/`ArgEnvironment.WellFormed`、`ArgResult`/`argBytesRun` 及 `argBytes_*`、`FfiStage`/`FfiExport`/`FfiResult`/`FfiViewCheck`/`FfiHeapRangeOK`/`FfiTransition`/`ffi_transition_preserves_state`/`ffiExport_cases`/`ffiResult_cases`、`ffiAddrRun`/`ffiPartsRun` 及 `ffiAddr_*`/`ffiParts_*`/`ffiAddr_exported_address`、`knownRuntimeCodes`、`Termination`/`TerminationKind`/`Termination.outcome`/`ExternalEffect`/`panicRun`/`runtimeFailRun` 及 `termination_*`/`panic_*`/`runtimeFail_*`、本族 `RuntimeFailRule`/`PanicRule`/`ArgBytesRule`/`FfiRule` 及 `*_rule`（全部私有） |
| `YianSafety.Restricted.Witness.Copy` | `copyDemo*`、`copyWitness*`/`copy_witness_setup`、`fieldProjection`/`singleton_evidence`、`overlap_witness_guards_pass_but_ranges_overlap`、`adjacent_same_object_ranges_disjoint`、`component_disjoint_not_whole_span_disjoint`、`memCopy_nonempty_layout_witness`、`memCopy_incompatible_layout_witness`（结论绑定 `entry ∈ ev.entries` 及实际源/目标地址、宽度、对齐、对象与错类事实；全部私有） |
| `YianSafety.Restricted.Witness.Allocation` | `allocUnitStride`、`alloc_*_failure_exists`、`realloc_root_failure_exists`、`realloc_header_failure_exists`、`realloc_success_path_witness`（全部私有） |
| `YianSafety.Restricted.Contracts` | `builtin_partition_counts`/`builtin_classification`、`restricted_admitted_authorized`/`ffi_admitted_authorized`（引用 `Authority.Permission` 的 `BuiltinKind`、`builtin_partition`、`accepted_authorized`；无第二份枚举）、`kindRule`/`kind_rule_total`/`ordinary_non_panic_classification_only`/`panic_termination_rule`/`contracts_exhaustive`；各 `*Rule` 与 `*_rule` 在所属模块定义，入口直接导入规则模块与两个见证模块（全部私有） |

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

以下不在 5 模块 `memory_safety` 的数学结论内，不能由 `memory_safety` 单独推出；`SliceContracts`、`LiveReuse`、Vec 拆分模块（`Initialization`、`ReadContracts`、`Vec.Basic`、`Vec.Allocation`、`Vec.Operations`、`Vec.Bulk`、`Vec.Append`、`StringContracts`、入口 `VecContracts`）、`Metadata`、`Representation.Integrity` 与 `Restricted`（`Views`、`Copy`、`Allocation`、`Boundary`、`Contracts`）只提供各自文件内的局部模型/契约定理与条件证明，仍不证明原生实现、外部 C 执行或全标准库安全：

- 原生实现、LLVM/C 位向量语义与机器码等价性；本库与源码的对应为静态核对，未运行或验证
  原生程序。核心模型的 `ReadKind` 是证明层的表示种类，不是新增运行时标签；原生 `Load`/`Read`
  与 `Store`/`Write` 的 LLVM 指令按前端选定的静态类型生成，错读、部分重写、非法别名及
  未初始化读取由前端类型/确定赋值规则或可信调用方排除，本库不声称存在额外运行时种类检查。
- 初始指针/布局可信性、分配器地址对齐与物理隔离的实现正确性、真实 LLVM/ABI 字段与枚举布局
  的机器映射、word 位宽编码的单射性以及运行时清理/初始化状态跟踪的实现正确性；库内只能使用
  上述显式契约与 `FreshOrigin` 前提。`View` 构造不蕴含任意 `Nat` 地址满足 `addressFits64`，
  抽象状态上的完整字段保持定理不假设机器表示前提。
- 零大小元素的存取、任意字节重解释、分散字段写合并、字节拆解再组装与真实编码往返、逐字节
  搬移的中间态、并发、raw 模式、FFI、受限原语、检查消除、完整源码类型检查与前端类型健全性。
- 运行时初始化状态跟踪（`Vec` 的 `advance_len` 等上层逻辑）、对象比较/求差等未建模操作。
- `Provenance.Closure` 与 `Representation.Integrity` 未证明原生编译器把源码投射为精简
  `State`/`Op`/`Step` 的忠实性：初始授权目录的真实性、`borrow_arguments` 的分量扁平化、
  宏/派生生成、ABI 布局、FFI/raw 以及指针比较的跨对象行为由 §10 的源码对应与外部假设承担；
  `FragmentContract` 对无法展开的外部调用不提供通过构造器。`Representation.Integrity` 的
  布局与复制模型只覆盖完整单元、当前有效字段投影与快照式整体值复制，不覆盖重叠联合、niche、
  动态布局或需要字节级语义的操作。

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
| 字段引用 | `FieldLayout`、`View.fieldBaseOK`、`fieldReference_slice_element`；基元素步长/对齐/下标/布局一致才可生成；`Representation.Integrity` 给出字段/数组槽范围包含与分离、填充不建立来源、当前分支约束 |
| 任意有限派生 | `ViewStep`/`ViewSteps` 与 `view_steps_monotone`、`view_monotone`：来源、凭据和范围逐级保持 |
| 整体值复制 | 以读前快照逐分量解析真实源单元并替换目的 owner；保持整个 `View`（origin、token、offset/extent、start/length、stride 与种类/宽度），支持零长度、失败前缀与重叠搬移的读前值语义 |

### 4.3 执行轨迹 E1–E3

下表列出库内可直接查询的局部支撑定理：

| 轨迹 | 库内支撑定理 |
| --- | --- |
| E1 | `stale_view_ops_fail`、`release_then_read_keeps_old_invalid`、`release_then_write_keeps_old_invalid`、`release_keeps_old_copy_available`、`read_after_write_succeeds`、`pointer_write_read_source`、`partial_or_wrong_kind_writes_cannot_satisfy_read`、`short_write_rejects_old_read_then_full_write_restores`；同址同槽复用后旧别名失效，新对象读写成功；较窄/错种写入取消旧表示，整写重新建立 |
| E2 | 通用 `stepOK_of_conditions`、`stepOK_fitsOffset32`、`inBounds_at_extent_empty`、`inBounds_at_extent_nonempty_fails`、`inBounds_fails_of_offset_gt_extent`、`fullPointer_reference_fails_of_offset_gt_extent`、`fullPointer_field_fails_of_offset_gt_extent`、`fullPointer_empty_slice_fails_of_offset_gt_extent`、`fullPointerToReference_bounds`、`fullPointerToSlice_bounds`、`sliceToReference_empty_fails`；任意正步长、可表示偏移与 64 位地址下，末尾偏移不能形成引用或字段、越末尾连空切片也被拒绝（形成末端空切片时不能转引用），回退后的读写仍需有效凭据和完整跨度；`view_pointer_offset_past_extent_exists`、`pointer_offset_past_extent_roundtrip_exists` 证明越界偏移值仍可完整保存和读回 |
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

## 5. 已确认差异、修正证据与未决风险

### 5.1 已核对问题与当前证据

| 核对项 | 当前模型与证据 | 影响范围 |
| --- | --- | --- |
| 键/槽/帧耗尽与哨兵 | `Lifetime` 对 `KEY_LIMIT`、`FRAME_LOCK_SLOTS`、帧计数器与哨兵建模；`retired_never_live`、`exitFrame_retired_never_live_of_reachable`、`issue_none_of_key_limit`、`acquireFrame_none_of_key_limit`；安全说明 §4.3、§4.4 等已按有界递增与耗尽终止同步 | V1；键复用与帧退出结论 |
| 失效切片不能转引用 | `sliceToReference` 接收 `Locks` 并检查 `sliceViewCheck`（活性、非空、非零地址、64 位跨度、堆范围）；`sliceToReference_none_of_not_live` 拒绝失效切片，`sliceToReference_succeeds` 给出合法对照 | V2；切片到引用规则 |
| 跨元素字段取址 | `fullPointerFieldsFit32` 只约束完整指针的偏移与范围位宽；`View.fieldBaseOK` 检查完整基元素可访问、切片基步长一致、起点不越过切片、对齐与元素下标；`fieldReference_slice_element` 将字段锁定在所选基元素内 | V2；字段布局与范围保持 |
| 释放根、历史身份与活动记录 | `pointerAvailable` 与 `deleteOK` 只在显式检查下放行；`HeapInactiveKeysStrict`、`ActiveHeapTokensUnique` 与 `unique_delete_root` 推出唯一活动堆根；`release_view_active`、`release_after_release_fails`、`e3_alias_release_fails` 覆盖释放后失效 | V3；释放安全与旧别名 |
| ABI 宽度与零宽存取 | `View.storageWidth` 区分 24/24/16 字节；存储单元与临时值共用 `Value.width` 宽度规则；`ReadKind` 与 `Value.readKind` 区分标量、完整指针、切片与引用并核对步长；`ReadCheck`/`WriteCheck` 与 `write_ok`/`read_ok` 要求宽度、种类匹配且 `0 < byteCount`；`pointer_write_wrong_width_fails`、`reference_write_wrong_width_fails`、`zero_width_read_fails`、`zero_width_write_fails`、`write_ok_strict_region`、`read_expected_unique`、`read_kind_mismatch_fails`、`read_width_mismatch_fails`、`read_missing_cell_fails`、`zero_width_read_no_success` | V4；类型化读写、E1 与末尾空视图 |
| 完整区间存储更新与失效 | `setStorageAt`/`clearStorageRange` 按完整半开区间删除相交旧单元，保留不相交单元；`ByteRange.disjoint` 等价于不存在共享字节，`ByteRange.OverlapClass` 覆盖等区间、双向包含与左右交叉；`StorageWellFormed` 在可达状态与 Catalog 初态保持正宽与两两不重叠；`write_storage_other` 需不相交前提；短写/错位写/清理取消旧解释，整写重建；旧值的临时副本及不相交单元副本不被覆盖撤销 | `byteRange_disjoint_iff_contains`、`byteRange_overlap_classification`、`storageWellFormed_preserves_step`、`reachable_storageWellFormed`、`write_stores_cell`、`write_storage_other`、`short_write_rejects_old_read_then_full_write_restores`、`read_step_has_complete_write_source`、`partial_or_wrong_kind_writes_cannot_satisfy_read`、`cell_origin_head_write_source`、`allocHeap_clears_overlapping_cell`、`allocStack_clears_overlapping_cell`、`write_suffix_preserves_storage`、`preserved_write_read_succeeds`、`write_keeps_values_and_independent_copy` | V4；读写规则、来源保留与 E1/E2 |
| 可达前提与效果安全 | `initial_inv`、`preserve`、`reachable_inv`、`live_iff_active`、`InactiveNotLive` 闭合前态活动性与来源；`step_total`、`memory_safety_nonempty`、`memory_safety` 闭合覆盖与非空性 | V4–V5；最终整体定理 |

### 5.2 未决风险与对外主张边界

- **实现对应风险**：库内对锁表、键、视图、地址检查和存储的建模来自对
  `yianc/src/codegen/...` 与 `runtime/...` 的静态源码核对；未证明原生实现、LLVM 位运算
  或机器码与模型的等价性，也未执行原生语义测试。
- **契约风险**：`FreshOrigin` 只表达活动请求区间隔离；分配器的物理对齐、容量、
  元数据布局与初始指针合法性仍由实现/布局契约承担。
- **范围风险**：本库结论之外包括零大小元素的存取、并发、raw/FFI/受限原语、检查消除、
  任意字节重解释、分散字段写合并、字节拆解再组装与真实编码往返、逐字节搬移中间态和完整
  语言类型健全性；E1–E3 的完整轨迹为临时模型实例（见 4.3），原生程序中的相同路径需另行
  验证。`Representation.Integrity` 证明的是完整单元区间、当前活跃字段投影与快照式整体复制；
  真实 ABI/LLVM 字段与枚举布局、对齐、重叠联合、niche、动态布局、token 到机器 word 的编码
  单射性和运行时初始化算法仍由源码/前端/实现承担，原生 `Load`/`Store` 不新增 `ReadKind`
  运行时检查，错读与部分覆盖由前端类型与确定赋值规则排除或由调用方保证。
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

| `SliceGetPtr`（`self.ptr()`） | `lib/src/core/slice.an:16-25` 经 lowering `builtins.an:137-147`：先把 `length * stride` 按 `R001` 检查，再生成零偏移完整指针，`dataAt=start`、`offset=0`、`extent=length*stride` | 仅编译器/库内部 lowering 的 `@slice_get_ptr`；受限原语资格沿用包权限 | `SliceContracts.sliceGetLen_on_slice`、`sliceGetPtr_succeeds`、`sliceGetPtr_parentExtent_fails`、`sliceGetPtr_authorized_any` | `View.slice` 的 `authorized` 保证字节范围；`R001` 保证 32 位 extent 上界；结果 `View.pointer` 为 `dataAt=start, offset=0, bytes={start:=start,extent:=length*stride}`，`rootOffset=start` | `SliceGetPtr` 自身不做 64 位地址回绕检查，地址由后续指针算术/访问检查；`SliceContracts` 共用 Core `View.pointer`，无私有 `FatPtr` |
| `@slice_from_parts(ptr,len)` | `yianc/src/analysis/lowering/builtins.an:242-249`、`yianc/src/codegen/llvm/builtins.an:86-100`、`cfg/passes/activation.an:279-284`：先 `ByteExtent` `R001`，后 `ViewParts` 校验 span 与 64 位地址 `S004` | `@` 受限内建；`std`/`allow_restricted=true` 包可调用；普通单文件包报 `E501` | `SliceContracts.sliceFromPartsChecked_result`、`sliceFromPartsChecked_succeeds`、`sliceFromPartsChecked_parentExtent_fails`、`sliceFromPartsChecked_pointerSpan_fails`；`Restricted.Views.sliceFromParts_ok_iff`/`_zero_length_past_end_fails` | 完整指针的来源/范围由 Core `View.pointer` 的 `authorized : Within {start:=dataAt, extent:=extent}` 提供；`R001` 先于 `S004`；成功 slice 起点 `dataAt+offset` 并保留 origin/token；零长度也需 `offset≤extent`；地址不回绕单独由 `addressSpanFits64` 提供 | 零大小/原始指针模式未建模；直接调用缺父指针范围时仍须完成全部检查 |
| `*p`、第二次读取 / Live 复用 | `yianc/src/codegen/cfg/passes/eliminate.an` 的 `word_of`、`word_inner`、`reaching_loads`、`stable_locals`、`intersect`/`merge_states`、`simulate_block`、`apply_effects`、`apply_block_decisions`；`docs/security.md §12.10`；读写锁保持 `YianSafety/Core/Invariant.lean:read_live_iff`、`write_live_iff` | `Live` 检查由每个胖指针解引用生成；`AccessBounds`、索引、视图、非空、拷贝及 raw 模式检查不参与 live 复用 | `LiveReuse.read_skip_equiv_of_live`、`read_second_same_credential_ok`、`read_retained_fails_without_live`、`read_spatial_failure_survives`、`read_storage_missing_survives`、`read_kind_mismatch_survives`、`read_kind_mismatch_both_paths`、`read_width_mismatch_both_paths`、`skipped_read_still_checks_kind`、`skipped_read_still_checks_space`、`rwSeq_preserves_live`、`rwSeq_live_of_live`、`rwSeq_factSound`、`retain_fact_sound`、`diamond_joined_fact_sound`、`exit_frame_kills_credential`、`scope_exit_removes_witness`、`first_check_failure_is_retained` | 保留检查与同一 word 凭据；直线读写经 `Step.read_ok`/`Step.write_ok` 保持锁表与 `FactSound`（由 `rwSeq_factSound` 推导），分支使用点活性由入口保留表和两条 `RWSeq` 状态转移推出而非假定分支 `FactSound`；实际 `exitFrame` 由 `exit_frame_kills_credential` 对应失效帧；空间/宽度/种类检查独立保留，保留与省略路径对已存但种类不符及宽度不符条件都拒绝；`same_address_reload_differs` 证明地址相同不能替代凭据相等 | 循环外提、全 CFG 固定点、迭代上限、词值/stable/loads 实现、LLVM 生成均未纳入；共享帧凭据不等于共享边界；已知调用摘要需单独信任；源码 `intersect` 跳过 `None` 前驱状态（L-01）；`ScopeExit` 只删除对应 frame word，模型未宣称其他仍引用该 frame token 的 word 自动失效 |

| 表示种类、完整区间读写、布局初始化与整体复制 | `yianc/src/codegen/representation.an:28-45`（`classify_representation`）；`yianc/src/codegen/types.an:267-300,321-323`（`view_type`/`reference_type`/`fat_pointer_type` 24/24/16 B）；`yianc/src/codegen/llvm/pointer/representation.an:65-216`（`make_full_pointer`/`make_view`/`make_place_pointer`/`pointer_cast`）；`yianc/src/codegen/llvm/module.an:430-485`（`Store`/`Write`/`Load`/`Read` 按静态类型 load/store）；`yianc/src/codegen/llvm/enums.an:174-184`（`enum_copy_at` 按 enum ABI 大小 `memmove`）；`yianc/src/codegen/llvm/memory.an:141-180`（`array_repeat`/`fill`）；`yianc/src/codegen/llvm/builtins.an:160-168`（`MemCopy` `memcpy`）；`yianc/src/analysis/lowering/builtins.an:186-237`（`Undef`/`AssumeInit`/`MemCopy` 类型规则）；`lib/src/core/{vec,io,slice,str}.an` 的写入/初始化/复制/发布顺序 | 前端/lowering 负责静态类型与确定赋值；受限原语按包权限；`@memcpy` 非重叠由调用方保证；`@assume_init` 是调用方承诺，不是写入操作 | `Core.Semantics` 完整区间 `setStorageAt`/`clearStorageRange` 与 `ReadKind` 检查；`Core.Invariant` 的 `StorageWellFormed`/`reachable_storageWellFormed`/`write_storage_other`；`Representation.Integrity` 的 `read_step_has_complete_write_source`、`preserved_write_read_succeeds`、`fieldProjection_within_outer`、`fieldProjection_ranges_disjoint`、`padding_not_field_source`、`padding_write_remains_physical_cell`、`assume_init_no_new_source`、`declare_writable_no_new_source`、`capacity_declaration_previous_round_no_source`、`prior_round_readable_not_current_write`、`copy_view_preserves_all_fields`、`copy_preserves_pointer_width_and_kind`、`applyCopyComponents_targets`、`applyCopyComponents_outside`、`stepwiseCopy_failure_applies_only_ready_prefix`、`copy_plan_legal_preserves_invariants`、`copy_plan_target_cells_valid`、`copied_pointer_representation_does_not_imply_live` | 模型已给：`ByteRange.disjoint`、`View.authorized`/`accessOK`、`fullPointerFieldsFit32`、64 位地址条件、正步长与字段宽度；写前来源由 B/Integrity 证明；后续访问仍需活性和空间条件。真实 LLVM 字段偏移/对齐、枚举分支布局、Fill/Repeat/MemCopy 的字节效果、`assume_init` 的初始化责任和运行时读取内容由源码类型规则/可信调用方/运行时实现承担 | 未证明 LLVM 与模型等价、真实枚举/union/niche/动态布局、字段分散写合并、字节拆解重组、token word 编码单射、原生内存访问或测试 |

| 分支汇合与事实失效 | `eliminate.an:139-232`（intersect/merge）、`413-430`（operation_kills/apply_effects）、`689-761`（simulate_block）；`docs/security.md §12.10` | CFG 优化通道，仅在安全准备完成后运行；不删除非 live 检查 | `LiveReuse.joinTwo_has_same_witness`、`joinTwo_drops_single_witness`、`joinTwo_drops_different_witness`、`join_sound`、`diamond_joined_fact_sound`、`apply_scope_exit_sound`（无额外 frame 无见证前提）、`apply_delete_clears`、`apply_realloc_clears`、`apply_unknown_call_clears`、`apply_dynamic_call_clears`、`apply_scope_exit_removes_frame`、`invalidation_transitions`、`decide_omitted_has_sound_witness` | 相同 `CheckLocation` 见证必须在每个前驱成立；`Delete`/`Realloc`/未知调用/动态调用清空表；`ScopeExit` 只移除对应 `WordKey.Frame(scope)`，有见证的帧也同样移除并由 `apply_scope_exit_sound` 保持其余事实 sound；`exitFrame` 实参由 `exitFrame_old_not_live` 杀死；已知调用摘要可靠性是独立前提 | 模型未包含 `Invoke` 全部分支、循环、调用图不动点；源 `intersect` 对无状态前驱的处理与模型条件不同（L-01）；来源证明仍不作为运行时免费数据；`apply_scope_exit_sound` 固定 `resolve` 与 `locks`，仅证明移除对应 frame word 后事实 sound，未证明 `exitFrame` 改变锁表后其余别名或其他 word 仍有效（需对每个锁表转移单独用 `rwSeq_factSound`/重新检查） |

| `v.push(x)` | `lib/src/core/vec.an:61-65`、`358-373`（`prepare_slot`/`double`）；`@sizeof<T>` 决定 stride；`prepare_slot` 在 `len==cap` 时 `resize` 并检查容量字节上界 `R001` | `pub fn`；`Vec` 公开 API；元素 `T` 任意（模型要求正步长、布局前提） | `Vec.Operations.PushStep`（inPlace/grown）、`push_step_preserves_inv`、`push_slot_preserves_inv`、`push_step_len`、`push_then_pop_lengths`；`Vec.Allocation.AllocateResult`、`ResizeResult`、`GrowResult`、`ReserveStep`、`reserve_step_inv`、`no_growth_reserve_is_identity`、`reserve_step_storage_outside`、`reserve_step_preserves_independent_source`、`reserve_step_preserves_independent_source_cell`、`resize_result_preserves_independent_source`、`resize_result_preserves_independent_source_cell`、`ReleaseResult`、`releaseSequence`、`release_old_token_retired`、`release_old_alias_fails`、`allocate_result_inv`、`resize_result_inv`、`grow_result_preserves_outside`、`grow_result_prefix`；`VecContracts` 入口：`firstAppendAllocate`、`firstAppendReserveStep`、`first_append_with_independent_buffer` | 首分配与替换分配分开：`AllocateResult` 从 cap=0 dangling 经 `issue` 得新堆 token，不要求全局 storage 为空；`ResizeResult` 要求 `newTokenNe : new.token ≠ old.token`、实际 `issue`/`release` 序列、`resize_new_token_live`、`resize_old_token_retired`、`oldCellsCleared` 仅对 `i < old.mem.cap` 的旧分配槽清除、旧前缀 cell 内容相等（`prefixValues`）；`AllocateResult`/`ResizeResult` 的 `preservesOutside` 要求地址不等于新/旧分配槽且按旧单元真实宽度与分配槽区间 `storageCellDisjointFrom` 不相交，论证保留外部 storage 不变；`slotAddr_end_le_range`、`slot_intervals_disjoint_of_byteRangesDisjoint`、`slot_interval_disjoint_range_of_byteRangesDisjoint` 从字节区间分离推出槽位区间分离；`resize_old_alias_fails` 返回旧 `storage=none ∧ ¬live new.locks old.token`；`ReserveStep` 将无需扩容/扩容建成操作转移，`no_growth_reserve_is_identity` 由转移证明状态/storage/token/可读性不变；`reserve_step_preserves_independent_source(_cell)` 与 `resize_result_preserves_independent_source(_cell)` 证明在共享存储、源槽按真实宽度可读且源与新旧分配槽区间不相交时，reserve 前可读的源槽在操作后仍存有同一单元（含已有容量扩容）。该结论不涵盖任意指针的活性；`firstAppendAllocate`/`firstAppendReserveStep`/`first_append_with_independent_buffer` 给出共享存储具体例：空 Vec（cap=0/len=0）与地址 0 已写一字节的独立缓冲，首次 `issue` 分配、reserve 1 后保留源单元并追加长度 1、内容为该字节；`ReleaseResult` 含实际 `release` 锁转移，`release_old_alias_fails` 证明旧别名存储清除且旧 token 不 live；`push` 调用前 `VecInv`、容量/宽度/来源；`ResizeResult` 的 `allocationSequence` 对应 `reallocate_fat` 先新分配再复制再释放旧对象 | 未证明实际 allocator 函数与新 state 的具体生成（`ResizeResult`/`AllocateResult` 仍是关系契约，其 `preservesOutside`/`oldCellsCleared` 为契约字段；`allocationSequence` 以现有 `issue`/`release` 方程约束，未从 ribs 全部失败路径建模 R002/池耗尽）；对齐/填充字节、ZST/stride 0、析构/移动语义未验证 |

| `v.as_slice()` | `vec.an:56-58`：`@slice_from_parts(self.ptr(), self.raw_vec.len)`；`vec.ptr()` 处理 ZST/非 ZST | `pub fn`；普通切片类型 `T[]`；调用者之后访问切片受切片/引用检查约束 | `Vec.Operations.as_slice_view_exists`、`Vec.Operations.SliceReadable`、`Vec.Operations.pop_keeps_old_slice_readable`、`Vec.Operations.pop_old_last_still_readable`、`SliceContracts.derived_slice_read_needs_live` | `VecInv` 给出 layout/来源和 `len≤cap`；`View.slice origin token stride 0 len auth` 的授权范围由 `origin.requested = cap*stride` 推出；首次实际读取的 live 检查由 `derived_slice_read_needs_live`/`Step.read_ok` 所需 `accessOK` 承担 | 只证明构造形状与来源，未证明后续所有切片访问路径与 ZST；与 T002/T003 的 `SliceRange`/`subSlice` 对应是模型条件结论 |

| `v.spare(n)`、`v.advance_len(n)`（包内写/公布） | `vec.an:181-192`；唯一生产调用 `lib/src/core/string.an:87,103`（`String.push`）；拒绝夹具 `tests/basic/std/core/vec/{spare_denied,advance_len_denied}.err.an`，期望 `tests/output/basic/std/core/vec/*.ans` 报 `E399 method ... only visible within its defining package` | `pub(package)`：仅 `std` 包内模块可调用；`lib/package.anx` 声明 `allow_restricted=true` 与 `ffi=true`；包外直接调用编译失败 `E399`，作用域/权限不能证明初始化 | `Vec.Allocation.ReserveStep`、`Vec.Allocation.reserve_step_inv`、`Vec.Allocation.reserve_step_prefix`、`Vec.Operations.spare_result_of_reserve`、`Vec.Operations.SpareResult`、`Vec.Operations.advanceLen_preserves_inv`、`Vec.Operations.advanceLen_inv_implies_capacity`、`Vec.Operations.advance_without_write_breaks_inv`、`Vec.StringContracts.writeRange_spec`（`.shape`/`.inv`/`.readable`）、`writeRange_objects`、`writeRange_cap`、`writeRange_stride_owner`、`writeRange_written`、`writeRange_len`、`writeRange_base`、`writeRange_slotAddr`、`writeRange_storage_at`（原前提投影）、`writeRange_preserves_inv`、`writeRange_readable`、`Vec.StringContracts.string_push_from_code`、`Vec.StringContracts.string_push_composed` | `SpareResult` 由 `ReserveStep` 构造（`spare_result_of_reserve`），`pointerAddr = after.mem.slotAddr after.len`，token/owner 均取自 reserve 后状态；无需扩容由 `ReserveStep.noGrowth`/`no_growth_reserve_is_identity` 证明状态、storage、token 与旧可读性不变，扩容走 `GrowResult`；写满 `[old_len, old_len+n)` 后 `advance_len` 只增加长度，`string_push_from_code` 由 `stringPushLen code` 推出 1–4 分支并用 `string_push_spec` 完成写入/公布组合；`writeRange_storage_at` 定位写入地址 | 实际 reserve/allocator 函数未从源码构造（`ReserveStep` 是转移契约）；`writeRange` owner/值来源由模型前提给出 |

| `String.push(c)` | `lib/src/core/string.an:73-104`：按 `code` 选择 `n=1..4`，`spare(n)` 一次预留，分支写入 `p[0..n-1]`，最后 `advance_len(n)` | `pub fn`；`String` 持有 `Vec<u8>`；调用者只看到 `str` 不变量 | `Vec.StringContracts.stringPushLen`、`string_push_code_range`、`string_push_spec`、`string_push_from_code`、`string_push_composed`、`string_push_n_branch`、`writeRange_spec`；`Vec.Allocation.ReserveStep`；`Vec.Operations.spare_result_of_reserve`、`advanceLen_preserves_inv`、`advance_without_write_breaks_inv` | `string_push_composed` 从 `VecInv before` 与 `ReserveStep before reserved (stringPushLen code)` 出发，经 `spare_result_of_reserve` 导出 `SpareResult`/返回指针（`sp.pointerAddr = reserved.mem.slotAddr reserved.len`、token/owner 对应 reserve 后状态），不从调用点直接假设容量或 `VecInv reserved`；`stringPushLen` 从 code 分支推出 1≤n≤4；`WriteRangeShape` 的 `hwidth` 要求每个写入值与槽宽一致，`outside` 要求保留地址不等于各目标槽且旧单元区间与目标槽写入区间 `ByteRange.disjoint`；分支写入 `writeRange` 实际连续写入并置 written，`writeRange_storage_at` 证明写入单元格位于 `sp.pointerAddr + j * reserved.mem.stride` 且内容为 `bytes j`；最后 `advanceLen`；`VecInv`、容量 `len+n≤cap`、字节宽度 1 与 `ValueSourced` 先于公布；先写后 `advance_len` | 未证明 UTF-8 编码正确性、写入字节的数值编码、实际 `reserve`/分配器函数行为；`ReserveStep` 是模型转移契约；分支重排/其他写入缺失时不能套用 |

| `v.pop()` | `vec.an:91-99`：`len==0` 返回 None；否则先 `len -= 1`，再从旧末项读取 `*end` | `pub fn` | `Vec.Operations.pop_nonempty_result`（本行以下 pop 结论均在 `Vec.Operations`）、`pop_empty_none`、`pop_nonempty_result`、`pop_keeps_old_slice_readable`、`pop_old_last_still_readable` | `VecInv`、`len>0`：新长度前缀仍初始化；旧末项在物理存储中仍可按初始化事实读取；`popVec` 长度公布与读取顺序体现在 `popVec` 更新长度后读索引 | 未建模元素 Drop/析构；`Value` 仅宽度/视图来源；旧切片读取依赖底层分配未释放/未重分配，不是独立有效证明 |
| `v.extend_from_slice(slice)` | `vec.an:135-151`：注释要求源不指向目标（`reserve` 可能移动），`count==0` 返回；`reserve(count)`；逐元素 `Clone` 或按位复制后 `push` | `pub fn`；元素 `T` 可 `Clone` 或按位复制；切片来源由调用者提供 | `Vec.Append.ExtendSetup`、`extend_spec_requires_independent_source`、`overlapping_source_cannot_use_extend_spec`、`overlapping_old_target_cannot_use_extend_spec`、`appendFrom`、`appendFrom_step_some`、`appendFrom_shape`、`appendFrom_spec`、`appendFrom_old_prefix`、`extend_from_slice_contract`、`extend_spec_zero_count_keeps_length`、`extend_spec_new_values_sourced`（均在 `Vec.Append`）；`ReadContracts.ReadLoopRuns`、`readLoopRuns_round_facts`、`readLoopRuns_appended_from_round`、`readLoopRuns_bufferLayout`、`readLoopRuns_cap_same`、`readLoopRuns_rounds_bufferLayout`；`VecContracts` 入口：`callbackSource`、`callbackSource_inv`、`callbackSource_readSlotValue`、`callbackSource_value_width`、`cellContentAt`、`callbackValues`、`extend_from_callback_round`、`first_append_with_independent_buffer`；`Vec.Allocation.reserve_step_preserves_independent_source_cell` | `ExtendSetup` 只列输入：目标/源/预留后状态 `VecInv`、`count≤source.len`、`reserved.len=target.len`、容量、源与预留后及目标旧区域均不相交（`sourceDisjoint`/`sourceDisjointOld`）、`oldPrefixReserved`、`sourceValues`、`sourceWidth`、`sourceSourced`；`appendFrom` 递归读取源内容并逐槽 `writeVecSlot` 写入、最后更新 len；由引理推导结果 `VecInv`、长度、旧前缀内容保持、新槽内容等于源 cell 内容、目标范围外 storage 保持。`extend_from_slice_contract` 增加 `AppendShape.outside` 的不相交前提：保留地址不等于各追加目标槽且旧单元区间与目标槽写入区间 `ByteRange.disjoint`；`extend_from_callback_round` 增加共享存储前提 `hsharedStorage : target.mem.state.storage = r.after.state.storage`，从 `CallbackRun.after` + `thisCallFresh` + `BufferLayout` 构造 `callbackSource`/`callbackValues`，验证 `VecInv source`、源槽值/宽度/来源，接入 `ReserveStep` 并调用 `extend_from_slice_contract`，得出每个追加 cell 的内容等于该回调 trace 的 `lastWriteValue` 且索引在本轮 `wrote`，同时证明 `reserved` 与最终 `result` 在 `r.after.slotAddr j` 保留源单元存储；`first_append_with_independent_buffer` 给出空 Vec、独立缓冲一字节与首次追加 1 的具体例；`ReadLoopRuns` 的有限多轮组合保持 buffer layout/cap，逐轮追加取自该轮写入 | 实际 `reserve` 移动、Clone 回调与 allocator 行为未从真实 `Vec` 字节指针构造；`extend_from_callback_round` 的 `hscalar` 前提要求回调新增字节是标量 u8 值；元素析构、零大小元素、padding、FFI 未验证；源引用旧目标的别名由 `sourceDisjointOld` 排除；共享关系仅为 storage 投影相等，不证明完整原生状态/锁表等价 |

| `v.swap_remove/insert/remove` 及批量搬移 | `vec.an:103-129`、`310-317`（`move_bytes`/`@ffi_parts`/`memmove`）、`404-422`（`shift_tail`/`swap_remove`） | `pub fn`；`@memcpy` 非重叠要求由调用者保证；`memmove` 是 C `memmove` 外部契约；零字节提前返回 | `Vec.Bulk.SlotMoveSpec`（含 base/owner/len/stride frame；本行余下声明均在 `Vec.Bulk`）、`SlotCopySpec`、`nonzero_overlap_not_copy_spec`、`zero_count_no_destination_change`、`move_dest_snapshot`、`move_frame_outside_dest`、`slotMoveUntouchedCond`、`cell_width_of_vecInv`、`InsertStep`、`insert_step_len`、`insert_step_value`、`insert_step_prefix`、`insert_step_tail`、`insert_oob_rejected`、`insert_tail_zero_move`、`RemoveStep`、`remove_step_len`、`remove_step_returned`、`remove_step_tail`、`remove_oob_rejected`、`remove_tail_zero_move`、`SwapRemoveStep`、`swap_remove_step_len`、`swap_remove_step_copy_dest`、`swap_remove_step_outside_untouched`、`swap_remove_copy_ranges_disjoint`、`swap_remove_last_no_copy` | 外部 `SlotMoveSpec` 只给 move 的 frame 契约；`SlotMoveSpec.untouched` 通过 `slotMoveUntouchedCond` 按旧单元真实宽度与目标/源槽区间不相交保留外部单元，宽度来自 `cell_width_of_vecInv`，槽位分离来自 `slotAddr_intervals_disjoint`；`InsertStep` 要求 `tailMove`、`shiftedLen`、容量、值宽度/来源并由 `insertWritten shifted index value` 实际写入和 len 更新，`insert_step_prefix/value/tail` 从 move frame+写入推出；`SlotMoveSpec.untouched` 使用 `slotMoveUntouchedCond` 按旧单元真实宽度与目标/源槽区间不相交保留外部单元 `cell_width_of_vecInv`/`slotAddr_intervals_disjoint` 建立宽度分离；`RemoveStep` 由 `tailMove`、读旧值、长度更新构造，`remove_step_tail/returned` 推出；`SwapRemoveStep` 分 last/copy，copy 用 last cell 实际 `writeVecSlot` 到 index 后 len-1；长度 3 的首项/末项 `swap_remove`、中间 `insert`、从头 `remove`、尾零移动、越界 `S001` 先于移动均有定理；`@memcpy` 非重叠/零字节与 C `memmove` 外部契约保留 | 未证明具体函数实现满足 `SlotMoveSpec`（关系作为 C/库契约模型）；部分元素、填充字节、任意位模式、析构回调、`memcpy` 重叠调用责任、ZST/stride0、实际 libc 行为未验证；overlap 时非重叠 `memcpy` 契约只拒绝、不做动态拒绝承诺 |

| `str.from_slice_unchecked` / `str.from_slice` | `lib/src/core/str.an:10-24`、`lib/src/core/string.an:43`、`lib/src/core/io.an:138`、`anx/src/driver/*`、`anx/src/package/*` 等调用；`from_slice` 先 `is_valid_utf8` 再 `@str_from_parts`；unchecked 直接构造 | `pub static fn`；任何模块可调用；`from_slice_unchecked` 的 UTF-8 与可读字节责任归调用者；`from_slice` 的 `None` 表示验证失败；`str` 切片路径上的 `@slice_get_ptr`/`@slice_get_len` 只读取当前视图 | 没有专用 Lean UTF-8 定理；其字节切片输入可复用 `SliceContracts`/`Vec.Operations` 的切片可读性/来源模型（`derived_slice_first_live_check`、`SliceReadable`） | 调用者保证 `from_slice_unchecked` 的字节是有效 UTF-8 且输入切片可读；`from_slice` 依赖 `is_valid_utf8` 算法正确性；返回 `str` 的后续读取依赖切片/引用检查 | UTF-8 验证与编码算法未证明；静态检索到的调用者包括 `lib/src/core/{path,string,str,io,fmt}.an`、`lib/src/num/{u64,format/fixed}.an`、`yianc/src/frontend/lexer.an`、`anx/src/driver/*`、`fmt/src/*`、`lsp/src/*`、`bootstrap/*` 和 多个 bench 测试；未逐一证明全部调用者满足 UTF-8/范围前提 |
| `std.ffi.memory.copy_from` / `copy_to` | `lib/src/ffi/memory.an:5-15`：`@ffi_parts(destination/source)` 取得 `(pointer,length)`；`count > length` 报 `S001`；`count != 0` 才调用 C `memcpy`；`bootstrap/ffi/src/bytes.an:12,30` 实际调用；`tests/package/ffi_scalar/src/main.an:32-39` 覆盖零/非零与空指针 | `pub(ffi) ffi fn`：只有 `ffi=true` 包内的获准 FFI 代码可调用（`docs/grammar/17.ffi.md`）；普通 YIAN 代码不可直接命名；`std` 有 `ffi=true`；导入 FFI 包不传播权限 | 静态审查；模式部分由 `SliceContracts` 的 `@ffi_parts`/切片范围规则对应；不含专门 Lean 函数模型 | YIAN 侧保证：`@ffi_parts` 只从 `u8[]` 视图取地址/长度；`count≤length` 的 `S001` 检查；零 `count` 不调用 C。仍需调用者/C 绑定保证：非零时 C 指针至少有 `count` 可读字节、`cptr` 不越界、`destination` 与 `source` 非重叠（`memcpy` 契约）、目标可写且长度 `count`；`@ffi_parts` 不做 C 指针解引用/有效性检查 | 未证明 C `memcpy` 调用责任、C 侧内存布局/对齐、C 指针来源生命周期、外部绑定是否满足条件；未附原生探针或原生 FFI 测试；该接口是 FFI 契约缺口，不宣称任意调用安全 |
| `Read.read_to_bytes` 默认实现 | `lib/src/core/io.an:110-134`：`buffer: u8[4096]`、`@assume_init(buffer)`；循环 `self.read(buffer.as_slice())`；`Ok(0)` 结束；错误 `output.drop()` 后传播；正常分支 `output.extend_from_slice(buffer[0..count])`；`read_fd` 在 `io.an:98-107`；File/Stdin/BufReader/PipeReader 实现见 `io.an:226,297,342`、`process.an:341`，测试夹具 `tests/basic/std/core/io/streams.an:5` | trait 默认方法对所有 `Read` 实现者可用；`Read` trait 公开，包外可写实现；`File`/`Stdin`/`BufReader`/`PipeReader` 的 `read` 是包内或公开实现；调用点 `fs.an:195,203`、`io.an:136,226`、`io.an:297,342`、测试夹具 | `ReadContracts.CallbackRun.trace`、`CallbackEvent`、`TraceRuns`、`CallbackValid.runs`（回调模型与下表 callback 结论均在 `ReadContracts`）、`read_before_write_rejected`、`write_then_read_executes`、`read_then_write_same_sets`、`callback_append_from_readability`、`callback_fresh_from_writes`、`over_capacity_action_fails`、`callback_read_requires`、`callback_effect_survives_error`（输出队列保留/清除语义）、`over_capacity_step_keeps_callback_effects`、`count_alone_not_readable`、`count_alone_not_fresh`、`Initialization.markAssumeInit_no_write`、`lastWriteValue`、`wroteIn_of_lastWriteValue`、`lastWriteValue_some_of_wroteIn`、`traceWritesDisjoint`、`traceRuns_writesDisjoint_of_legal`、`traceRuns_storage_lastWrite`、`traceRuns_storage_lastWrite_legal`、`ReadLoopRuns`、`readLoopRuns_round_facts`、`readLoopRuns_appended_from_round`、`readLoopRuns_bufferLayout`、`readLoopRuns_cap_same`、`readLoopRuns_rounds_bufferLayout`、`extend_from_callback_round`（`VecContracts` 入口；`first_append_with_independent_buffer` 同） | 模型用有序 `trace` 执行：`read i` 要求当时 `readable i`，`write i v` 要求容量/宽度/source 并实际更新存储；因此 `先读后写` 在未初始化槽被 `read_before_write_rejected` 拒绝，`先写后读` 由 `write_then_read_executes` 执行，同读写集合 `read_then_write_same_sets` 不能区分顺序；`callback_read_requires` 从 trace 推出读取需旧可读或本轮先写；`traceRuns_storage_lastWrite` 证明最终单元格内容等于 trace 的最后写入值，无写入分支仅在旧单元与写入路线不交时保持旧存储，合法等宽槽从 stride 推出；`writeSlot_storage_self` 需正宽，`writeSlot_readable_other_iff` 需新值宽度等于槽宽并从槽区间分离推出保留；`ReadLoopRuns` 建模有限次回调复用同一缓冲并保持 layout/cap，`readLoopRuns_appended_from_round` 证明每个正追加轮次的源单元格内容来自该轮 `lastWriteValue` 且 `wrote`；`extend_from_callback_round` 在共享 storage 前提下进一步组合 reserve 与追加，证明最终追加字节来自本轮回调且独立缓冲单元在 reserve/追加后保持；首次正追加的首次分配不要求全局存储为空（`first_append_with_independent_buffer` 给出共享存储具体例）。`B=4096` 特化；`Ok(0)` 不进追加；`Err` 通过 `executeReadStep` 丢弃输出队列但保留回调产生的 buffer/effects；超容量经切片 `S001` 在追加前失败且保留 callback buffer | 未证明外部实现满足 `TraceRuns`/写入契约；trait 签名允许实现返回 `Ok(n)` 而不写 `n` 字节或读旧缓冲区；`@assume_init` 只是承诺，不产生写入/可读性；未证明 `read_fd`/OS C 行为及原生完整循环/重入；`extend_from_callback_round` 要求回调新增字节为标量 u8（`hscalar`）；UTF-8 组合未证明。R-01 仍为未决产品契约缺口，未宣称原生漏洞 |

| `Read.read_to_string` | `io.an:135-143`：调用 `read_to_bytes()`，`str.from_slice(data.as_slice())`；`None` 返回 `InvalidData`；成功 `String.from(text)`；`defer data.drop()` | trait 默认方法；所有 `Read` 实现；`fs.an:200` 调用 | 静态组合：依赖 `read_to_bytes` 边界与 `str.from_slice` 验证 | `read_to_bytes` 的条件结论 + `from_slice` 的 UTF-8 检查；错误传播/释放由 `defer` 源码约束 | `read_to_bytes` 未决缺口 R-01 传递到此路径；UTF-8 验证算法未证明；错误分支的 `data.drop` 与原生析构未建模 |

## 7. 候选简化决策表

| 候选 / 被去掉判断 | 结论 | 保持的检查与条件 | 等价 / 反例证据 | 兼容与成本转移 | 下一步证据 |
| --- | --- | --- | --- | --- | --- |
| 在已成功取得父指针的 `Index<Range>` 路径，省略 `SliceFromParts` 对子长度的 `R001` 字节上界判断 | **条件可省（仅本地模型）** | 仅当父 `SliceGetPtr` 已成功（父长度 ≤ `FAT_MAX_EXTENT_BYTES / stride`）且 `lo≤hi≤length`；保留 `S001` 顺序/上界、父 `R001`、指针偏移 `S004`、地址 span `S004` | `SliceContracts.sliceRangeShape_skip_child_equiv`、`sliceFromPartsShape_skip_equiv`（对任意正步长、合法与空区间、越界和地址回绕条件证明等价）；去掉父上界时父长度超过 `limit / stride` 会从父范围检查拒绝改为指针跨度检查拒绝（`parent_bound_check_must_remain` 对任意 `Stride` 构造使用该 `stride` 的切片见证，区分 `.parentExtent` 与 `.pointerSpan`，两分支都拒绝）；跳过父上界分支直接在原始长度和算术检查上失败，不构造超宽 `View`；`SliceContracts` 已删除私有 `FatPtr`、改为 `module` + `public import YianSafety.Core.Safety`，共享 Core `View.pointer`（`dataAt` 坐标）；地址跨度失败由 `sliceFromPartsShape_overflow_fails` 与 `builtinSliceRange_address_span_fails` 证明 | 仅编译器优化；若移除判断，新构造路径或未来父范围不变量失效时会改变首个错误码；没有产品改动 | 需要对实际 lowering 的父范围证据、raw/ZST 与所有 `SliceRange` 路径审计，再另审优化 |
| `Live` 第二次检查省略（同一凭据直线读写 / 菱形同见证） | **条件可省（仅局部模型）** | 支配使用点的保留 witness、同一符号 word/凭据；读写不改变锁表；菱形合并仅当每个前驱同一见证；Delete/Realloc/未知/动态调用/退出帧使事实失效；空间/宽度/种类检查始终保留，已存但种类或宽度不符时保留与省略路径都拒绝 | `read_skip_equiv_of_live`、`read_second_same_credential_ok`、`read_retained_fails_without_live`、`read_spatial_failure_survives`、`read_kind_mismatch_survives`、`read_kind_mismatch_both_paths`、`read_width_mismatch_both_paths`、`rwSeq_live_of_live`、`join_sound`、`invalidation_transitions`；地址相同重载不同凭据反例 `same_address_reload_differs` | 仅编译器消除 pass；错误行为要求 live 首失败保持；循环外提、全 CFG、调用摘要、LLVM 生成未证明；源码 `intersect` 跳过无状态前驱的差异使实现条件未完全闭合；`apply_scope_exit_sound` 固定 `resolve`/`locks`，未证明锁表变化后其余别名仍有效；需对 CFG 固定点/收敛/word_of/loads 实现及 LLVM 生成建立独立证明或验证器；先处理 L-01 |
| `swap_remove` 的 `@memcpy` 非重叠约定 | **不可省为动态检查；作为调用方契约保持** | `swap_remove` 仅在 `index` 与 `last` 不同槽位间复制，槽位点范围不相交（`swap_remove_copy_ranges_disjoint`）；`stride!=0` 且 `index!=last` 才调用；零字节不访问 | `Vec.Bulk.SlotCopySpec`/`nonzero_overlap_not_copy_spec`、`Vec.Bulk.zero_count_no_destination_change`、`Vec.Bulk.swap_remove_last_no_copy` | `memcpy` 重叠调用是未定义行为；不能改为运行时拒绝而不改变产品 ABI/错误契约；需维持调用方证明 | 对 `move_bytes`/`shift_tail` 的 `memmove` C 契约、部分元素/析构调用继续审查；无产品改动 |
| `Read.read_to_bytes` 的缓冲区 `@assume_init` 与“计数即写入” | **未决（不省；契约缺口）** | 保留 `@assume_init`；保留 `Ok(0)`/`Err`/边界处理与追加前切片 `S001`；任意 `Read` 实现仍必须证明写出 [0,n) 与回调期间读取前提 | `Initialization.markAssumeInit_no_write`、`ReadContracts.count_alone_not_readable`、`ReadContracts.count_alone_not_fresh`、`ReadContracts.traceWritesDisjoint`、`ReadContracts.traceRuns_writesDisjoint_of_legal`、`ReadContracts.traceRuns_storage_lastWrite_legal`、`ReadContracts.callback_read_requires`、`ReadContracts.over_capacity_action_fails`、`ReadContracts.over_capacity_step_keeps_callback_effects`、`Representation.Integrity.capacity_declaration_previous_round_no_source`、`prior_round_readable_not_current_write`、`claim_initialized_no_storage_update`、`read_kind_mismatch_both_paths` | 若收窄接口或增加写约束会改变 trait/实现者兼容性；当前仅记录缺口，等待接口/契约产品决策 | 需要明确 `Read::read` 的写入/读取/计数契约、外部实现责任与 `@assume_init` 边界，再做接口审查（R-01） |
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

- `SliceContracts`：`SliceFailure` 语义失败类别（`.bounds`、`.parentExtent`、`.pointerSpan`、`.addressSpan`），`checkedByteExtentWith_ok`/`_error_of_exceeds`、`sliceGetPtr_succeeds`/`_parentExtent_fails`/`_authorized_any`、`sliceFromPartsChecked_result`/`_succeeds`/`_parentExtent_fails`/`_pointerSpan_fails`、`sliceRangeShape_ok`/`_bounds_fails`/`_parentExtent_fails`/`_error_not_ok`/`_iff_subSlice`/`_skip_child_equiv`、`sliceFromPartsShape_skip_equiv`/`_overflow_fails`、`builtinSliceRange_checks`/`_iff_subSlice`/`_view`/`_address_span_fails`、`derived_slice_first_live_check`、`derived_slice_read_needs_live`（对任意 `expected` 拒绝不 live 的读/写）、`derived_slice_read_kind_mismatch_rejected`、`parent_bound_check_must_remain`（对任意 `Stride` 构造同一步长的切片，结论绑定该步长）、`address_span_overflow_exists`。现为 `module`，全部私有声明共享 Core `View.pointer`（`dataAt`）；`sliceGetPtr` 返回 `.pointer ... start 0 (length*stride) ...`，`sliceGetPtr_authorized_any` 结论为 `Within p.bytes p.origin.userRange`；无第二份 `FatPtr`。
- `Initialization`：`SlotMemory`、`BufferLayout`、`writeSlot_readable_self`、`writeSlot_readable_other_iff`（新值宽度等于槽宽，槽区间分离推出保留）、`writeSlot_storage_self`（正宽）、`writeSlot_storage_other`（`ByteRange.disjoint` 前提）、`writeSlot_storage_other_slot`、`slotAddr_intervals_disjoint`、`writeSlot_bufferLayout`、`newRound_readable_iff`、`markAssumeInit_no_write`、`declareWritable_no_write`、`slotAddr_ne`。
- `ReadContracts`：`CallbackEvent`、`TraceRuns`、`CallbackRun`/`CallbackValid`、`CallbackRun.thisCallFresh`、`ReadLoopRuns`、`lastWriteValue`、`traceWritesDisjoint`、`traceRuns_writesDisjoint_of_legal`、`traceRuns_storage_lastWrite`（无写入分支仅对不交旧单元或空位置保持相等）、`traceRuns_storage_lastWrite_legal`、`read_before_write_rejected`/`write_then_read_executes`/`read_then_write_same_sets`、`callback_read_requires`/`callback_fresh_from_writes`/`callback_append_from_readability`、`count_alone_not_readable`/`count_alone_not_fresh`（任意缓冲/槽位条件）、`ReadFailure.capacity`、`over_capacity_action_fails`、`over_capacity_step_keeps_callback_effects`、`callback_effect_survives_error`、`ok_zero_finishes`/`err_propagates`/`within_capacity_appends`、`readLoopRuns_round_facts`/`readLoopRuns_appended_from_round`/`readLoopRuns_bufferLayout`。标准库 `read_to_bytes` 使用 `u8[4096]` 缓冲的实现对应留在本节说明；库内超容量拒绝对任意 `cap`、`n` 成立，不固定 4096。
- `Vec.Basic`：`VecState`、`VecInv`、`emptyVec_inv`、`writeVecSlot_storage_self`（正宽）、`writeVecSlot_storage_other`（`ByteRange.disjoint` 前提）、`writeVecSlot_storage_other_slot`、`writeVecSlot_readable_self`/`_other`（新值宽度等于槽宽）、`writeVecSlot_preserves_inv`、`lenSucc_preserves_inv`、`readSlotValue` 基础引理。
- `Vec.Allocation`：`AllocateResult`/`ResizeResult`/`GrowResult`/`ReserveStep`/`ReleaseResult`、`ResizeFailure.exceedsBounds`、`storageCellDisjointFrom`、`slotAddr_end_le_range`、`slot_intervals_disjoint_of_byteRangesDisjoint`、`slot_interval_disjoint_range_of_byteRangesDisjoint`、`resize_overflow_rejected`/`resize_failure_unpublished`、`resize_preserves_prefix`、`resize_old_alias_fails`/`resize_old_token_retired`/`resize_new_token_live`、`grow_result_inv`/`grow_result_len`/`grow_result_prefix`、`no_growth_reserve_is_identity`、`reserve_step_inv`/`_len_same`/`_capacity`/`_storage_outside`/`_prefix`、`release_old_token_retired`/`release_makes_old_slots_unreadable`/`release_old_alias_fails`、`slotAddr_ne_of_disjoint`、`reserve_step_preserves_independent_source`/`_cell`、`resize_result_preserves_independent_source`/`_cell`。
- `Vec.Operations`：`PushStep`/`push_step_preserves_inv`/`push_step_len`/`push_slot_preserves_inv`、`popVec`/`pop_empty_none`/`pop_nonempty_result`/`pop_keeps_old_slice_readable`/`pop_old_last_still_readable`、`push_then_pop_lengths`、`as_slice_view_exists`、`SliceReadable`、`advanceLen_preserves_inv`/`advanceLen_inv_implies_capacity`/`advance_without_write_breaks_inv`、`SpareResult`/`spare_result_inv`/`spare_result_len_same`/`spare_result_capacity`/`spare_result_of_reserve`。
- `Vec.Bulk`：`SlotMoveSpec`/`SlotCopySpec`、`slotMoveUntouchedCond`、`cell_width_of_vecInv`、`nonzero_overlap_not_copy_spec`、`zero_count_no_destination_change`、`move_dest_snapshot`、`move_frame_outside_dest`、`swap_remove_copy_ranges_disjoint`/`swap_remove_last_no_copy`、`BulkFailure.outOfBounds`、`insertIndexCheck`/`insert_oob_rejected`、`InsertStep` 与 `insert_step_len`/`_value`/`_prefix`/`_tail`、`insert_tail_zero_move`、`removeIndexCheck`/`remove_oob_rejected`、`RemoveStep` 与 `remove_step_len`/`_returned`/`_tail`、`remove_tail_zero_move`、`SwapRemoveStep` 与 `swap_remove_step_len`/`_last_branch`/`_copy_dest`/`_outside_untouched`。
- `Vec.Append`：`appendFrom`、`appendFrom_step_some`/`appendFrom_step_none`/`appendFrom_zero`、`AppendShape`/`AppendFacts`（形状保留 `vals` 宽度、目标槽区间与旧单元 `ByteRange.disjoint` 的 `outside` 前提）、`appendFrom_shape`（`hwidth`）、`appendFrom_spec`、`appendFrom_old_prefix`、`ExtendSetup`、`extend_spec_requires_independent_source`、`overlapping_source_cannot_use_extend_spec`、`overlapping_old_target_cannot_use_extend_spec`、`extend_from_slice_contract`、`extend_spec_zero_count_keeps_length`、`extend_spec_new_values_sourced`。
- `StringContracts`：`writeRange`、`WriteRangeShape`/`WriteRangeFacts`（`hwidth` 与按目标槽写入区间分离的 `outside` 前提）、`writeRange_all`/`writeRange_shape`/`writeRange_spec`、弱前提投影 `writeRange_objects`、`writeRange_cap`、`writeRange_stride_owner`、`writeRange_preserves_inv`、`writeRange_readable`、`writeRange_written`、`writeRange_len`、`writeRange_base`、`writeRange_slotAddr`、`writeRange_storage_at`、`stringPushStep`/`string_push_spec`/`stringPushLen`/`string_push_code_range`/`string_push_from_code`/`string_push_composed`/`string_push_n_branch`（1–4 字节编码分支）。
- `VecContracts` 入口：`callbackSource`/`callbackSource_inv`/`callbackSource_readSlotValue`/`callbackSource_value_width`、`callbackValues`、`cellContentAt`、`firstAppendAllocate`、`firstAppendReserveStep`、`first_append_with_independent_buffer`、`extend_from_callback_round`（新增 `outside` 条件按每轮回调值的宽度与目标槽写入区间分离）；保留 `public import YianSafety.Core.Safety` 的传递接口。
- `LiveReuse`：`LiveWord`、`CheckLoc`、`FactState`、`FactEffect`、`AccessFailure.notLive`/`.spatial`、`AccessResult`、`witnessDominates`、`readBody`/`readRetained`/`readSkipped`（均检查 `width`、`0 < byteCount` 与 `cell.content.readKind = expected`）、`read_skip_equiv_of_live`/`read_second_same_credential_ok`/`read_retained_fails_without_live`/`read_spatial_failure_survives`/`read_storage_missing_survives`/`read_kind_mismatch_survives`/`read_kind_mismatch_both_paths`/`read_width_mismatch_survives`/`read_width_mismatch_both_paths`/`skipped_read_still_checks_kind`、`same_address_reload_differs`、`RWSeq`/`rwSeq_preserves_live`/`rwSeq_live_of_live`/`rwSeq_factSound`、`retain_fact_sound`、`joinTwo`/`joinTwo_has_same_witness`/`joinTwo_drops_single_witness`/`joinTwo_drops_different_witness`/`join_sound`、`diamond_joined_fact_sound`、`exit_frame_kills_credential`/`scope_exit_removes_witness`、`decideCheck`/`decide_omitted_has_sound_witness`/`decide_kept_without_witness`、`first_check_failure_is_retained`/`skipped_read_still_checks_space`、`invalidation_transitions`（每类失效各一项）。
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
- 运行时指针范围、fat 步进、地址回绕、切片范围和执行时错误 S001/S002/S004 的模型结论由 §10 的 B 模块给出；完整区间存储更新、按种类读取、实际写入分解以及布局/初始化/整体复制由 §11 的表示完整性模块给出；受限实现、库包装和整程序对应继续由后续工作项负责；§9 本身不修改 `Core`、`Stdlib`、`Analysis`、原生编译器、清单、测试夹具或构建配置，也不减弱既有证明范围。
- 包装函数内部是否按预期初始化、`Read`/回调是否写满缓冲、`@assume_init`/`unsafe` 责任和 FFI 外部 C 内存有效性，属于 D/E/F 的契约与后续验证；本模块只证明 A 侧的源码权限归属与授予边界。

交接：`B` 已在 §10 对 §9.4 的切片路径与合成事件清单核对指针范围与来源；`D` 使用 30 项内建和 FFI 判定表；`E` 使用公开包装、包内调用与回调的归属/可见性结论；`F` 使用 `Authorized`/`accepted_authorized` 的投影假设边界。任何新的合成受限路径、公开接口或清单权限语义变化都需重新审查本模型；后续工作项需要各自的授权与验证范围。

### 9.6 入口与导入

`proof/YianSafety.lean` 追加 `import YianSafety.Authority.Permission`、`import YianSafety.Provenance.Closure` 与 `import YianSafety.Representation.Integrity`；从入口或直接导入各自模块后，`YianSafety.accepted_authorized`、`YianSafety.trace_provenance`、`YianSafety.read_step_has_complete_write_source` 等私有名称均不可见（仅报 `unknownIdentifier`），公开入口的 `YianSafety.memory_safety` 仍可检查且公理为 `[propext, Classical.choice, Quot.sound]`。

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
| 静态完整指针授权受表示与地址边界约束 | `GrantShape.pointer dataAt offset extent`；`toView? origin token shape = some view` | `GrantShape.toView?`、`grant_pointer_address_fits`、`grantValues_contains` | `base + dataAt + offset` 与 `base + dataAt + extent` 的 64 位可表示性独立检查；授权区间从 `dataAt` 起必须包含视图 | `toView?` 同时检查 `fullPointerFieldsFit32`、`Within {start:=dataAt, extent:=extent}`、`addressFits64 (origin.base + dataAt + offset)` 与 `addressSpanFits64 origin.base dataAt extent`；`grantValues_contains` 把目录授权定位到初始值池 |
| 任意前缀的临时值可追到目录或分配根 | `CatalogInitial`、`RevTrace`、`TempOrigin` | `trace_provenance`、`provenance_preserves_step`、`temp_origin_root_chain`、`temp_origin_chain`、`trace_pointer_root` | 初始目录的静态对象登记真实；`StaticGrant` 的表示与授权检查覆盖静态视图 | `TempOrigin.initial`/`allocHeap`/`allocStack` 为根，复制、移动、派生、读取沿父位置或写入单元回溯；复制、移动、派生和指针写入的父位置由 `HistoryStep.inputs` 绑定；根结论由实际 `SourceChain` 单调性推出 |
| 存储中的指针载荷能追到有效写入，读出追到该单元 | `CellOrigin` 与 `RevTrace`；`state.storage address = some cell` | `trace_storage_origin`、`trace_storage_pointer_root`、`cell_origin_pointer_payload_traced`、`read_step_origin` | 模型覆盖完整半开区间单元；正常可达存储正宽且两两不重叠；字节级初始化、字段布局和整体复制由 §11 的 `Representation.Integrity` 与运行时实现责任分工 | `CellOrigin` 的 `writePointer`/`writeScalar` 绑定写入事件与当时选中输入位置；`carry` 通过 `PreservesCellAt address cell.content.width` 排除与完整区间相交的写入、分配清理与清除；相同内容再次整写仍以最后一次事件为来源 |
| 写后可读到写入值，读值沿写入输入继承来源，且条件有合法初态见证 | `ResolvedOp` 写操作、成功 `Step.write`、后态 `accessOK`；读请求使用 `value.readKind` | `write_then_read_succeeds`、`read_after_write_succeeds`（Core）、`initial_write_read_derivation`、`write_read_conditions_have_instance`、`initial_allocation_derivation_nonempty`；`Integrity` 的 `read_step_has_complete_write_source`、`read_pointer_payload_root`、`pointer_offset_past_extent_roundtrip_exists` | 读还需后态 `pointerAvailable`（由选中写视图留在 values 提供）与同址完整单元且种类等于 `value.readKind`；见证从 `initialState` 的实际 `allocHeap` 出发并继续写读传播；`short_write_rejects_old_read_then_full_write_restores` 给出短写破坏与整写恢复见证 |
| 任意分量平面选择保持原快照对应、允许重排/重复且缺分量失败 | 有限 `items : List (Nat × View)` 或 `Component` 列表；每项源位置在快照中为指针 | `copy_list_executes`、`copy_list_executes_aux`、`pointerItems?_sound`、`pointerItems?_complete`、`component_missing_cannot_execute`、`component_copy_executes` | 源码调用/返回/聚合的扁平化由源码 lowering 产生；模型只证明给定位置列表的复制序列 | 每步选 `copied.length + sourceIndex`，旧快照值在头插后仍可定位；新插入值不会误作原输入；标量分量不在 `items` 中不引入来源；列表位置复用标准库 `List.mem_of_getElem?`、`List.getElem?_append_right` 与 `List.getElem?_drop` |
| 任意实际来源子链保持 origin/token 与区间包含 | 任意 `SameChain`、实际事件关系 `SourceStep`/`SourceChain`、`moveResult`、`applyDerivation`、`ViewSteps` | `sameChain_refl`、`sameChain_trans`、`sourceStep_monotone`、`sourceChain_monotone`、`sourceChain_trans`、`move_edge_chain`、`derive_edge_chain`、`steps_edge_chain`、`moveResult_monotone`、`applyDerivation_monotone` | 纯 `moveResult` 仅对完整指针；切片/引用移动不在模型接受边内 | `Occurrence` 以状态/事件/位置区分重复相等值，`SourceStep` 记录实际事件边（含复制、移动、派生、读写、单元格保持），`SourceChain` 为其传递闭包；任意祖先到后代不依赖根节点替代 |
| 可表示越界移动、末尾空切片、越末尾拒绝与往返恢复 | 任意正 `Stride`、有符号元素数、可表示偏移/地址及分 `inBounds` 条件 | `stepOK_of_signedByteDelta`、`stepOK_of_conditions`、`moveResult_exists_of_conditions`、`moveResult_exists_of_signedDelta`、`moveResult_roundtrip`、`moveResult_roundtrip_accessOK`/`_live`/`_readCheck`/`_writeCheck`、`fullPointerToSlice_at_extent_empty`、`fullPointer_past_extent_fails`、`slice_empty_reference_fails` | `offset ≤ extent` 不是存储不变量；访问、引用、字段和转换点按 `inBounds`/`accessOK` 检查；往返仅在两次移动均成功时成立 | 复用 `View`/`Semantics` 公共引理，不复制 Core 私有证明；越界保存只允许位置，不允许形成引用/字段/空切片；读写在恢复后仍要求单元/载荷条件 |
| 撤销后任意后缀旧凭据不复活，失败不发布 | `Step.release` 或 `Step.exitFrame` 成功；任意 `RevTrace` 后缀 | `revTrace_heapSteps`、`revTrace_frameSuffix`、`released_token_never_live`、`exited_frame_never_live`、`frameSuffix_retired`、`dead_token_rejects_success_ops`、`dead_token_operations_terminate`、`not_succeeds_terminates`、`released_old_view_moves_with_dead_token`、`released_old_copy_succeeds`、`exitFrame_none_step_preserves_outer` | 堆槽复用、其他堆/帧操作与后缀形如 `HeapSteps`/`FrameSuffix`；`exitFrame none` 不撤销外层凭据；旧复制仍可移动/复制但不能访问 | 堆凭据由 `retired_never_live` 覆盖；帧凭据由 `frameSuffix_retired` 与 `exitFrame_retired_never_live` 这类公开引理组合；失败步统一由 `failed_step_no_effect` 排除效果和后继 |
| 可信片段必须给出输入、逐步操作数约束、展开，并限制输出来源 | `FragmentContract grants pre post steps`（含 `inputs`/`input_valid`、`operands_allowed`）、已有前缀 `RevTrace start pre older` | `FragmentContract`、`OperandsAllowedList`、`StepOperandsAllowed`、`fragment_step_operand_allowed`、`OutputSpec`、`fragment_attaches`、`revTrace_append`、`revTrace_drop`、`trusted_fragment_outputs` | 外部调用的实际输入位置与效果必须由调用点/源码给出展开；不能展开的路径不设通过构造器 | 单一 `RevTrace` 组合片段与已有前缀；每步选中的指针操作数必须为片段已产生头位置、平移后的声明输入位置或静态目录授权；`transferred` 只能指向声明输入位置并核对前态视图，`granted` 只能取固定目录授权，`produced` 必须位于片段实际产生的头位置；任意前态值池位置不能直接冒充操作数或转移输出 |
| 原生实现与工作区限制 | 仅静态源码对照；无原生测试或外部验证 | §10.4–§10.6、§11 | 词法/解析、类型推断、宏/derive 展开、ABI、分配器、真实 LLVM/运行时字节效果和 FFI 由其他工作项负责；模型层完整区间与复制条件见 §11 | `proof/` 私有 Lean 证明与 README 对应表；入口导入仅增加私有模块 |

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
  `carry` 要求 `PreservesCellAt address cell.content.width` 且地址存储不变，因此与完整区间相交
  的目标写、分配清理或清除不能沿用旧来源；实际写入分解与无破坏后缀的定理在 §11 列出。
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
| `yianc/src/analysis/lowering/sequences.an` | `dynamic_buffer` 在无 `@alloc` 权限时降级（“未初始化堆分配…否则逐元素初始化”），成功生成 `DynBuffer`；`tuple`/`array`/`repeated_array` 生成聚合值 | `allocHeap`/`allocStack` 为 `RootOrigin`；`DynBuffer`/聚合分量按 `copy_list_executes` 与 `ResolvedOp` 传播；初始化写/清存储由完整区间 `clearStorageRange` 与 `write` 事件建模；`Integrity` 区分空存储、分配清理与局部写入，并证明填充/未初始化字段不作为来源 | `lowering` 保证数组/元组初始化顺序；运行时分配器与初始化状态跟踪由后续契约负责 |
| `yianc/src/analysis/lowering/conversion.an` | `convert` 做字面量/数值转换、聚合强制与 `AddrOf`/`BitCast`；`convert_function_address` 生成函数地址 | 相同完整视图转换可保持 `SameChain`；重设基址/位转换（`BitCast`）不硬套同源结论，仅作为受限/FFI 外部路径 | `convert` 的语义转换由源码类型规则保证；重解释与函数地址不在普通指针结论 |
| `yianc/src/analysis/lowering/arguments.an`、`calls.an`、`methods.an` | `borrow_arguments` 把调用实参借出为 `SourceArgument`；`call`/`invoke`/`call_with_receiver`/`call_values` 生成 `Call`/`Invoke`/`MethodCall`；`method`/`method_arguments`/`method_receiver` 显式构造接收者 `AddrOf` 并适配 `apply_deref_path` | 形式参数/返回/接收者按 `Component` 列表扁平化为同一输入快照位置，`component_copy_executes` 覆盖重排/重复；缺分量由 `pointerItems?_sound`/`pointerItems?_complete` 与 `component_missing_cannot_execute` 排除在完整执行之外 | `lowering/calls` 与绑定规则保证调用约定；递归/未知外部调用不得仅凭“调用受信”直接通过，需 `FragmentContract` 展开 |
| `yianc/src/analysis/lowering/aggregate.an`、`patterns.an`、`closure.an`、`trait_object.an`、`control_flow.an` | `construct`/`variant`/`field` 生成构造与 `FieldAccess`；`pattern_binding`/`test_pattern` 生成模式绑定/条件；`closure` 生成 `HirKind.Closure` 捕获；`make_trait_object`/`dynamic_method` 生成 trait object 调用；`branch` 合并分支 | 字段选择由 `fieldReference`/`ResolvedOp` 承接；捕获、模式绑定和分支合流按 `Component` 的选定分量复制；动态方法调用的接收者与实参按位置传播；分支不改变已选输入集合 | 模式测试/条件分支的运行时选择由源码语义保证；闭包环境布局与 trait object 分派实现由后续工作项核对 |
| `yianc/src/analysis/lowering/builtins.an` | `builtin` 处理 `SizeOf`/`Implements`/`Append`/`Write`/`Print`/`Panic` 与 FFI/受限内建、`SliceRange`/`SliceFromParts` 等；返回 `HirKind.Builtin` | 普通内建不产生指针来源；受限 `Alloc`/`Realloc`/`SliceRange`/`SliceFromParts`/`SliceGet*` 的 AST 节点由 `Permission` 判权限；内部生成的 `SliceRange` 由 lowering 形状产生，不能伪造 `internal` 标签 | `Permission` 的 E501/FFI 边界；原生内建实现/内存效果由 D/E/F |
| `lib/src/core/pointer.an`、`slice.an`、`str.an` | `pointer.index(Range)` 用 `@slice_from_parts(start,len)`；`Slice.as_struct` 取 `@slice_get_ptr`/`@slice_get_len`，`index`/`get`/`first`/`last` 及 `str.as_slice`/`from_slice_unchecked` 走受限内建或公开包装 | `SliceContracts`/`VecContracts`/`StringContracts` 契约；`Provenance` 对普通 `slice` 视图、空尾、越界与返回/回调来源给出模型链；受限内建建视图必须由调用边界建立有效跨度 | 标准库包装的实现对应由 E；`@slice_from_parts`/`@str_from_parts` 的入口合法性由权限边界与库不变量共同承担；D 的 `Restricted.Views`/`Copy`/`Allocation`/`Boundary`/`Contracts` 给出这些受限操作的输入、检查顺序、成功/拒绝/终止规则与 30 内建清单映射（§12） |
| `yianc/src/analysis/lowering/control_flow.an`、`yianc/src/codegen/cfg/model.an` | CFG `Operation`：`Load`/`Store`/`Call`/`Invoke`/`Address`/`Extract`/`FieldAddress`/`EnumPayloadAddress`/`PointerOffset`/`PointerDifference`/`IndexAddress`、`Return`、`Drop`、`Alloc`/`Release` 等；`GuardSite`（`AfterAllocation`/`BeforeRelease`/`AfterArgumentLoad`/`SliceRange` 等） | `HistoryStep` 的 `allocHeap`/`allocStack`/`release`/`move`/`derive`/`read`/`write` 对应 CFG 语义操作；`Address`/`FieldAddress`/`IndexAddress` 按 `Initial`/`fieldReference`/`copy` 的模型边界；指针算术/比较不产生新授权链 | CFG 生成与类型化操作保持由编译器前端；CFG 优化（inline/eliminate/cleanup）未在模型内证明 |
| `yianc/src/codegen/llvm/pointer/allocation.an`、`memory.an`、`lifetimes.an` | `allocate_fat` 检查 `FAT_HEAP_MAX_BYTES` 并写 8 字节头/返回 fat 地址；`checked_heap_base` 只允许根偏移 0 释放；`release_fat`/`reallocate_fat` 释放旧槽并发新凭据；`pointer_offset` 计算 `stepOK` 并检查 `S004`；`lifetimes.build`/`escaped`/markers 跟踪局部和返回生命周期 | `allocHeap`/`release`/`moveResult`/`FrameSuffix`/`exitFrame`/`released_token_never_live` 对应成功与失败边界；释放后根偏移非 0 由 `checked_heap_base`/`release` 拒绝；`realloc` 旧视图失败由 `FrameSuffix`/堆步进覆盖；`lifetimes` 的事件边界对应栈帧撤销 | LLVM lowering 的内存/ABI 正确性与运行时 C 锁表由 D/F/运行时负责；模型不证明 LLVM 位级实现 |
| `yianc/src/codegen/llvm/pointer/representation.an`、`safety.an`、`checks.an` | `make_full_pointer`/`make_view`/`make_place_pointer` 构造完整指针 24 B、切片/`str` 24 B、普通引用 16 B 的 fat 视图；`pointer_cast` 区分引用/切片/指针与 `BitCast`；`check_pointer_span`/`live`/`check_access`/`check_in_bounds`/`check_view`/`enter_frame`/`frame_lock`/`end_frame` 执行 offset≤extent、extent、64 位地址与 live 检查；`safety_check` 插入访问/边界/复制检查 | `Core.Semantics` 的 `Step` 成功条件、`View` 的 `authorized`/`accessOK`、`ReadKind`/`Value.readKind` 的类型化读写检查、`Provenance` 的 `moveResult_roundtrip_*`、`read_step_origin`、`released_token_never_live` 对应其模型；`Integrity` 的 `view_authorized_fields`、`full_pointer_view_representation`、`slice_view_representation`、`reference_view_representation`、`view_does_not_impose_address_fit` 记录抽象表示边界；末尾/越末尾拒绝与 `S001`/`S002`/`S003`/`S004`/`S006`/`S007` 语义分离见 §7.1 | LLVM IR 生成与运行时检查实现保持为外部保证；`ReadKind` 是证明层种类，LLVM 不新增运行时种类标签，前端静态类型/确定赋值规则与调用方排除错读和部分覆盖；真实字段/枚举 ABI 布局、对齐、`Trunc` 前提和生成结果保真仍由源码映射承担 |
| `yianc/src/analysis/resolution/...`、`yianc/src/analysis/passes/restricted.an`、`Authority/Permission.lean` | `inject_prelude`/`derive`/`restricted` 生成与重检；`accepted_authorized`/`scan_authorized`/`generated_rechecked`/`walkSelected`/`internal_origin` 给出前端权限归属 | `Permission` 的 `Grant`/`Authorized`/`InternalOrigin` 模型与 §9 表；普通生成节点不伪造 `internal` 来源；FFI/受限节点须经 A 的包权限与目标单元权限 | A 只保证权限归属；B 的普通来源链不替代 A 的 E501/FFI 判定，D/E/F 继续核对运行语义 |

### 10.5 反向源码映射（LLVM 构造、装载与返回点反查）

| 反向观察点 | 应能反查到 | 对应模型结论/未覆盖 |
| --- | --- | --- |
| `make_full_pointer`/`make_view`/`make_place_pointer` 构造结果 | 构造前完整视图的来源、同一 origin/token、子区间包含或新分配根 | `TempOrigin`/`CellOrigin` 的构造与 `sameChain_trans`；新增完整根只能由 `allocHeap`/`allocStack` 的规范结果或初始授权产生；`pointer_cast` 重设表示时若不属于可投影复制则列为外部路径 |
| `index_address`/`IndexAddress`/`PointerOffset` 装载并生成地址 | `stepOK` 的 `base+next` 地址条件、`stepOK_fitsOffset32`、`stepOK_offset_eq`；越界保存不生成访问 | `moveResult_exists_of_conditions`、`moveResult_roundtrip`；`fullPointer_past_extent_fails`；访问点再由 `accessOK`/`inBounds` 检查 |
| `FieldAddress`/`FieldAccess`/`EnumPayloadAddress`/`FieldAt` | `FieldLayout`、基元素对齐/步长、`fieldReference` 授权包含 | `Core.View.fieldReference_preserves`/`fieldReference_slice_element`、`ResolvedOp` 字段操作；`Integrity` 的 `fieldProjection_within_outer`、`fieldProjection_ranges_disjoint`、`padding_not_field_source`、`source_branch_switch_disables_ready_without_storage_change`/`branch_switch_disables_ready_without_storage_change` 对应当前字段/源目标分支与填充分离；真实 ABI 对齐与枚举布局由源码映射假设 |
| `Load` 从 `storage` 读取类型化单元 | 最近仍生效的 `write` 事件及其选中输入值 | `CellOrigin` 的 `writePointer`/`writeScalar` 与 `PreservesCellAt address width`；`trace_storage_origin`、`read_step_origin`；`Integrity` 的 `read_step_has_complete_write_source`、`read_requires_matching_write`、`read_kind_mismatch_fails`、`read_width_mismatch_fails`、`read_missing_cell_fails`、`zero_width_read_no_success` 证明读需最近完整匹配写入且无覆盖/清除；模型不新增运行时种类标签 |
| `Store`/`memcpy`/`@memcpy` 写入与复制 | 被写入的 `value` 是否从前态值位置选中；源的独立来源保持 | `write_then_read_succeeds`、`moveResult`/`TempOrigin` 仅对指针值传播；`Integrity` 的完整区间更新使相交旧单元失效，`CopyComponent` 的源/目标 `FieldProjection` 分别绑定各自对象、范围、对齐、活跃分支与表示兼容性，`applyCopyComponents_*` 证明快照式整体复制、目标对应与外部不交保持；`CopyComponent.source_cell_valid`/`copy_plan_target_cells_valid`/`copy_plan_legal_preserves_invariants` 证明源/目标单元有效与存储不变量保持；`SlotCopySpec`/Vec/String 契约处理库层槽位复制；字节拆解/重组中间态仍不在本模型内 |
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
  由编译器和运行时工作项承担；`ReadKind` 的存储种类匹配由抽象模型检查，前端静态类型/确定赋值
  规则负责保证原生 `Load`/`Read` 使用预期种类、正宽度与完整单元，原生没有新增运行时种类检查。
- **边界**：本模型只把普通源码/生成路径投影到 `State`/`Step`；受限内建、FFI 和公开包装的
  权限准入由 §9 的 A 负责；完整区间存储更新、类型化读取、来源分解以及布局/初始化/整体复制
  的抽象条件由 §11 的 `Representation.Integrity` 负责，原生实现、真实 ABI 布局、字段分散写合并、
  字节拆解重组与整程序对应分别交给 D/E/F 或 C2；`FragmentContract` 不接受无展开的外部调用，
  也不把历史对象相同或输出满足局部安全性当作通过条件。

## 11. 指针表示完整性（Representation.Integrity）

[Integrity.lean](YianSafety/Representation/Integrity.lean) 在 §10 的 `RevTrace`/`CellOrigin`/`SourceChain`
和 §10.2 的完整存储区间语义上补充读写表示、实际写入来源以及布局、初始化与整体复制契约。
模块使用 `module`、`import all` 导入 `Provenance.Closure`、`Stdlib.Initialization` 与
`Stdlib.ReadContracts` 及所需 Core 声明；入口只追加 `import YianSafety.Representation.Integrity`，
模块内全部新声明均为 `private`。Core 内新增的区间、存储与存储形状辅助定理同样为 `private`，经
`import all` 供下游证明复用；从库入口可直接访问的新增声明仅为 `ByteRange.disjoint`、`ReadKind`
与 `Value.readKind`，以及签名按 §11 迁移的既有公开定理。本节与 §1–§6、§8、§10 的同名事实应一起核对；没有新增原生运行时
检查，也没有序列化格式变化。

### 11.1 公开契约变化与定义

`Core.View` 新增共享半开区间判据与交叠分类：

```lean
abbrev ByteRange.disjoint (a b : ByteRange) : Prop :=
  a.extent = 0 ∨ b.extent = 0 ∨ a.stop ≤ b.start ∨ b.stop ≤ a.start

inductive ByteRange.OverlapClass (a b : ByteRange) : Prop
  | equal ... | insideLeft ... | insideRight ... | crossLeft ... | crossRight ...
```

`Core.Semantics` 用完整单元区间更新存储，并区分读取预期表示：

```lean
def setStorageAt (storage : Storage) (address : Nat) (cell : Cell) : Storage :=
  fun i =>
    if cell.content.width = 0 then storage i
    else if i = address then some cell
    else match storage i with
      | none => none
      | some old =>
        if ByteRange.disjoint ⟨i, old.content.width⟩ ⟨address, cell.content.width⟩
        then some old else none

def clearStorageRange (storage : Storage) (base length : Nat) : Storage :=
  fun i =>
    if base ≤ i ∧ i < base + length then none
    else match storage i with
      | none => none
      | some old =>
        if ByteRange.disjoint ⟨i, old.content.width⟩ ⟨base, length⟩
        then some old else none

inductive ReadKind where
  | scalar
  | pointer
  | slice (stride : Stride)
  | reference (stride : Stride)

def Value.readKind : Value → ReadKind
  | .scalar _ _ => .scalar
  | .pointer (.pointer ..) => .pointer
  | .pointer (.slice _ _ stride ..) => .slice stride
  | .pointer (.reference _ _ stride ..) => .reference

-- Op
  | read (view : View) (offset byteCount : Nat) (expected : ReadKind)

abbrev ReadCheck (state : State) (view : View) (offset byteCount : Nat)
    (expected : ReadKind) : Prop :=
  pointerAvailable state view ∧ accessOK state view offset byteCount ∧
    0 < byteCount ∧
    ∃ cell, state.storage (view.origin.base + offset) = some cell ∧
      cell.content.width = byteCount ∧ cell.content.readKind = expected
```

`Step.read_ok`/`Step.read_fail` 携带显式 `expected`；成功读要求存储单元的 `width` 与
`readKind` 均匹配请求，效果仍记录实际 `cell.content`。`Op.read` 的旧三参数用法不再接受；
所有读取调用和 `SafeEffect.read` 分支均使用 `value.readKind` 或前端给定的显式 `ReadKind`。
`write_storage_other` 增加 `ByteRange.disjoint` 前提（异址并不足以推出保持）；
`read_succeeds_ignores_objects`、`zero_width_read_fails`、`read_ok_value_width`、
`read_ok_positive_width`、`read_preserves_inv`、`read_preserves_locks`、`read_preserves_storage`、
`read_preserves_objects`、`read_live_iff`、`read_after_write_succeeds`、
`pointer_write_read_source`、`stale_view_ops_fail`、`release_then_read_keeps_old_invalid`
携带 `expected`/`value.readKind`，原结论在任意 `ReadKind` 下保留；`read_after_write_succeeds`
与 `pointer_write_read_source` 的读步骤由已知写入值 `value.readKind` 请求。

### 11.2 主张 → 任意前提 → 定理 → 剩余假设 → 实现依据

| 主张 | 量化前提 | 定理/定义 | 剩余假设 | 实现依据 |
| --- | --- | --- | --- | --- |
| 任意半开区间交叠分类完备，邻接、空区间与正宽交叠分开 | 任意 `ByteRange` `a b` | `ByteRange.disjoint`、`ByteRange.OverlapClass`、`byteRange_disjoint_comm`、`byteRange_disjoint_iff_contains`、`byteRange_overlap_classification`、`byteRange_overlapClass_iff` | 仅 `Nat` 半开区间；物理地址回绕另由 `addressSpanFits64`/`stepOK` 的 64 位条件约束 | `byteRange_overlap_classification` 按端点顺序穷举等区间、两向包含与左右交叉；空区间不会被误判为非空交叠 |
| 正宽写与清理删除所有相交旧单元并保留不相交单元；可达存储正宽且两两不重叠 | 任意手工 `Storage` 更新/清理；`Reachable state`；`CatalogInitial start grants` | `setStorageAt_of_width_zero`、`setStorageAt_self`、`setStorageAt_other_none`/`_disjoint`/`_overlap`、`setStorageAt_eq_some_cases`、`clearStorageRange_zero_length`、`clearStorageRange_inside`/`_outside_none`/`_outside_some_disjoint`/`_outside_some_overlap`、`StorageWellFormed`、`storageWellFormed_preserves_step`、`reachable_storageWellFormed`、`catalog_initial_storageWellFormed`、`storageAt_preserves_inv`、`allocHeap_clears_storage` | `Inv` 不新增字段；`StorageWellFormed` 只从空存储初态与成功步推出，不假定所有手工构造状态满足；正常可达存储不含零宽记录 | 完整区间直接作用于单一 `Storage`；任意手工存储的更新行为与可达状态定理分开陈述 |
| 成功读位置、完整值、宽度与种类与请求一致；反向由真实输入构造成功；不匹配无成功且终止无效果 | 成功 `Step.read` 或 `ReadCheck` 输入、存储单元、宽度/种类不匹配、缺单元、零宽 | `read_success_constraints`、`read_rejected_of_not_check`、`read_kind_mismatch_fails`、`read_width_mismatch_fails`、`read_missing_cell_fails`、`zero_width_read_no_success`、`read_expected_unique`、`read_succeeds_of_conditions`、`read_ok_value_width`、`read_ok_positive_width`、`read_succeeds_ignores_objects`；`scalar_write_read_roundtrip`、`pointer_write_read_roundtrip`、`slice_write_read_roundtrip`、`reference_write_read_roundtrip` | 前端负责把源码读类型投影为 `expected` 并保证静态类型匹配；Core 无运行时种类标签；`ReadCheck` 同时保留空间、正宽度、单元存在与种类/宽度条件 | `ReadCheck` 是成功读的充要检查；`read_rejected_of_not_check` 从失败推导无成功分支和终止步；`read_expected_unique` 表明成功结果与存储种类一致且 `expected` 由请求给出、不在 `Step` 中从结果反推参数；同宽指针/切片、标量/指针、不同步长切片/引用均由 `read_kind_distinct_shapes` 与不匹配引理区分 |
| 写后可按已知值种类回读，越界偏移值仍完整存取 | 成功写、后态 `pointerAvailable` 与 `accessOK`；完整指针 32 位偏移/范围与 64 位地址条件 | `read_after_write_succeeds`、`pointer_write_read_source`、`stale_view_ops_fail`、`step_total`、`safe_effect_of_step`、`memory_safety`、`view_pointer_offset_past_extent_exists`、`pointer_offset_past_extent_roundtrip_exists`、`full_pointer_view_representation`、`slice_view_representation`、`reference_view_representation` | 读仍需后态同址完整单元、活性和空间条件；越界偏移保存不代表可解引用；`View` 构造不蕴含任意 `Nat` 地址可被机器表示（`view_does_not_impose_address_fit`） | 同种回读对四种 `Value`/视图形态由 `read_after_write_succeeds` 与 `Value.readKind` 化简给出；越界偏移见证从 `initialState` 合法 `allocHeap` 出发，经实际 `move` 得到偏移 32 > 范围 24 的视图，写入后读回完整 `View`，展示全字段保存与访问条件分离 |
| 任意合法前缀的成功读可拆出实际写入步、完整值、宽度、种类和读前后缀；未破坏后缀保持旧单元；无写、清理、部分/错种覆盖不能拼回旧表示，整写可重建 | `CatalogInitial start grants`、`RevTrace start pre older`、成功 `Step.read` 或成功写与后续 `RevTrace` | `cell_origin_decomposes`、`read_step_has_complete_write_source`、`read_requires_matching_write`、`read_without_write_impossible`、`partial_or_wrong_kind_writes_cannot_satisfy_read`、`cell_origin_head_write_source`、`preserved_write_read_succeeds`、`write_suffix_preserves_storage`、`short_write_rejects_old_read_then_full_write_restores`、`allocHeap_clears_overlapping_cell`、`allocStack_clears_overlapping_cell`、`allocHeap_overlap_breaks_preservation`、`allocStack_overlap_breaks_preservation` | 流水分量拼接、字节拆解重组和真实编码往返不在完整单元模型内（见 §11.5 的 C2 判断）；读规则本身不假设“最近写入完整”，该性质由实际历史分解证明 | `CellOrigin.writePointer`/`writeScalar` 绑定写事件、地址与选中输入；`carry` 共享 `PreservesCellAt address width`；`read_step_has_complete_write_source` 从实际 `RevTrace` 给出写步与后缀，二者方向互补得到必要/充分条件；相同值再次整写仍以最新写步为来源（`cell_origin_head_write_source`）；分配清理通过完整区间移除相交旧单元 |
| 读回的指针载荷继承实际写入值的根与同源/同凭据/范围包含；容器 owner 与载荷 token 独立；覆盖或拷贝不撤销已有副本/已撤销 token 不复活 | `CatalogInitial`、成功读、写入来源、`SourceChain`、已存在临时值或独立存储副本 | `read_pointer_payload_root`、`cell_owner_payload_token_independent`、`write_keeps_values_and_independent_copy`、`overwrite_cannot_revive_dead_token`、`trace_storage_pointer_root`、`cell_origin_value_chain`、`sourceChain_monotone`、`FragmentContract`/`trusted_fragment_outputs` | `FragmentContract` 仍要求展开、输入位置、每步操作数许可与显式输出；旧副本的可用性/活性仍需外部对象记录与凭据条件 | 指针载荷沿实际 `CellOrigin`→`CellOrigin` 链追到目录授权或分配根；覆盖仅改变相交存储单元，`values` 与不相交单元副本由 `write_preserves_objects`/`write_storage_other` 保持；`write_preserves_locks` 推出写不改变撤销状态 |
| 字段及数组槽定位、范围包含和分离从布局/步长推出；填充不是字段来源；写入填充仍按物理区间 | 任意 `FieldProjection`/`FieldLayout`、正 `Stride`、槽宽与字段偏移/宽度、数组下标界限、对齐与活跃分支前提 | `slotBytes`、`slotBytes_within_array`、`fieldBytes_within_slot`、`fieldBytes_within_slotBytes`、`fieldBytes_within_outer`、`fieldBytes_disjoint`、`fieldBytes_disjoint_of_relative_disjoint`、`fieldBytes_width_le_stride`、`fieldProjection_within_outer`、`fieldProjection_ranges_disjoint`、`strideRange_disjoint`（与 `Initialization.slotAddr_intervals_disjoint` 共享参数的私有引理）、`padding_not_field_source`、`padding_write_remains_physical_cell`、`view_value_width_and_kind` | 对齐、真实 ABI/LLVM 字段偏移与枚举布局由前端/实现保证；模型只把布局区间、正步长与槽宽作为输入；重叠联合、niche 和动态布局不在归约范围，列为投影前提 | `FieldLayout.fits` 与 `Stride.positive` 给出字段宽度/偏移边界；相对区间分离经共同地址平移传递到槽位；`FieldProjection.Aligned` 与 `FieldProjection.TargetObject` 是复制分量的显式布局/目标前提；填充位于字段区间外，不作为字段来源，但物理写入在存储中产生真实单元并参与区间失效 |
| 初始空、分配清理与局部初始化分开；可写容量、声明初始化、上轮残留或本轮计数都单独不足以建立本轮来源 | 任意 `SlotMemory`、`BufferLayout`、空初态或写入后的 slot memory | `initialState_storage_empty`、`capacity_declaration_previous_round_no_source`、`missing_cell_not_readable`、`assume_init_no_new_source`、`declare_writable_no_new_source`、`claim_initialized_no_storage_update`、`new_round_storage_same`、`new_round_missing_not_readable`、`prior_round_readable_not_current_write`、`writeSlot_establishes_source`、`count_alone_not_fresh_source`、`count_alone_not_readable`、`count_alone_not_fresh` | 普通 `Step` 没有 uninit 操作；声明初始化/`@assume_init` 是调用方承诺而非写入；逻辑失效必须由显式清理、轮次标记或活跃投影撤销表达；上轮仍真实可读的旧单元不等同本轮新写入 | 模型区分 `initialized`/`written` 与真实存储；`writeSlot` 以正宽和同槽宽建立真实单元；`newRound` 只清除本轮写入标记且 `newRound_readable_iff` 保留旧存储；只声称初始化/容量/计数不新建单元 |
| 当前分支约束：未选中的枚举载荷不作为当前可读来源，换分支停用旧投影而不自动清存储 | `CopyComponent` 的源/目标 `FieldProjection`、`CopyComponent.Ready snapshot sourceBranch targetBranch`、显式活跃分支 | `source_branch_switch_disables_ready_without_storage_change`、`branch_switch_disables_ready_without_storage_change`（对任意已 Ready 分量切换源或目标分支后存储不变而 Ready 失效）、`inactive_branch_component_not_ready`、`enum_inactive_branch_payload_rejected`、`field_projection_component_ready`、`CopyComponent.source_cell_valid` | 枚举分派/当前分支由前端/布局投影选择；Core 存储不知道分支，旧字节仍可能物理存在，必须由活跃分支守卫或显式清理拒绝使用；源、目标分支可不同，但各自必须与对应 `FieldProjection.branch` 相等；非结构化字节写只可保守清除相交表示 | `CopyComponent` 的 `source` 与 `target` 都是完整 `FieldProjection`；`Ready` 分别要求 `source.branch = sourceBranch`、`target.branch = targetBranch`，源/目标对象/范围/对齐/槽适配与源单元宽度/种类匹配，并要求 `source.Compatible target`（预期种类与字段宽度一致）；`field_projection_component_ready` 同时以源/目标投影构造分量；`copyPrecheck` 对任一非活跃分支组件返回 `none` |
| 任意合法快照的整体复制可构造，源/目标与快照对应、源/目标单元有效、存储不变量保持、外部不交保持、零长度无效果、失败仅保留成功前缀、重叠搬移读前快照 | 读前快照 `Inv snapshot` 与 `StorageWellFormed snapshot`；有限 `CopyComponent` 列表；每项 `Ready snapshot sourceBranch targetBranch`（源/目标布局、对象、范围、对齐、槽适配、各自活跃分支、表示兼容与源单元匹配）；`CopyPlanLegal`、`CopyPlanNoOverlap` 与目标两两分离 | `CopyComponent.ready_width`、`ready_positive`、`ready_target_kind`、`source_cell_valid`、`target_cell_valid`、`field_projection_component_ready`、`copy_precheck_some_of_ready`、`copy_precheck_none_of_not_ready`、`applyCopyComponent_preserves_inv`、`applyCopyComponents_preserves_inv`、`applyCopyComponent_preserves_storageWellFormed`、`applyCopyComponents_preserves_storageWellFormed`、`copy_plan_preserves_invariants`、`copy_plan_legal_preserves_invariants`、`copy_plan_target_cells_valid`、`applyCopyComponent_self`、`applyCopyComponents_preserves_some`/`_none`、`applyCopyComponents_targets`、`applyCopyComponents_outside`、`applyCopyComponents_objects`、`copy_zero_length_no_effect`、`zero_length_copy_not_zero_width_step`、`stepwiseCopy_failure_keeps_prefix`、`stepwiseCopy_failure_applies_only_ready_prefix`、`stepwiseCopy_complete`、`overlapping_source_dest_not_nonoverlap_plan`、`overlapping_copy_has_no_plan` | 调用者提供源/目标两侧合法字段投影、各自对象登记（源对象由源单元 owner 匹配、目标由 `destOwner` 匹配）、范围、对齐、槽适配和当前活跃分支；源/目标视图的 live/access 检查由调用它的访问步骤或外部约定保证，复制自身只做寻址单元更新；预检失败无结果，失败前缀不回滚；重叠搬移以读前快照值写入（允许双向/同址），普通非重叠复制要求源/目标范围分离；复制保持表示字段不推出存活、访问安全或可释放 | `CopyComponent` 直接持有源、目标两个 `FieldProjection`；`FieldProjection.byteCount`/`Compatible` 统一定义宽度与表示兼容；`Ready` 绑定 `source.TargetObject snapshot c.cell.owner` 与 `target.TargetObject snapshot c.destOwner`，并检查两侧 `Aligned`/`fit`/活跃分支；`source_cell_valid` 与 `target_cell_valid` 证明两侧单元有效；`applyCopyComponents_preserves_inv/_storageWellFormed` 证明不变量保持；`applyCopyComponents_targets`/`outside` 覆盖目标对应与外部不交保持；`copied_pointer_representation_does_not_imply_live` 从可达释放后状态实际执行 `copy` 给出不 live/不可访问反例 |
| 整体复制保持接收端 `View` 的 origin、token、offset/range、切片长度/步长与引用步长；越界偏移值字段完整保留 | 合法快照复制分量、`cell.content = .pointer view` | `copy_view_preserves_all_fields`、`copy_view_preserves_origin_token_range`、`copy_preserves_pointer_width_and_kind`、`view_value_width_and_kind`、`view_authorized_fields`、`fullPointer_fields_within_word_bounds`、`representation_widths` | 完整指针可用 `fullPointerFieldsFit32`、授权区间及地址条件表达；`offset > extent` 可在存储中保持，但引用/字段/访问另查跨度；Core 的 `Token` 是抽象身份，不推出真实 word 编码单射；真实机器对齐/表示映射由实现保证 | 复制只在目的地址更换目标 owner，`content` 原样保留，因此 `View` 全部字段与 `readKind`/宽度保持；`view_does_not_impose_address_fit` 给出 `View` 构造不约束 64 位地址的反例；`copied_pointer_representation_does_not_imply_live` 区分表示与活性/访问/释放条件 |

### 11.3 局部核查方式

`Integrity` 的全部声明为 `private`。在 `proof/` 内用固定 Lean 4.37.0 直接检查源码并在同一
文件作用域追加查询（先确认 `lake env lean --version` 与 `lean-toolchain` 一致）：

```bash
lake env lean YianSafety/Representation/Integrity.lean
file=YianSafety/Representation/Integrity.lean
{ cat "$file"; printf '\nnamespace YianSafety\n#check read_step_has_complete_write_source\n#check read_requires_matching_write\n#check partial_or_wrong_kind_writes_cannot_satisfy_read\n#check cell_origin_head_write_source\n#check preserved_write_read_succeeds\n#check fieldProjection_ranges_disjoint\n#check padding_not_field_source\n#check capacity_declaration_previous_round_no_source\n#check branch_switch_disables_ready_without_storage_change\n#check copy_view_preserves_all_fields\n#check copy_plan_target_cells_valid\n#check copy_plan_legal_preserves_invariants\n#check CopyComponent.source_cell_valid\n#check source_branch_switch_disables_ready_without_storage_change\n#check applyCopyComponents_outside\n#print axioms read_step_has_complete_write_source\n#print axioms copy_plan_target_cells_valid\n#print axioms copy_view_preserves_all_fields\nend YianSafety\n'; } | lake env lean --stdin
```

本地检查要求退出 0、无新增警告，关键结论公理仅为无公理或 `propext`、`Classical.choice`、
`Quot.sound` 的子集，不使用 `sorry`、`admit`、`native_decide` 或自定义公理；私有名称只在
声明文件作用域可见，入口导入后不可见。单文件与局部模型检查不等同于原生实现或全库回归。

### 11.4 源码与文档双向核查表

下表按“主张 → 任意前提 → 定理 → 剩余假设 → 实现依据”列出仓库内已静态核对的文档与源码
观察点；未列出的解析/类型/布局算法仍是外部前提，不把文本名称当作证明。

| 核对主题 | 文档与源码位置 | 模型符号与前提/失败路径 | 由谁保证及未覆盖 |
| --- | --- | --- | --- |
| 完整指针/切片/引用宽度与字段 | `docs/security.md §3, §5`；`docs/grammar/02.type_system.md:55-60,91-94,112-119,162-164`；`yianc/src/codegen/types.an:267-300`（`view_type`、`reference_type`、`fat_pointer_type`）；`yianc/src/codegen/representation.an:28-45`（`classify_representation` 区分 `FatPointer`/`FatView`/`FatReference`/raw/ZST） | `POINTER_BYTES=24`、`SLICE_BYTES=24`、`REFERENCE_BYTES=16`；`ReadKind.pointer`/`.slice stride`/`.reference stride`；`View.pointer` 含对象内 `dataAt`（授权 `[dataAt, dataAt+extent)`、`rootOffset = dataAt+offset`、存储/访问基址 `origin.base+dataAt`）；`full_pointer_view_representation`、`slice_view_representation`、`reference_view_representation`、`representation_widths`。成功读写要求位置、宽度与种类匹配；失败由 `read_kind_mismatch_fails`/`read_width_mismatch_fails`/`read_missing_cell_fails`/`zero_width_read_no_success` 推出终止无成功 | 源码与本文档统一为完整指针 24 B、切片/`str` 24 B、普通引用 16 B；真实 ABI 对齐、LLVM struct/枚举字段偏移与 raw 模式不借普通 fat 结论；ZST 与 `str` 编码边界由前端/实现承担 |
| 构造、转换与 `Trunc` 前提 | `yianc/src/codegen/llvm/pointer/representation.an:65-216`（`make_full_pointer` 注释调用者先建立 `offset ≤ extent ≤ FAT_MAX_EXTENT_BYTES` 再截断 32 位字段；`make_view` 写 pointer/word/length；`make_place_pointer`；`pointer_cast` 区分 pointer/slice/str/reference 并插入 `ByteExtent`/`CastAccess`/`CastNonempty`/`CastView` 守卫） | `View.pointer` 的 `fullPointerFieldsFit32` 只约束局部 `offset`/`extent` 可存入 32 位，对象内位置由 `dataAt` 表示，授权区间 `Within {start:=dataAt,extent:=extent}` 单独给出，`View.rootOffset = dataAt+offset` 可大于 `bytes.extent`；`view_monotone`/`moveResult`/`fullPointerToSlice`/`fullPointerToReference` 均按 `dataAt` 坐标平移并保留 `dataAt=0` 特化；`view_pointer_offset_past_extent_exists`、`pointer_offset_past_extent_roundtrip_exists`、`view_does_not_impose_address_fit` 展示存储/构造/访问条件分离；`moveResult_roundtrip_*` 覆盖可表示步进与往返 | `Trunc` 的运行时前提由调用点前的检查/守卫与前端类型规则保证；模型不从任意 `Nat` 推出 64 位地址可表示，也不证明 `View` 构造天然满足机器编码；`pointer_cast` 中 `BitCast`/重设基址/源类型不匹配路径为外部/受限责任；token 是 `Token` 抽象值，不证明真实 word 编码单射 |
| `Load`/`Read`/`Store`/`Write` 与前端类型 | `yianc/src/codegen/llvm/module.an:430-485`（`Store`/`Write` 对非 ZST 值按静态目标类型 store；`Load`/`Read` 按静态结果类型 load/address load）；`docs/grammar/08.expressions.md:146-151,293-297`；`docs/grammar/15.assign_semantics.md:1,7,23-46`；`yianc/docs/dev/10.cfg_ir.md:66-74`；`yianc/docs/dev/12.llvm_codegen.md:58-71` | `Step.read_ok` 要求 `ReadCheck` 的 `expected`、宽度和完整单元匹配；`write_ok` 要求 `value.width = byteCount` 且正宽；`StorageWellFormed` 保证可达存储正宽互不重叠；写入与清理使所有相交旧表示失效；`read_step_has_complete_write_source` 证明成功读必有完整写入与无破坏后缀，`read_requires_matching_write`/`partial_or_wrong_kind_writes_cannot_satisfy_read` 排除无写、部分写、错种写 | 实际 LLVM 没有因 `ReadKind` 新增运行时检查；前端类型/确定赋值/别名规则必须排除错读、部分重写与非法别名，模型只对已投影的成功 `Step` 证明；字段布局/对齐/枚举 ABI 由源码映射假设；原生实现与机器码未验证 |
| 枚举复制、数组重复/填充与 `MemCopy`/`AssumeInit` | `yianc/src/codegen/llvm/enums.an:174-184`（`enum_copy_at` 按 enum ABI 大小 `memmove`，允许重叠）；`yianc/src/codegen/llvm/memory.an:141-180`（`array_repeat` 逐元素 store、`fill` 逐元素 store）；`yianc/src/codegen/llvm/builtins.an:160-168`（`MemCopy` 调 `memcpy`）；`yianc/src/analysis/lowering/builtins.an:186-237`（`Undef`/`AssumeInit`/`MemCopy` 类型规则）；`docs/grammar/17.ffi.md:69-82`；`yianc/docs/dev/16.assign_semantics.md:1-48` | `padding_not_field_source`/`padding_write_remains_physical_cell` 区分字段与填充物理单元；`assume_init_no_new_source`/`declare_writable_no_new_source`/`claim_initialized_no_storage_update` 证明声明不写存储；`capacity_declaration_previous_round_no_source`/`prior_round_readable_not_current_write` 分离容量/轮次/计数与真实来源；`CopyComponent` 的源/目标投影、`Ready` 两侧布局/对象/分支/兼容条件与 `applyCopyComponents_*` 模型快照式整体复制并要求普通非重叠复制源/目标分离，`CopyComponent.source_cell_valid`/`copy_plan_target_cells_valid`/`copy_plan_legal_preserves_invariants` 证明合法复制的源/目标单元有效与存储不变量保持 | `enum_copy_at`/`fill`/`array_repeat`/`MemCopy` 的真实逐字节效果、字节级中间态、析构/回调与 FFI C 侧契约不由完整单元模型推出；`@assume_init` 与 `@memcpy` 调用方责任保持为外部前提；非重叠 `memcpy` 调用责任不能改为动态拒绝；`array_repeat`/`fill` 的实际 store 对齐和 ABI 大小由实现保证 |
| 标准库复制与发布顺序 | `lib/src/core/vec.an:61-65,125-151,181-192,404-422`（`push`/`extend_from_slice`/`spare`/`advance_len`/`shift_tail`/`swap_remove`）；`lib/src/core/io.an:66-134`（`@assume_init(buffer)`、`read_to_bytes` 追加前切片）；`lib/src/core/slice.an:100-120`（`to_vec`）；`lib/src/core/str.an:10-35`（`@memcpy` 读 word） | `Initialization`/`ReadContracts` 的槽宽与 `traceWritesDisjoint`/`traceRuns_storage_lastWrite`；`Vec.Allocation` 的 `storageCellDisjointFrom`/槽区间分离与独立源保留；`Vec.Append`/`StringContracts`/`VecContracts` 的 `outside`/`hwidth`/`callback` 结论；`Integrity` 的 `copyPrecheck`/`stepwiseCopy_failure_applies_only_ready_prefix` 区分成功前缀与失败发布；`LiveReuse.read_kind_mismatch_both_paths`/Slice 读拒绝种类不符 | 源码包装是否正确初始化、回调是否写满缓冲、`advance_len`/发布顺序与 FFI/C 外部内存由 D/E/F 及运行时负责；模型不证明 UTF-8 数值编码、析构、具体 allocator/libc 实现或原生测试 |
| 范围之外与 C2 判断 | `docs/security.md §3, §5`；`yianc/docs/dev/10.cfg_ir.md:28,66-74`；`yianc/docs/dev/12.llvm_codegen.md:58-71`；`yianc/src/codegen/llvm/module.an:430-485` | 当前模型存储以地址索引完整 `Cell`，没有按字节值存储、字段散写合并或编码/解码关系；因此无法区分“先分散字段写再读整指针”与“部分覆盖旧指针”的相同存储轨迹，也无法证明字节拆解/重组或真实机器编码往返。若这些性质需要形式化，需要新的字节级存储或按字节合并模型（C2），并先给出缺失结论与抽象无法区分的执行 | 对齐、重叠联合/niche/动态布局、真实 word 编码单射、原生 LLVM 逐字节效果、外部 FFI 与整程序投影仍是未决或外部保证；重叠搬移保留读前值的模型结论不推出原生 `memcpy` 重叠调用合法 |

### 11.5 剩余假设、未覆盖与交接

- **模型内已证**：完整半开区间交叠分类与更新/清理保留条件；可达与目录初态的
  `StorageWellFormed`；带 `ReadKind` 的读取匹配、拒绝、终止无效果与四种形态同种回读；
  `RevTrace` 成功读的实际写入分解、完整值/宽度/种类、无破坏后缀、反向恢复、无写/部分写/
  错种写拒绝、最近同值重写、分配清理旧地址与“完整写入→读取→内部 1 字节写→旧读拒绝→整写重建”合法见证；指针载荷根/同源/同凭据/范围
  包含、容器 owner 独立、覆盖不撤销已有副本与已撤销 token 不复活；字段/数组槽包含与分离、
  填充不作为来源、声明/容量/轮次/计数不建立本轮来源、未选中分支不成为当前来源；快照式整体
  复制的构造、目标对应、重复源位置、外部不交、零长度、失败前缀与重叠搬移读前值保持。
- **仍由外部保证**：真实 LLVM/ABI 字段与枚举布局、对齐、`Trunc` 调用点前提、
  `enum_copy_at`/`fill`/`array_repeat`/`MemCopy` 的逐字节效果、`@assume_init` 与 `@memcpy`
  调用方责任、分配器/运行时锁表实现、真实 `Token` word 编码单射、FFI/raw、原生测试与
  整程序投影；`ReadKind` 仅存在于证明层，原生没有新增种类运行时检查。ZST、零步长切片、
  TraitObject、C 指针与 raw 模式不借普通 fat 指针结论（`Stride.positive` 仅建模正步长；
  trait object 与 C 指针的布局和检查不在本模型内）。
- **C2 判断**：当前抽象不能区分分散字段写合并、字节拆解再组装、编码往返或逐字节搬移中间态；
  若需要证明这些性质，先提供抽象无法区分的执行与所缺结论，再决定是否启动字节级模型 C2。
  本模块不把 `FragmentContract` 扩展到未展开调用，也不把“可表示偏移”当作“可访问”。
- **交接**：D 接收受限原语与逐字节实现义务；E 接收包装、回调与初始化/发布条件；F 接收整程序
  源码到 `State`/`Step` 的投影；§10 的 `Provenance.Closure` 继续负责来源链与可信片段输出，
  §11 只补完整区间、读取表示、布局/初始化与整体复制的缺失区间和快照条件。

## 12. 受限原语契约（Restricted）

[Restricted/](YianSafety/Restricted/) 给出 30 个前端内建的准入、运行时保护、调用者义务和可信边界；全部声明为 `private`，按定义模块 `import all` 组合，无新的公开接口。入口 [YianSafety.lean](YianSafety.lean) 仅导入 `YianSafety.Restricted.Contracts`，普通导入不暴露这些私有定理。受限契约不并入 5 模块 `memory_safety`，也不证明原生实现、外部 C 执行或完整程序模拟。

### 12.1 共享坐标与模块分工

- `Core.View.View.pointer` 携带对象内 `dataAt`：

```lean
| pointer (origin : Origin) (token : Token) (dataAt offset extent : Nat)
    (fields : fullPointerFieldsFit32 offset extent)
    (authorized : Within { start := dataAt, extent := extent } origin.userRange)
```

  `View.bytes` 为 `{start := dataAt, extent := extent}`；实际地址为 `origin.base + dataAt + offset`；`View.rootOffset` 为 `dataAt + offset`；`View.accessOK` 的 `accessOffset` 与存储位置/字段偏移使用对象坐标，pointer 分支的 `inBounds` 基址为 `origin.base + dataAt`。`moveResult` 以 `origin.base + dataAt` 为基址并保留 `dataAt`，`next` 为局部偏移；`initialView` 以 `dataAt=0` 构造；`fullPointerToSlice`/`fullPointerToReference` 以 `dataAt+offset` 为结果起点，`fullPointer_slice_within`/`pointer_reference_within` 按 `dataAt` 平移。`Provenance.Closure.GrantShape.pointer` 使用 `pointer dataAt offset extent`，`toView?` 检查 `fullPointerFieldsFit32`、`Within {start:=dataAt,extent:=extent}`、`addressFits64 (origin.base + dataAt + offset)` 与 `addressSpanFits64 origin.base dataAt extent`。
- [Address.lean](YianSafety/Restricted/Address.lean) 提供 `View.absAddress`、`memCopyRange` 与 `memCopyRange_disjoint_of_within_disjoint`；Copy、Allocation 和 Boundary 共用这一定义，共用绝对地址计算。
- [SliceContracts.lean](YianSafety/Stdlib/SliceContracts.lean) 为 `module` 并 `public import YianSafety.Core.Safety` 保留转发；`sliceGetPtr` 返回 Core `View.pointer`，`dataAt=start`、`offset=0`、`extent=length*stride`。`sliceFromPartsShapeSkipByteExtent` 在原始长度/算术检查上证明失败；`parent_bound_check_must_remain` 保留任意 `Stride` 下 `.parentExtent` 与 `.pointerSpan` 的拒绝类别差异。库局部 `pointerAdd` 保持结果仍在 extent 内的前提；Core `moveResult` 保留暂时越界后再退回的通用语义。
- Restricted 的职责划分为：`Views`（视图构造、重解释与占位）；`Copy.Layout`（固定布局资格、收集与覆盖）→ `Copy.Transfer`（清除、恢复、外部/空洞保持）→ `Copy`（初始化、守卫与执行）；`Allocation.Heap`（池事实、分配事件与 `allocRun`）→ `Allocation.Realloc`（根/头检查、复制长度与执行顺序）→ `Allocation`（撤销、主成功契约与规则）；`Witness.Copy`（复制、错类及区间见证）→ `Witness.Allocation`（分配与重分配见证）；`Boundary`（参数、FFI 与终止边界）；`Contracts`（30 项规则索引与见证入口）。普通导入路径与服务职责保持不变。

### 12.2 分族契约、输入与结论

| 族/模块 | 主要操作与函数 | 输入、检查与结论（含成功/失败） | 剩余假设与未覆盖 |
| --- | --- | --- | --- |
| Views（`Restricted.Views`） | `sliceFromParts`、`strFromParts`、`sliceGetRange` 共享 `SliceContracts` 的 `sliceGetPtr`/`pointerAdd`/`sliceRangeShape`/`builtinSliceRange`；`bitCastPointerIdentity`、`bitCastReferenceToPointer`、`arrayPointerDecay`；`literalEmptyPlaceholder`、`danglingPlaceholder`/`danglingOutcome` | FromParts 先检 `length ≤ FAT_MAX_EXTENT_BYTES/stride`（乘积可表示），再检 `offset + length*stride ≤ extent` 与 `addressSpanFits64 origin.base (dataAt+offset) (length*stride)`；成功 slice 起点 `dataAt+offset`、保留 origin/token、带 `Within` 授权，零长度仍需 `offset≤extent`（越末尾失败）。`strFromParts` 用字节步长 `byteStride`，字符编码有效性不在操作内。`SliceRange` 验 `lo≤hi≤length`、`hi` 乘积/地址端点并保留来源子范围；`SliceGetPtr` 验总长可表示并返回 `dataAt=start,offset=0,extent=length*stride`；`SliceGetLen` 只取 length。`internal_child_pipeline`/`tail_empty_range_pipeline` 组合子切片→取指针→移动/转引用/读写/释放及撤销后拒绝；`step_ok_then_fromParts_fails` 覆盖步进成功但构造失败。BitCast 仅 pointer/reference→pointer：未衰减完整指针全字段恒等（含越界 offset，后续访问另验宽度）；数组衰减先检 `arrayBytes` 可表示、整个源数组 `inBounds` 与 live，再以当前地址 `dataAt+offset` 为基址、局部 0、源跨度建指针；单元素源放不下整数组由 `arrayPointerDecay_rejects_insufficient_span` 拒绝；引用转指针由有效引用范围推导且不添指针专属检查；零大小目标/空数组源/非空 ZST panic 分支分别由 `bitCast_zero_branch_*`/`literalEmptyPlaceholder_*` 表达。Dangling 用对齐值+`ENV_WORD`+零范围建 `Placeholder`；不能访问正长度、无 View/堆/静态凭据、不可释放；空 ZST 无载荷 | 原生类型布局/ABI 步长、元素编码、地址实际映射与字符串 UTF-8 检查由前端/实现保证；raw 模式与 TraitObject 不在模型内；Dangling 的占位不是 Core 分配对象，不登记历史对象也不能伪造静态授权；`arrayPointerDecay` 的 heap/token liveness 使用 Core `live` 抽象 |
| Copy（`Copy.Layout`/`Copy.Transfer`/`Copy`；见证在 `Witness.Copy`） | `undefValue`、`assumeInit`、`slot_lifecycle_readability`、`write_slot_readable`、`MemCopyPlan`/`memCopyRun`/`MemCopyResult`、`memCopyRange`/`memCopyRange_disjoint_of_within_disjoint`、`QualifiedField`/`StoredSourceCell`/`CopyLayoutEvidence`/`EvidenceComponentFacts`/`collectCopyComponents`、`memCopyApply`/`clearedCopyBase`、`memCopyRun_copied_qualified_bijection`、`memCopy_nonempty_layout_witness`/`memCopy_incompatible_layout_witness` | `Undef` 无值/不可读/无凭据；`AssumeInit` 返回原操作数且不写存储；`slot_lifecycle_readability` 覆盖未写/声明/本轮写入/新轮次可读性。MemCopy 零字节与 ZST 跳过无访问/无写入；非空 `memCopyChecks` 单一定义依次查目标 live、源 live、目标 span、源 span，失败 `.stopped` 无写入；`memCopyRun` 只接受 `MemCopyPlan`（`skipped` 或绑定旧/新绝对地址、字节数和 `CopyLayoutEvidence` 的 `withLayout ev`），成功直接以 `ev.components` 调实际 `memCopyApply`，无独立 components 参数。`StoredSourceCell` 只描述源存储单元与源区间；`CopyLayoutEvidence.sourceCellCoverage` 要求每个存储源单元由某条布局 entry 的源投影覆盖（不要求目标兼容），因此空清单不能跳过源单元，同时目标字段不兼容时证据仍合法。`QualifiedField layout ...` 将合格字段绑定到固定布局 `ev.entries`：字段来自该布局的一对投影且 `Ready`、stride 匹配、完整包含于两区间且相对起点一致；`EvidenceComponentFacts` 一次给出分量、entry 与区间事实，`evidence_components_complete_bijection` 证明在该固定布局下 `c ∈ ev.components ↔ QualifiedField ev.entries ... c`，`evidence_components_unique_source` 给源单元唯一；`memCopyApply_qualified_field`/`memCopyRun_copied_qualified_bijection` 绑定实际恢复类型化单元；目标不兼容时该固定布局下无合格字段，`ev.components=[]`、复制仍执行且目标无合法类型化单元（`memCopy_incompatible_layout_witness` 给出实际条目 `entry ∈ ev.entries`，其 `source.address = src.absAddress`、`target.address = dest.absAddress`，`source`/`target` 的 `byteCount` 均为 24；`entry.source.expected = .pointer`、`entry.target.expected = .slice entry.source.stride`，源单元存储、指针值、正宽、对齐与对象归属均绑定该条目）。`memCopy_nonempty_layout_witness` 在同一对象内两个不相交区间 `[base,base+1)`→`[base+1,base+2)` 经实际 `memCopyRun` 完成非空复制。`Copy.Transfer` 由 `Representation.Integrity` 的 `applyCopyComponents_*`/`CopyPlanLegal` 推导清除后恢复、外部单元、空洞、跨界旧单元与载荷保持，`applyCopyComponents_frame` 一次归纳同时保持锁表与值列表，`memCopyApply_objects` 复用 `applyCopyComponents_objects` 的对象保持；`memCopyRange_disjoint_of_within_disjoint` 将两个包含于互不相交区域的复制区间连接为不相交结论 | 布局证据由调用者/类型布局提供且源覆盖不能空清单；合格性与恢复分量只在该固定布局下双向对应，不同布局可对同一地址给出不同判断；目标不兼容字段不恢复类型化目标单元；抽象清除只删除类型化单元证据，不等于机器清零；不证明字节级拼接或逐字节中间态；ZST 与 raw 跳过不建立完整值；MemCopy 重叠后果由调用者/C 契约承担 |
| Allocation（`Allocation.Heap`/`Allocation.Realloc`/`Allocation`；见证在 `Witness.Allocation`） | `PoolBlock`/`PoolBlockFacts`、`blockOrigin`/`blockHeapView`、`AllocResult`/`allocRun`/`AllocPublishedContract`、`PoolMeta`/`headerWrite`、`reallocRootCheck`/`reallocPrecheck`/`reallocRecheck`/`ReallocCopyPlan`/`reallocRun`、`reallocCopyBytes`、`addressRange_disjoint_of_fresh`/`realloc_copy_ranges_disjoint`、复制与撤销组合 | Alloc 以 `count*stride.bytes ≤ FAT_HEAP_MAX_BYTES` 为大小检查；ZST 无分配；零请求逻辑 extent=0、物理容量至少 1。`PoolBlockFacts` 给容量、物理至少 1、对齐、对活动对象新鲜区间；`allocRun` 依次检查大小→池块→容量/元数据→锁发放（issue）→写头部，成功事件严格为 `sizeChecked→poolAcquired→lockIssued→headerWritten→rootPublished`，与 `allocation.an:65-69` 一致（`allocRun_published_event_order` 固定顺序）；`allocRun_published_contract` 统一给出核心 Step、事件顺序与新视图字段，`AllocRule` 直接复用该命题；失败返回各阶段 `stopped` 与已完成前缀；`allocRun_published_core_step`/`allocRun_published_inv`/`allocRun_no_old_cell_inherited`/`allocRun_other_objects_preserved`/`allocRun_fresh_identity`/`allocRun_new_credential_live`/`allocRun_zero_request` 给成功后果。Realloc 为单一 `reallocRun`：先 `reallocPrecheck`（`reallocRootCheck` 根事实+活堆凭据，再 `headers anchor = some recorded` 且 `view.bytes.extent ≤ recorded`）；旧对象仍活时以实际 `allocRun` 产生后态与 `newView`；复制长度 `reallocCopyBytes old new = min old new`，调用 `memCopyApply`（布局证据由 `copyPlan post newView` 绑定计算所得后态和新视图）；`reallocRecheck` 按实际根检查复检旧/新根与凭据，`release` 实际释放旧堆锁并由 `releaseState` 计算后态，再记录池归还并发布新指针；不存在接受外部状态或仅追加事件的阶段函数。`reallocRun_published_contract` 分别使用分配所得锁表 `heapAfterAlloc` 与释放所得 `heapAfterRelease`（释放前提 `release copiedState.locks.heap oldToken = some heapAfterRelease`；分配阶段与释放阶段分别给出独立锁表结果），给出完整成功契约（精确事件序、后态=`releaseState (memCopyApply ...) oldView heapAfterRelease`、`Inv`/`StorageWellFormed`、Core `Step.release`、旧/新凭据、旧别名及旧自指针读写/释放拒绝、复制单元结果）；`addressRange_disjoint_of_fresh` 从 `PoolBlockFacts` 对活动对象的 freshness 推出旧对象范围与新 payload 区间不交，`realloc_copy_ranges_disjoint` 结合旧对象仍活动、旧/新视图范围与 min 复制长度推出 `ByteRange.disjoint (memCopyRange oldView copyBytes) (memCopyRange newView copyBytes)` 并纳入成功契约与 `realloc_success_path_witness`；`reallocRecheck_after_copy` 以 `ReallocRecheckFacts` 同时返回复检成功、旧/新根、复制前后旧/新凭据存活、分配/复制不变量与锁槽差异，`reallocRun_published_contract` 直接复用这些字段而不重推；`realloc_success_path_witness` 复用 `copy_witness_setup` 与 `singleton_evidence`，由可达快照经真实分配、单单元复制、真实释放/发布调用该契约一次并直接使用其发布、活性与目标单元结果，给出非空成功路径（最小事件序、`Inv`/`StorageWellFormed`、旧凭据失效、新凭据存活、目标单元内容、复制区间不重叠）；`reallocRun_root_rejected`/`header_rejected`/`allocation_stopped`/`copy_rejected`/`recheck_rejected`/`lock_release_failed` 给实际失败前缀；`realloc_lock_failure_no_publish` 关联实际 `reallocRun` 路径且不发布不回滚；`realloc_zero_sized_no_allocation` 覆盖 ZST。`realloc_copy_*`/`realloc_growth_tail_uninitialized`/`realloc_zero_extent_identity` 保留 min 复制后果；`alloc_*_failure_exists`/`realloc_root_failure_exists`/`realloc_header_failure_exists` 给失败分支可达见证 | 池/锁/头部元数据与对齐、地址区间和实际分配器行为是外部事实，由分配器/运行时提供；外部状态以事件前缀与条件表示，不回滚；锁释放失败不发布；模型不证明真实 allocator `memcpy`/容量实现；ZST 分支单列无分配；模型不声称原生 C 分配失败可回滚 |
| Boundary（`Restricted.Boundary`） | `ArgEnvironment`、`argBytesRun`；`FfiViewCheck`/`FfiHeapRangeOK`/`ffiAddrRun`/`ffiPartsRun`/`FfiTransition`；`Termination`/`panicRun`/`runtimeFailRun`/`knownRuntimeCodes` | ArgBytes 依次验 `index<argc`→读槽→非空→`strlen`/`ENV_WORD`：`argBytes_oob_stops_before_slot` 证明越界不读槽（空事件），`argBytes_null_slot_stops_before_strlen` 证明空槽不调用 `strlen`，`argBytes_success_checks` 给出来源/长度/事件顺序，`argBytes_environment_range` 证明成功范围 `[data,len)` 不含终止符位置并受 64 位地址约束，后续 `argBytes_subsequent_pointer_width_guard` 保留宽度检查。FfiAddr 指针检查 live+span（引用仅 live），`ffiAddr_*` 导出地址；FfiParts 检查 live/span/非空/地址跨度/条件堆范围，`ffiParts_success_conditions`/`_page_checks_complete`/`_requires_live`/`_span_fails`/`_null_fails` 对齐 `check_view`；成功只导出 `(address,length)`，拒绝不导出；`FfiExport`/`FfiResult` 只有外部值与拒绝构造子，`FfiTransition` 将 FfiAddr/FfiParts 及 FfiNull/FfiPtrCast 的实际操作与输入/输出 `State` 关联，`ffi_transition_preserves_state` 从转移证明语言状态不变。RuntimeFail 仅接受 `knownRuntimeCodes`（S001–S007/R001–R003），未知字面量静态拒绝；Panic 先由 `FfiViewCheck` 检查消息再输出；`panic_invalid_message_stops_before_output`/`panic_valid_message_terminates`/`runtimeFail_accepted_terminates`/`termination_shared_contract` 证明守卫失败/panic/显式失败无普通返回、无后继状态/效果、保留 prior 前缀并允许 panic/错误诊断输出 | ArgBytes 环境保证 argc/argv 表有效、槽可读、NUL 终止、地址范围与期间稳定（运行时/OS/入口提供）；FFI 检查来源为 `checks.an` `SafetyCheck.View`/`push_access` 与 `safety.an` `check_view`/`check_pointer_span`，外部读写、回调、返回值有效性和消息内容由 C/FFI 边界契约负责；`FfiAddr`/`FfiParts` 只导出外部数据，不回流语言凭据；RuntimeFail 字面量限制与 Panic 模板检查为静态/前端责任；原生 `__yian_runtime_fail`/`__yian_panic` 的 `_exit(1)` 与 `noreturn` 由 runtime.c/yian_rt.h 保证，Lean 仅模拟无返回；diag 文本/首错码表在源码 |
| Contracts（`Restricted.Contracts`） | 接收 `Authority.Permission` 的原 `BuiltinKind`、`builtin_partition`、`accepted_authorized`；`kindRule`、`kind_rule_total`、`contracts_exhaustive`、`ordinary_non_panic_classification_only`、`panic_termination_rule`、`restricted_admitted_authorized`、`ffi_admitted_authorized`、各 `*Rule`/`*_rule`（定义在所属执行模块），并直接导入 `Witness.Copy`/`Witness.Allocation` 使见证进入入口构建闭包 | `builtin_partition_counts`/`builtin_classification` 复用原 10+4+16=30 分组与互斥；`restricted_admitted_authorized`/`ffi_admitted_authorized` 由 `accepted_authorized` 推出受限/FFI 准入；`kind_rule_total` 对原 30 个构造子逐项给出具体规则（普通 9 项走分类路由，Panic→`PanicRule`，16 受限与 4 FFI 指向各操作规则），`AllocRule`/`ReallocRule` 使用共享 `AllocPublishedContract`/`ReallocPublishedOutcome`/`ReallocLockFailureOutcome`；`contracts_exhaustive` 组合准入互斥分区与规则 | 分类只给准入资格，不推出操作安全；E 负责库包装/内部调用行为；F 负责程序到 `State`/`Step` 的投影；原生实现与外部执行不在模型内 |

### 12.3 30 个内建逐项契约表

准入分组来自 `Authority.Permission.builtin_partition`（普通 10、FFI 4、受限 16）；表中“读写区间/凭据”仅列本操作直接触及的区间/凭据，未列磁盘/外部 C 内存由边界责任方保证。

| 名称（`BuiltinKind`） | 源码路径与符号（起点） | 准入 | 输入 | 检查与顺序 | 读写区间/凭据 | 成功与失败前缀 | 额外义务与保证方 | 定理与未覆盖 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `SizeOf` | `atoms.an:34,80,115`；`analysis/lowering/builtins.an:20,58,158,183`；`codegen/lowering/expression.an:394` | 普通 | 类型或值形式一参 | 静态计算；无运行时检查 | 无存储读写/无凭据 | 成功返回静态 `u64`；无运行时失败前缀 | 布局/ABI 大小由前端类型/实现保证 | `ordinary_non_panic_classification_only`；未证明类型布局/ABI 数值 |
| `AlignOf` | `atoms.an:35,81,116`；`builtins.an:20,184`；`expression.an:401` | 普通 | 类型一参 | 静态计算 | 无 | 同 SizeOf | 对齐值由前端/ABI 保证 | 同上；未证明真实对齐 |
| `Implements` | `atoms.an:36,82,117`；`builtins.an:20,89`；`expression.an:425` | 普通 | 类型+ trait 两类型参 | 前端解析时判定并折叠为 Bool；无运行时检查 | 无 | 成功编译期布尔；无运行时前缀 | trait 求解/impl 选择由前端保证 | 分类路由；未证明 trait 求解正确性 |
| `Append` | `atoms.an:59`；`builtins.an:28,108,322`；`analysis/lowering/format.an:695-723,796-820,864` | 普通 | 目标 St/String + 模板参数 | 前端展开格式化模板；内部调用/写入分别受检；库行为交 E | 内部调用 `write`/构造切片等按各自目标区间/凭据；自身不新增检查 | 成功返回 `()`；失败内部传播 panic/首错 | 目标可写与格式化行为由 E/库契约；模板求值顺序由前端保证 | 分类路由（转交项）；未建模格式化库实现 |
| `Write` | 同上 `format.an` `Write` 分支；`docs/grammar/14.standard_library.md:325-335` | 普通 | Writer 目标+模板 | 同 Append；返回 Result 错误路径 | 同 Append（内部写入） | 成功 Result；失败错误值/panic | 流实现/错误语义交 E | 分类路由；未建模 Writer trait 实现 |
| `Print` | `format.an` Print 分支 / `print_entry` | 普通 | 模板一参 | 模板展开到 stdout；内部写入受检 | stdout 外部输出非 Core 存储 | 成功 `()`；失败 panic | 外设/格式化库由 E | 分类路由；外部 IO 未建模 |
| `Println` | 同上 Println 分支 | 普通 | 模板一参 | 同 Print 加换行字面量 | 同上 | 同上 | 同上 | 同上 |
| `Eprint` | 同上 Eprint 分支 | 普通 | 模板一参 | 模板展开到 stderr | stderr 外部输出 | 同上 | 同上 | 同上 |
| `Eprintln` | 同上 Eprintln 分支 | 普通 | 模板一参 | 同 Eprint 加换行 | 同上 | 同上 | 同上 | 同上 |
| `Panic` | `atoms.an:42`；`analysis/lowering/format.an:250-255,609,796-820,898-933`；`cfg/passes/checks.an:100`；`llvm/builtins.an:62-67`；`runtime.c:43-48`；`yian_rt.h:106-107` | 普通 | 消息值/模板一参 | 先检查消息 msg view（`SafetyCheck.View`=`check_view`：live/span/nonnull/address/heap 条件），再外部输出 panic 文本并退出；消息模板按格式规则求值 | 只读消息 view 范围（其 token 凭据需 live）；不写 Core 存储 | 有效消息：输出 `yian: panic: <message>`+exit 1 终止；无效消息：守卫失败在 panic 输出前停止，保留 prior，无返回/后继 | 消息内容/模板求值与外部输出由前端/运行时；`_exit(1)`/`noreturn` 由运行时约定；先前效果保留不撤销 | `panic_rule`/`panic_termination_rule`/`panic_invalid_message_stops_before_output`/`panic_valid_message_terminates`/`termination_shared_contract`；未证明 C 输出系统调用成功 |
| `Undef` | `atoms.an:37`；`builtins.an:21,186`；`expression.an:408`；`docs/grammar/08.expressions.md:274` | 受限 | 类型一参 | 无运行时检查；产生 undef 值 | 无存储读写/无凭据 | 不提供可读值/凭据 | 后续读取未初始化值属调用者违约，原生不保证报错 | `undef_no_value`/`undef_not_readable`/`undef_no_credential`/`undef_rule`；未建模字节级未初始化 |
| `Dangling` | `atoms.an:38`；`builtins.an:21,187`；`llvm/builtins.an:189-196`；`docs/security.md:227` | 受限 | 类型一参 | 无运行时检查；ZST→空载荷；非 ZST→对齐值+`ENV_WORD`+offset=0/extent=0 独立 `Placeholder` 结构 | 无存储读写；`Placeholder` 非 `View` 构造子、无 Token/对象字段，`ENV_WORD` 非堆/静态语言凭据；`DanglingOutcome` 只有零大小或占位构造子 | 成功仅占位；无失败前缀 | 对齐值来自类型 ABI；未注册对象不产生堆分配/静态授权/可读来源 | `dangling_rule`/`placeholder_zero_range`/`dangling_placeholder_no_positive_access`/`literal_placeholder_no_positive_access`/`danglingPlaceholder_aligned`/`danglingPlaceholder_fields`/`literalEmptyPlaceholder_fields`/`view_forms`/`dangling_outcome_cases`；不能访问正长度或作为 View 释放；未证明真实 word 编码 |
| `BitCast` | `atoms.an:39`；`builtins.an:22,198-211`；`expression.an:141-144,411-414`；`cfg/passes/activation.an:245-260`；`llvm/pointer/representation.an:120-220`；`docs/security.md:262` | 受限 | 指针或引用源+目标指针类型 | 按 representation.an 分支：目标 ZST→null；源 ZST 空数组→literal 占位，非空→panic；完整指针非数组→原值全字段恒等；数组衰减→先 ByteExtent `R001` 检整个源数组 ABI 大小、CastAccess `S002`（live+整段 span），再以当前地址/局部 0/源跨度建指针；引用→指针仅 ByteExtent 检查并由引用范围推导 | 数组衰减读整个源数组区间（含源凭据 live）；引用转指针不读字节；结果保留 origin/token/dataAt 或构建新 dataAt | 成功视图/占位；失败守卫 S002/R001 或不可达 panic 分支无结果 | 元素布局/ABI 大小、目标宽度后续访问检查由前端/实现；零大小/空数组字面量分支单独处理 | `bit_cast_rule`/`bitCastPointerIdentity_*`/`bitCastReferenceToPointer_*`/`arrayPointerDecay_*`/`arrayDecay_one_element_source_rejects`/`bitCast_zero_branch_*`；未证明数组 ABI 大小/真实 LLVM 转换 |
| `Alloc` | `atoms.an:40`；`builtins.an:22,188-191`；`cfg/passes/activation.an:268-278`；`llvm/pointer/allocation.an:53-71`；`runtime/src/alloc.c:342-354`；`docs/security.md:157` | 受限 | 元素类型+count | ZST→无分配；否则 `AllocationSize` 检查 `count≤FAT_HEAP_MAX_BYTES/size`（R001），池分配取块，锁/锚取得，写头部逻辑长度，发布根；失败不回滚池前缀 | 清理新对象请求区间 `[origin.base, origin.base+requested)`；新锁凭据；零请求逻辑范围 0、物理至少 1 | 成功发布新对象/新视图；`AllocRun` 失败按 `.size`/`.pool`/`.metadata`/`.lock` 保留已完成前缀，无发布 | 外部池容量/新鲜区间/对齐/元数据与地址事实由 allocator/运行时；令牌/槽不复用由核心锁模型；alloc_fail 不返回 | `alloc_rule`/`AllocPublishedContract`/`allocRun_*`/`blockFacts_freshOrigin`/`allocRun_published_core_step`/`allocRun_no_old_cell_inherited`/`allocRun_fresh_identity`/`allocRun_new_credential_live`/`allocRun_zero_request`；未证明 malloc/slab/large 实现与 OOM 前缀系统状态 |
| `Realloc` | `atoms.an:41`；`builtins.an:22,192-197`；`activation.an:268-278`；`llvm/pointer/allocation.an:73-137`；`runtime/src/alloc.c:342-376`；`docs/security.md:227` | 受限 | 元素类型+旧指针+count | 统一 `reallocRun`：先 `reallocPrecheck`（活堆根/锚/本地 offset=0/rootOffset=0、活堆凭据，读头部 `recorded` 并验旧视图 extent≤recorded）；实际 `allocRun` 分配新块；以 `min(旧视图 extent, 新 extent)` 对计算所得后态/新视图调用 `memCopyApply`（布局证据绑定实际区间）；`reallocRecheck` 复检旧/新根及凭据；实际 `release` 撤销旧锁并由 `releaseState` 计算后态；记录归还池并发布新指针；锁释放失败不发布 | 复制读旧视图区间 `[旧起点, +min)` 写新目标区间 `[新起点,+min)`；`realloc_copy_ranges_disjoint` 从池对旧活动对象的 freshness、旧/新范围及 min 边界推出两复制区间不重叠；布局证据覆盖全部源单元，不兼容目标不恢复类型化单元；撤销旧堆凭据并移除活动对象；扩尾不初始化、缩尾截断；载荷中旧自指针不改指 | 成功由 `reallocRun_published_contract` 给精确事件序、后态、`Inv`/`StorageWellFormed`、Core `Step.release`、旧/新凭据、复制区间不重叠、旧别名与自指针失效；`realloc_success_path_witness` 给出可达非空完整成功路径覆盖分配/复制/释放/发布并携带实际复制区间不重叠；根/头失败 `.error`/无分配前缀；分配/复制/复检/锁释放失败按实际路径 `stopped` 保留前缀且不发布/不回滚；ZST 单列无分配 | 外部池/锁/头部元数据一致、地址对齐、池区间分离与 allocator 实现由运行时；旧根/锚/头部前提与复制长度/范围边界由 precheck/视图授权与 min 保证，复制区间分离由池 freshness 推出；真实 `memcpy` 字节效果与 C 内存约束由实现；零大小 ZST 分支单列 | `realloc_rule`/`realloc_precheck_*`/`reallocRecheck_after_copy`/`addressRange_disjoint_of_fresh`/`realloc_copy_ranges_disjoint`/`reallocRun_published_contract`（`heapAfterAlloc`/`heapAfterRelease` 分离）/`realloc_success_path_witness`/`reallocRun_*` 失败前缀/`reallocCopyBytes_*`/`realloc_copy_*`/`realloc_growth_tail_uninitialized`/`realloc_zero_extent_identity`/`realloc_copy_then_release`/`realloc_publish_obtains_release`/`realloc_lock_failure_no_publish`/`realloc_old_alias_invalid`/`realloc_copied_self_pointer_remains_dead`；未证明 allocator 搬移实现/失败回滚 |
| `RuntimeFail` | `atoms.an:43`；`builtins.an:23,212-225`；`llvm/builtins.an:69-84`；`runtime.c:38-41`；`yian_rt.h:104-105` | 受限 | 代码字面量一参 | 仅接受已知字面量集合 S001–S007/R001–R003；编译期检查；运行时调用 `__yian_runtime_fail` 输出诊断并 `_exit(1)` | 不读写 Core 存储/不取得凭据；外部诊断输出允许 | 准入即终止无返回/后继；未知代码静态拒绝无运行时事件 | 字面量限制由前端/权限；运行时 `noreturn`/退出约定由 runtime.c/yian_rt.h；纯错误码/首错诊断表在源码 | `runtime_fail_rule`/`runtimeFail_accepted_terminates`/`runtimeFail_unknown_rejected_statically`/`runtimeFail_has_no_successor`/`termination_shared_contract`；未建模诊断文本/系统调用 |
| `AssumeInit` | `atoms.an:44`；`builtins.an:23,226`；`expression.an:410` | 受限 | 操作数一参 | 无运行时检查；返回原操作数，不写内存/不声明存储来源 | 无存储读写/无新凭据；读取责任仍由后续访问/调用者 | 返回原值；无失败前缀 | 调用者承担未初始化假设；不能凭此假设原生会报错 | `assume_init_rule`/`assume_init_returns_operand`/`assume_init_slot_no_write`/`assume_init_no_source`/`claim_initialized_no_storage_update`；不建模字节级初始化 |
| `MemCopy` | `atoms.an:45`；`builtins.an:24,227-240`；`cfg/passes/checks.an:101-105`；`cfg/passes/activation.an`（`Copy` check）；`llvm/builtins.an:160-168`；`llvm/pointer/checks.an:31-45`；`docs/security.md:274,361`；`docs/grammar/08.expressions.md:279,296` | 受限 | 目标指针+源指针+count | ZST 端或 count=0→跳过无访问；非空：目标 live→源 live→目标整段 span→源整段 span（`memCopyChecks` 单一定义，失败无写入）；成功必须提供绑定实际源/目标绝对地址和字节数的 `MemCopyPlan.withLayout ev`；绝对地址整段非空重叠属调用者违约，不动态拒绝 | 读源 `[src.abs, +count)`、写目标 `[dst.abs, +count)`；两端凭据均需 live；`StoredSourceCell` 源单元须由布局 entry 源投影覆盖（不要求目标兼容）；`QualifiedField ev.entries ...` 绑定固定布局，`evidence_components_complete_bijection`/`evidence_components_unique_source`/`memCopyRun_copied_qualified_bijection` 证明在该固定布局下实际复制分量与合格字段集合双向对应（`∈ ev.components ↔ QualifiedField ev.entries ...`）；不要求所有字节都是字段 | 成功 `.copied (memCopyApply ...)` 或跳过；失败 `.stopped` 在各守卫/计划阶段无写入；重叠不报告为运行时拒绝；不兼容目标字段仍可执行复制且无类型化目标单元（`memCopy_incompatible_layout_witness` 给出实际条目 `entry ∈ ev.entries`，其 `source.address = src.absAddress`、`target.address = dest.absAddress`，`source`/`target` 的 `byteCount` 均为 24；`entry.source.expected = .pointer`、`entry.target.expected = .slice entry.source.stride`，源单元存储、指针值、正宽、对齐与对象归属均绑定该条目），非空非重叠实际运行见 `memCopy_nonempty_layout_witness` | 布局证据由调用者/类型布局提供且源覆盖不能空清单；合格字段只相对固定 `ev.entries` 布局判断；整段非重叠由调用者保证；C/libc 字节复制与对齐由实现；空洞/跨界/截断/不匹配布局不获读权限；不证明字节拼接 | `mem_copy_rule`/`memCopyRun_*`/`memCopyRun_copied_qualified_bijection`/`memCopy_nonempty_layout_witness`/`memCopy_incompatible_layout_witness`/`overlap_witness_guards_pass_but_ranges_overlap`/`adjacent_same_object_ranges_disjoint`/`component_disjoint_not_whole_span_disjoint`/`QualifiedField`/`StoredSourceCell`/`CopyLayoutEvidence`/`EvidenceComponentFacts`/`evidence_*`/`memCopyApply_*`/`memCopyApply_hole_not_readable`/`memCopyApply_overlapping_cell_removed`；未证明原生逐字节效果与 C 契约 |
| `SliceFromParts` | `atoms.an:46`；`builtins.an:24,242-249`；`llvm/builtins.an:86-102`；`activation.an:279-285`；`docs/security.md:80`；`docs/grammar/08.expressions.md:281` | 受限 | 完整指针+len | 先 ByteExtent `R001`（`length≤FAT_MAX_EXTENT_BYTES/stride`），后 ViewParts `S004`（`offset+len*stride≤extent` 且 `addressSpanFits64 origin.base (dataAt+offset) len*stride`）；零长度也须 `offset≤extent`；地址不回绕单列 | 从指针当前 `dataAt+offset` 开始构造 slice 视图；保留 origin/token 授权；不自动查 live | 成功 `.slice` 起点 `dataAt+offset`、范围授权；失败 `.parentExtent`/`.pointerSpan` 无结果 | 指针来源/范围由调用者 `View.pointer` 授权提供；运行时检查为源码契约；字符串编码另列 | `sliceFromParts_rule`/`sliceFromParts_ok_iff`/`_success_implies`/`_product_overflow_fails`/`_zero_length_past_end_fails`/`strFromParts_rule`；未建模 raw/ZST/编码 |
| `SliceRange` | `atoms.an:48`；`builtins.an:24,250-259`；`llvm/builtins.an:103-136`；`activation.an:286`；`docs/grammar/08.expressions.md:280` | 受限 | slice+`Range<u64>` | 先 `S001` 验 `lo≤hi≤length`；再 `hi` 乘积 64 位上界与 `origin.base+start+hi*stride` 端点不回绕；保留来源/锁字，不查 live | 只读父 slice 范围校验，产生子 slice 视图 `[start+lo*stride, + (hi-lo)*stride)`；无新凭据 | 成功形状 `start+lo*stride,length=hi-lo`；失败 `.bounds`/`.addressSpan`（`S001`） | 父 slice 授权由调用者/slice 构造提供；内建本身不查 live；编译器生成路径不要求源 AST 受限位 | `slice_range_rule`/`sliceRange_checks`/`sliceRange_preserves_token_range`/`builtinSliceRange_iff_subSlice`/`derived_slice_*`；未证明 lowering 全部分派与 raw |
| `SliceGetPtr` | `atoms.an:49`；`builtins.an:25,260-263`；`llvm/builtins.an:137-150`；`activation.an:287-293`；`lib/src/core/slice.an:16-25` | 受限 | slice 一参 | 非 fat/非 ZST 时 ByteExtent `R001` 检 `length*stride` 可表示（`length≤max/stride`）；不查 live/地址回绕 | 读取 slice 长度/来源，返回完整指针 `dataAt=start,offset=0,extent=length*stride`；不读存储 | 成功 `.pointer` 上述字段并保留 origin/token；失败 `.parentExtent` | slice 授权由前置构造提供；后续指针访问仍需宽度/live/span 检查 | `slice_get_ptr_rule`/`sliceGetPtr_preserves_source_and_extent`/`sliceGetPtr_parentExtent_rejected`/`sliceGetPtr_succeeds`；未证明 raw/ZST/具体 lowering |
| `SliceGetLen` | `atoms.an:50`；`builtins.an:25,264-270`；`llvm/builtins.an:151` | 受限 | slice 一参 | 只读取视图长度字段；无运行时检查 | 无存储读写/无凭据；不查 live | 成功返回 length；无失败前缀 | 视图由前置合法构造提供 | `slice_get_len_rule`/`sliceGetLen_returns_length`；未证明 `str` 编码路径 |
| `StrFromParts` | `atoms.an:51`；`builtins.an:26,271-275`；`llvm/builtins.an:86-102`；`activation.an:279-285`；`lib/src/core/str.an:10-24` | 受限 | 字节指针+len | 同 SliceFromParts，步长为字节 `byteStride.bytes=1`；`R001` 后 `S004`；零长度需 `offset≤extent`；UTF-8 编码有效性不在内建 | 构造 str 字节视图起点 `dataAt+offset`；保留 token；不写存储 | 成功字节视图；失败 `.parentExtent`/`.pointerSpan` | 编码/UTF-8 有效性由 `from_slice`/调用者单独负责（`str.an`, E） | `str_from_parts_rule`/`strFromParts_is_sliceFromParts_bytes`/`strFromParts_zero_length_past_end_fails`；未证明 UTF-8 编码 |
| `StrGetPtr` | `atoms.an:52`；`builtins.an:26,276-279`；`llvm/builtins.an:137-150` | 受限 | str 视图一参 | 同 SliceGetPtr（字节步长）；`R001` 宽度检查；不查 live/地址回绕 | 返回 str 字节指针 `dataAt=start,offset=0,extent=byte_length` | 同 SliceGetPtr；失败 `.parentExtent` | 视图来源由前置 str 构造/调用方；宽度后续检查 | 映射至 `SliceGetPtrRule`/`slice_get_ptr_rule`；未证明 UTF-8 |
| `StrGetLen` | `atoms.an:53`；`builtins.an:26,280-283`；`llvm/builtins.an:151` | 受限 | str 一参 | 只读字节长度字段；无检查 | 无存储读写/无凭据 | 返回字节长度；无失败 | 视图合法构造由前置 | 映射至 `SliceGetLenRule`/`slice_get_len_rule` |
| `ArgBytes` | `atoms.an:54`；`builtins.an:27,284-287`；`activation.an:295-297`；`llvm/builtins.an:170-188`；`runtime.c:10-12,51-64`；`docs/grammar/08.expressions.md:287` | 受限 | index u64 一参 | 严格顺序：ArgumentIndex `S001` 验 `index<argc`（不读槽）→读 argv 槽→ArgumentData `S002` 验非空（空槽不调用 strlen）→`strlen`→以 `ENV_WORD` 建字节视图 | 读 argv 表槽（外部表）与字符串字节 `[data,data+len)`；视图 word=`ENV_WORD`；无 Core 存储/对象写入 | 成功返回 `(data,ENV_WORD,len)` 视图，范围不含终止符；越界 `.index` 空事件；空槽 `.data` 停止无 strlen | 环境保证 argc/argv 表、槽可读、NUL 终止、期间有效与地址范围（OS/入口/运行时）；后续 GetPtr 仍验宽度；字符编码不属于 ArgBytes | `arg_bytes_rule`/`argBytes_oob_stops_before_slot`/`argBytes_null_slot_stops_before_strlen`/`argBytes_success_checks`/`argBytes_environment_range`/`argBytes_subsequent_pointer_width_guard`；未证明 OS argv/字符串内容 |
| `FfiAddr` | `atoms.an:55`；`builtins.an:28,288-296`；`cfg/passes/checks.an:99`；`llvm/builtins.an:152`；`llvm/pointer/checks.an:20-30`；`docs/grammar/17.ffi.md:56` | FFI | pointer/reference 一参+元素 C ABI 类型 | 类型检查 `c_element`；`push_access`：live（`S002`/`S003`）+ 若 Pointer 则 AccessBounds 完整元素 span；Reference 仅 live；不检查外部解引用 | 读视图凭据/访问区间（需要 live），导出地址；不新增语言凭据 | 成功仅导出地址；拒绝 `.type`/`.live`/`.span` 不导出 | 外部 C 指针可解引用性、读写、回调与返回值由 C/FFI 边界；视图来源/访问由语言侧前置 | `FfiRule`/`ffi_rule`/`ffiAddr_pointer_requires_live`/`ffiAddr_reference_requires_live`/`ffiAddr_pointer_requires_span`/`ffiAddr_pointer_export`/`ffiAddr_reference_exports_address`/`ffiAddr_rejected_no_export`/`ffiAddr_exported_address`/`FfiTransition`/`ffi_transition_preserves_state` |
| `FfiParts` | `atoms.an:56`；`builtins.an:28,297-309`；`checks.an:100`；`llvm/builtins.an:154-159`；`llvm/pointer/safety.an:184-220`；`docs/grammar/17.ffi.md:57-58,63` | FFI | slice/str 一参+元素 C ABI 类型 | `SafetyCheck.View`=`check_view`：live→length×element ABI span≤`U64_LIMIT-1`→非空（空或 data≠0）→地址 `end≥start`/跨度→heap token 非空时按 header extent 校验 start 范围与剩余跨度；不检查外部解引用 | 读 slice 元数据与 heap 范围条件（凭据需 live）；导出 `(address,length)`；`FfiTransition` 关联输入输出语言状态且保持不变 | 成功仅导出地址+长度；失败 `.live`/`.span`/`.nonNull`/`.address`/`.heapRange`/`.type` 不导出 | 外部 slice/str 视图来源与元素布局由调用侧；外部 C 内存生命周期/有效性与后续 C 使用由 FFI 边界；C 元素可表示性由类型检查 | `FfiRule`/`ffi_rule`/`ffiParts_requires_live`/`ffiParts_span_fails`/`ffiParts_null_fails`/`ffiParts_success_conditions`/`ffiParts_page_checks_complete`/`ffiParts_rejected_no_export`/`FfiTransition`/`ffi_transition_preserves_state` |
| `FfiNull` | `atoms.an:57`；`builtins.an:28,310-313`；`llvm/builtins.an:409`（`self.zero`）；`docs/grammar/17.ffi.md:59` | FFI | 目标 C 元素类型一参 | 静态类型检查 `c_element`（允许 incomplete）；无运行时检查；外部零值由转换关系 `FfiTransition.nullValue` 表达 | 无语言存储读写/无凭据；`FfiExport` 仅含外部地址/长度构造子，`FfiResult` 不含 View/State 载荷 | 成功返回外部零值；状态由转移保持不变；无失败前缀 | C 空指针语义与外部有效性由 FFI/C 使用方法；不建立有效性保证 | `FfiRule`/`ffi_rule`/`FfiTransition.nullValue`/`ffiExport_cases`/`ffiResult_cases`/`ffi_transition_preserves_state`；未建模真实 C ABI null 编码 |
| `FfiPtrCast` | `atoms.an:58`；`builtins.an:29,314-321`；`llvm/builtins.an:153`；`docs/grammar/17.ffi.md:60` | FFI | 目标 C 元素类型+`cptr` 一参 | 类型检查源/目标 `c_element`；无运行时检查；外部地址转换由转换关系 `FfiTransition.ptrCast` 表达 | 无语言存储读写/无新语言凭据；仅外部表示转换，结果类型只有外部构造子 | 成功导出同一外部地址；状态由转移保持不变；无失败前缀 | 不建立有效性/对齐/来源保证，外部解引用责任归 C/FFI 边界 | `FfiRule`/`ffi_rule`/`FfiTransition.ptrCast`/`ffiExport_cases`/`ffiResult_cases`/`ffi_transition_preserves_state`；未证明原生 C 表示 |

### 12.4 剩余假设、保证方与 E/F 边界

- **模型内已证**：`Views` 的 FromParts/GetPtr/GetLen/SliceRange 来源、范围、检查顺序与失败，BitCast 三路径及零大小/空数组分支，Dangling 独立 `Placeholder` 无 View/Token、零范围正长度拒绝与结果分支；`Copy.Layout` 的固定布局 `QualifiedField` 双向对应（`c ∈ ev.components ↔ QualifiedField ev.entries ...`）、源单元覆盖、唯一性与计划合法性，`Copy.Transfer` 的清除后恢复、`applyCopyComponents_frame` 单次归纳锁/值保持、外部单元/空洞/跨界截断与载荷保持，`Copy` 的单次有序检查、ZST/零长度、整段与分量重叠边界；`Witness.Copy` 的共享写入快照、单项布局构造、`memCopy_nonempty_layout_witness`（不相交区间实际成功复制）与 `memCopy_incompatible_layout_witness`（结论围绕 `entry ∈ ev.entries`，含实际源/目标地址、两端 24 字节宽度、源存储、指针值、对齐、对象归属与 `.pointer`/`.slice` 错类事实）；`Allocation.Heap` 的事件顺序 `sizeChecked→poolAcquired→lockIssued→headerWritten→rootPublished`、失败前缀、成功 Step/新鲜身份/授权范围/无旧单元继承与 `AllocPublishedContract`；`Allocation.Realloc` 的实际 precheck/allocRun/memCopyApply/recheck/releaseState/发布状态传递、分配锁表 `heapAfterAlloc` 与释放锁表 `heapAfterRelease` 分离、`addressRange_disjoint_of_fresh` 与 `realloc_copy_ranges_disjoint` 推出的复制区间不重叠及失败前缀；`Allocation` 的成功契约、撤销/旧别名/自指针失效与 `Witness.Allocation` 复用共享快照/布局和主契约的完整成功路径、可达失败见证；`Boundary` 的 ArgBytes 顺序/空槽/终止符/后续宽度、FFI 四分支检查/仅外部构造子输出/`FfiTransition` 关联实际操作输入输出并保持语言状态、Panic/RuntimeFail 经 `Termination.outcome` 映射无普通返回/后继与 prior 前缀；`Contracts` 的 10+4+16 穷尽映射、互斥与每项实际规则，并导入见证模块进入入口构建闭包。

- **外部保证方**：实际程序入口/OS/运行时提供 ArgBytes 环境（argc/argv 表、槽、NUL 终止、地址范围与期间有效）；运行时 allocator/lock 表/C 运行时提供池区间、容量、对齐、头部、锁键与 `noreturn` 退出；前端/类型/布局提供 ABI 大小、对齐、字段布局、trait 求解、C 元素可类型、字符串 UTF-8 与模板求值；FFI/C 绑定提供外部读写、回调、C 指针生命周期/有效性、返回值与消息内容；调用者提供布局证据、MemCopy 整段非重叠、AssumeInit/未初始化责任、FFI 使用方法与旧根/头前提；原生产品实现/LLVM/C 代码与精简模型等价性未证明。
- **E/F 边界**：E 接收普通格式化/写入/追加与标准库包装的内部调用行为和错误语义（普通转交项只证分类/权限，内部调用逐个受检）；F 接收程序到 `State`/`Step` 的投影、源码级操作对应与外部边界；本 README 的 Restricted 契约不替代 E/F，也不把 `memory_safety` 扩展为全标准库/原生实现安全。未覆盖还有 raw 模式、并发、ZST 除单列分支外的模型、真实 LLVM 字节效果、逐字节拼接或编码往返、FFI 外部执行、C `memcpy` 重叠合法性与机器级布局；`ByteRange`/`Cell` 仍为完整类型化单元模型。

### 12.5 复现方式

在 `proof/` 内固定 Lean 4.37.0（`lean-toolchain`）执行：

```bash
cd proof
lake env lean YianSafety/Restricted/Address.lean
lake env lean YianSafety/Restricted/Copy/Layout.lean
lake env lean YianSafety/Restricted/Copy/Transfer.lean
lake env lean YianSafety/Restricted/Copy.lean
lake env lean YianSafety/Restricted/Allocation/Heap.lean
lake env lean YianSafety/Restricted/Allocation/Realloc.lean
lake env lean YianSafety/Restricted/Allocation.lean
lake env lean YianSafety/Restricted/Views.lean
lake env lean YianSafety/Restricted/Boundary.lean
lake env lean YianSafety/Restricted/Witness/Copy.lean
lake env lean YianSafety/Restricted/Witness/Allocation.lean
lake env lean YianSafety/Restricted/Contracts.lean
```

私有声明在其定义模块作用域内检查；可在命令前加 `module` 并用 `import all` 组合实际定义模块的 stdin 探针核对 `#check` 与 `#print axioms`（公理限于 `[propext, Classical.choice, Quot.sound]` 子集）。收尾整库检查在源码冻结后执行一次 `lake build YianSafety`，随后核对入口 `YianSafety.lean`、§1 的顶层声明、§3 的公开形状与 `dataAt=0`/非零坐标；普通 `import YianSafety` 或直接普通导入 Restricted 模块不可见私有声明（`unknownIdentifier`），而定义文件内同名声明可检查成功。
