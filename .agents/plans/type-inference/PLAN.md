# 按核心规范重构类型推断

## 1 目标与范围

type-inference · v3.43 · COMPLETE

**不要求现有测试全部通过。** 规则调整后，旧测试中可能包含新规范不再允许的写法。以新规范判定编译器行为，禁止为了让旧测试通过而恢复旧规则或添加兼容特例。详见[旧用例裁决](#legacy-tests)。

唯一语义基线为 [核心规范 v3.8](../../../bak/type-inference-core.md)（SHA-256 2ff9ece1f6cec6f147576895944cd8c6d268e9740d08c75d179ce193484781d7）。[证明草稿](../../../docs/type-inference-proof.md) 用于检查假设，不能证明 yianc 已符合规范。实施前核实两份本地输入可读。版本不符先核对差异，禁止从旧计划补规则。本文的示例沿用 §8 的 p、q、s、a、views，分别为 u64[2]*、u64[3]*、u64[]、u64[2]、u64[][2]。

|需求|交付与验收|
|---|---|
|R001 只在规定位置转换，分清源类型与交付类型|原生表达式、视图与检查，A-F001|
|R002 输入有序、实例独立闭合|函数、方法、结构体与变体共用规则，A-F002|
|R003 严格等式与局部定型|数值、常量、聚合和控制流，A-F003|
|R004 只选完整解释，搜索有界|候选、trait、投影与解引用，A-F004|
|R005 保持可自举与现有安全效果|迁移真实调用者、恢复子集及隔离冷启动，A-F005|
|R006 消除重复决策|所有调用入口与 HIR 执行审查，A-F006|
|R007 可复核、可迁移|规范逐行清单、夹具、诊断和中文文档，A-F007|

范围为原生 yianc、必需的仓库调用点和共享夹具、Python 冷恢复所需子集。排除通用约束求解器、Lean、全程序证明、ABI 或运行时布局变更、另造调试协议、全量 Python 对齐及批量改写 bench/cve。发现规范矛盾时记录最小输入、两条推导与影响，暂停相关项请用户裁决。不得用实现惯例改变规范。

## 2 设计

<a id="d1"></a>
### D001 五种接收位置与两种检查方式 · §1–3

无目标综合自身类型，有目标检查交付。只有带标注初始化、赋值右侧、声明返回或尾值、调用实参、字段或载荷初始化提供目标。运算符、内建和生成调用按真实签名归入实参。括号、正常块尾、分支结果、对应循环的 break、同形数组元素及重复种子、同形元组分量继承目标。布尔条件、显式转换和方法接收者按各自规则检查。

例子中 let v: u64[] = &a 先取址再交付。let addr: u64[]* = &p 拒绝，写 let v: u64[] = p 再取 &v。移除 lowering/conversion.an 进入取址操作数重建的路径。目标到达调用时仅供最终结果检查。无目标或进入整个节点时仍是裸未知量，先综合整个节点再建立等式，不能把第一个元素当成第二个元素的目标。

<a id="d2"></a>
### D002 一次调用的顺序 · §4、6

用户已选实参优先、立即选定和整表省略时按输入推断。与 Rust 的对照仅用于解释选择，YIAN 数组视图由 §4 决定。替换 ty/arguments.an 的跨实参搜索。每个声明候选执行以下单向过程。

1. 固定显式参数和已知所属类型。类型位置或显式列表从左向右代入尾部默认值，缺必需项拒绝。表达式整表省略时所有缺项均新建未知量。先验证标签、可见性、重复和数量，保留书写顺序。
2. 每进入一个输入，代入此前绑定。裸变量只做等式。开放形状先按当前源和指针模式确定解释，再检查交付。仅当前解释不合法可丢弃试探绑定并尝试表内下一项。记录动作，绝不因后续输入、条件、范围或结果失败重选。字段按书写顺序检查，按声明位置放入结果。
3. 同次调用的等式可补数值与空数组元素。输入已定的必要投影可补输出。完成默认、范围、条件及余项检查，缺项报推断不足。嵌套调用自行闭合，禁止把外部变量写回内层。随后以实例化结果检查外部交付，失败只排除此候选。
4. same(s,p) 通过，same(p,s) 拒绝。identity(p) 取数组指针实例，接收切片时只在返回后转换。identity<u64[]>(p) 在输入转换。目标 Box<u64> 无法补 make()，显式 make<u64>() 可用。Option.None 和 Result.Ok(42u64) 缺项须写完整所属类型。

显式泛型列表始终完整；匿名闭包类型也不能作为“自动跳过的首项”。需要在循环中接收状态的标准库接口用具名上下文引用和非捕获函数指针表达，令所有方法泛型都出现在输入签名中。方法调用可整体省略泛型列表，由本次输入推断；若写出方法泛型列表，仍必须完整。回调函数本身若泛型，取函数地址时按 D007 显式实例化。`Region` 的接口与调用如下：

```an
pub fn try_alloc_slice_with<C, T, E>(count: u64, context: C&,
    init: fn(C&, u64) -> Result<T, E>) -> Result<T[], E>

fn decode_element<T>(input: Decoder&, index: u64) -> Result<T, Diagnostic> {
    T.decode(input)
}

input.region.try_alloc_slice_with(count, input, &decode_element<T>)?
```

`alloc_slice_with` 使用相同的 `C&` 上下文与函数指针方式，返回类型为 `T[]`。调用者把原闭包捕获的状态放进一次传入的上下文；每个索引仍按升序调用一次回调，回调的重入、分配前校验及首个错误传播语义保持不变。T008、A-T008-03。

<a id="d3"></a>
### D003 等式、数值和出口 · §2.1、3、6

复用现有类型存储和替换操作。按调用及候选区分变量，外层声明参数刚性。展开别名后按声明身份、构造、元数、分量、已求值长度及常量种类严格统一。绑定前排除直接和间接自包含，不逆解算术。未知、错误恢复占位、单元、发散分别处理。! 不给证据，!* 是具体指针。

无后缀数值保留可表示性约束，负号按数学值检查。整数可取合法整数或浮点，浮点仅取浮点。遵守 C 标量与舍入规则。闭合时剩余纯整数组默认 i32，含浮点组默认 f64，再查范围。后缀及已定计算值不可重定型。同型内建算术共享约束，移位、比较及重载按签名。same(1,2u64) 通过，same(identity(1),2u64) 拒绝。声明默认不能救无证据的表达式。

有开放目标时按源码顺序检查 then、elif、else，match 各臂、所属 break 及各分量，仅共享目标变量。无目标时各自综合后统一。无尾值贡献单元，全发散为 !。模式从已综合的被匹配值取得类型。闭包从声明签名检查，不读函数体猜调用参数。独立语句均闭合，重复种子只检查一次。

严格统一必须返回合并后的 TypeId。未定整数字面量可与具体整数或浮点统一；未定浮点字面量仅可与具体浮点统一；同类未定字面量按规则统一。数组保持长度并递归统一元素，元组逐项递归统一。不同构造、长度或已定数值类型失败；统一不选择数组/切片视图，也不执行转换。统一结果对称、幂等、结合且不丢失已确定信息。错误恢复占位继续传播，不产生次生诊断。

空数组在没有元素目标时保留类型 `EmptyArrayElement[0]`，不提前报错或借用 `ERROR_TYPE_ID`。严格 `unify` 可消费该未知叶类型：未知与具体类型合并为具体类型，两个未知仍为未知；数组长度和其余结构规则不变。未知类型不能参与 coerce，也不能作为声明泛型的绑定证据。调用边界固定实例后，重新按该实例检查原输入：`[]` 可交付到同形零长度数组，不能交付到标量。表达式闭合时仍含未知叶类型则报推断不足，并且不得进入具体 HIR 或代码生成。

<a id="d4"></a>
### D004 数组形状与唯一交付路径 · §4–5.1

开放 T*、T[] 且 T 未定，先试一层元素再试整数组。开放 T[N]* 先整数组再一层元素。类型与长度来自同一次解释。具体目标不猜形状。先恒等，再直接路径，最后才按需上下文解引用，不计算任意传递闭包。

- A = U[N]。A 值只能衰减到 U*，用元素等式补未知量，闭合后衰减一次。A*、A& 到 U* 或 U[] 保留原完整范围、有效性检查及静态 N，含零大小元素。普通 U* 到 U[] 仅 fat，按剩余完整元素计算。A* 到 A[] 以整行为单位。保存中间指针后不借用原 N。
- U* 或 U[] 到 U& 执行单对象检查，不绕经切片，不将普通引用转指针，不混用 cptr。运行时检查失败不换路。数组值不连转切片，元组无整体变形，保存的聚合不拆开重建。
- 区分候选试判和生成。试判保留源位置、实例、调整、动作及必需检查，生成只消费已选动作一次。保留求值顺序、短路、清理和失败位置。不得借 ERROR_TYPE_ID 表示任意可转。

<a id="d5"></a>
### D005 方法与生成调用 · §7.1、7.3

对已知接收者按（普通轮优先、距离从近到远、固有先于 trait）逐组检查，限定调用只看指定 trait。组内独立检查所有候选的输入、条件、投影、默认、范围和结果交付。近处返回 u32、远处返回 u64、目标 u64 时选远处；两者都满足则选近处。结果只能筛掉完整实例，不能猜接收者或回填泛型。

先比较外层再比较同层子式。忽略临时编号，按声明、实例、接收者调整、各处转换和检查效果去重。唯一即停，同级多解报歧义，无解才前进。普通轮自然走完才从原点复用接收者路径进入实参解引用轮。失败者不得发布诊断、实例、局部绑定或 HIR。无资格、矛盾、缺证据与歧义保留各自来源，禁止按错误文本重试。

源码调用保留 Expr 到知道输入模式为止，并把外层结果类型作为可选筛选信息传入完整方法路径；结果只筛选完整候选，不参与泛型绑定。生成调用保留已有 HirId 和接收者，不能先用 TypeId 筛掉可行解。纯类型查询只能用类型证据，None 表示未提供签名信息，Some(空表) 要求零实参。format 的库签名查询保留类型入口，实际调用交给同一判定。闭包、函数项和函数指针的 Callable 按精确签名检查。

候选输入完成后，trait 条件仍可补全替换并改变最终规范化的 method TypeId。lowering 按输入阶段的实例键保存已准备 HIR；接受完整候选时，lookup 通过 MethodInputCheck 将同一组 HirId 关联到最终 method TypeId。此操作不再次综合源码或重复交付。条件失败和结果不匹配的候选不会被关联到最终键。

<a id="d6"></a>
### D006 必要查询与有限路径 · §7.2–7.3

ty/trait_solver.an 的 query_budget 目前按类型表大小计算。一次检查开始时固定有限 D 并记录来源，不能在候选间或嵌套时随新增类型重新增长。trait 条件与投影共享活跃链。键含种类、规范化接收类型、trait、类型与常量实参、关联项。先判活跃重复为循环，再判零余量为超限。子查询减一，兄弟独立，所有返回路径出栈。输入未定不猜接收者。缓存无法证明与当前链和余量相容时跳过缓存。

同组尚未排除的候选按进入当前步骤的状态确定并列必要义务。普通失败或另一成功不能短路同一步必要查询。循环或超限中止整个局部推断，不降为不匹配。未进入组不查询。自动解引用起点免费，当前层先判命中，必要时才求下一步。确定下一步所需查询继承余量。内建和唯一 Deref.Target 各耗一步，多个实现报歧义，已知下一类型先判路径重复再判余量。自然链尾、循环、持续增长超限必须区分。

实现以一个根查询创建的 QueryContext 显式贯穿 trait、投影及方法接收者链。它固定深度上限、当前深度和带种类的活跃键；进入时先查同类键重复，再查深度耗尽，退出用 defer 弹出并恢复深度。兄弟查询返回时恢复父级深度。trait 与投影键共用同一活跃链；Deref 类型键保留接收者路径重复判断。嵌套 normalize、impl 条件、关联项读取和方法候选不得重新建上下文。`impls.len() * 2 + 1` 只表示有限预算策略，不宣称数学上覆盖全部合法递归。

impl 条件按“当前已确定参数”组成就绪阶段。一个阶段里的条件都在加入本阶段新绑定之前就绪，因此必须全部执行；任何普通不匹配淘汰当前 impl，但先检查完同阶段的其余必要义务。若阶段普通失败，停止后续依赖阶段。任一必要子查询报告循环或超限则立即中止局部推断，不能被普通失败吞掉。依赖阶段只在其输入由更早阶段确定后执行。

<a id="d7"></a>
### D007 对象与函数地址 · §5.2–5.3

具体 S* 或 S& 交付 View<T>& 时，进入该项前目标的类型、常量和关联输出已固定。先检查可见性与对象安全，再检查唯一完整实现与全部槽，按声明顺序使用适用默认方法。实例方法不可有额外泛型，代入后不得残留裸 Self。保留数据地址与相应模式元数据。已有对象可同形统一，无上转。故 (T,View<T>&) 接收 (1u64,&x) 可行，反序缺证据，即便仅一个 impl 也拒绝。

frontend/parse/expr.an 的 identifier_expr 已构造 TypeItem。用 &identity<u64> 形成已实例化函数指针，禁止 conversion.an 从目标签名倒推 &identity 或 &make。省略返回补单元，逐项比对签名。裸函数项和闭包保持自身类型。无需新增语法。

<a id="d8"></a>
### D008 迁移与实现边界

原生是唯一产品判据。先把必须自举的调用点改成新旧编译器都能读的显式写法，核对显式类型没有改变原意。Python 仅对齐冷恢复实际路径和指定共享输入。源码与生成调用均沿现有分析分层进入同一套规则，类型层不依赖 lowering。允许局部绑定表与候选临时动作，不建立全局搜索树、第二套 HIR 或为测试导出内部状态。任何新增跨模块契约先修订第 3 节并确认。Region 的回调 API 使用具名上下文和函数指针；省略方法泛型列表时由上下文与回调签名推断，泛型回调的函数地址仍显式实例化。Python 恢复路径对泛型函数项取址必须生成运行时函数指针，不能把函数项的零大小当作函数地址的零大小。旧计划中反推、跨输入回溯、取址穿透、顺序无关的要求全部失效。

## 3 公开变更

<a id="p1"></a>
### P001 现有入口的行为变化

D001–D007 是语言兼容性变化。依赖结果反推、后项改选、取址穿透的程序需显式泛型或先构造目标值。此版本同时将 Region 的两个回调方法改为显式上下文加函数指针，使 C/T/E 在省略整份方法泛型列表时都能从输入签名推断，同时保持显式列表必须完整；调用者必须把捕获状态放进具名上下文，并传入具名函数地址。没有新增 CLI 或语言语法，不改变运行时布局。编译器公开入口和制品格式不变；标准库源级 API 有意改变。原生编译器入口声明保持如下，原生路径以 yianc/src/analysis 为根。

```an
impl Region {
    pub fn alloc_slice_with<C, T>(count: u64, context: C&,
        init: fn(C&, u64) -> T) -> T[]
    pub fn try_alloc_slice_with<C, T, E>(count: u64, context: C&,
        init: fn(C&, u64) -> Result<T, E>) -> Result<T[], E>
}
```

一次回调由函数指针接收 `context` 和当前索引。实现先完成容量计算及存储预留，再按 `0..count` 调用；可重入分配保持有效。fallible 版本仍在第一个 `Err` 停止并原样返回错误，不暴露部分切片。调用者不能再传捕获闭包；具名上下文由调用者持有并在整次调用期间保持有效。

```an
    pub fn expression(expr: Expr&) -> Result<HirId, AnalysisError>
    pub fn expression_expected(expr: Expr&, expected: TypeId) -> Result<HirId, AnalysisError>
    pub fn coerce(id: HirId, expected: TypeId) -> Result<HirId, AnalysisError>
    pub(package) fn expression_candidate(expr: Expr&, expected: TypeId) -> Result<HirId, AnalysisError>
    pub(package) fn coerce_direct(id: HirId, expected: TypeId) -> Result<HirId, AnalysisError>
    pub(package) fn convert_direct(id: HirId, expected: TypeId, allow_deref: bool) -> Result<Option<HirId>, AnalysisError>
    pub(package) fn typed_loop(span: Span, body: HirId, expected: TypeId, allow_deref: bool) -> Result<HirId, AnalysisError>
    pub fn call_values(span: Span, type_id: TypeId, arguments: Vec<HirId>&, receiver: Option<HirId>,
        name_span: Option<Span>) -> Result<HirId, AnalysisError>
    pub(package) fn call_values_prepared(span: Span, type_id: TypeId, arguments: Vec<HirId>&,
        receiver: Option<HirId>, name_span: Option<Span>) -> Result<HirId, AnalysisError>
```

lowering/expression.an 的 expression 与 expression_expected 分别综合和检查；expression_candidate 仅给当前方法候选提供开放参数形状，不执行顶层交付。checker.an 的 coerce 允许上下文解引用，coerce_direct 仅允许直接交付。calls.an 的 call_values 执行已知签名下的交付；call_values_prepared 消费候选已经构造的调整，不重复推断或转换。保留 Result 及源码诊断。T002–T007，A-T002-01、A-T004-01、A-T007-04。

用户批准将 enclosing expected type 传入源级方法候选筛选，并随后批准保留源码参数直到候选输入模式确定。方法和生成调用都通过单个候选输入检查器按参数顺序推断和准备交付动作；候选结果被选中后，调用构造消费已准备 HIR。类型层不读取源码表达式或调用 lowering。缺少外层目标时传 None。方法输入、候选条件与完整返回类型共同决定分组胜者，返回类型不得补绑定。迭代器调用以及 P002 生成调用传 None。

```an
    pub fn method(span: Span, name_span: Option<Span>, receiver: Expr&, spelling: str,
        generics: TypeSyntax[], args: Argument[], expected: Option<TypeId>) -> Result<HirId, AnalysisError>
    pub fn method_arguments(span: Span, name_span: Option<Span>, receiver: Expr&, spelling: str,
        generics: TypeSyntax[], args: Vec<SourceArgument>&, expected: Option<TypeId>) -> Result<HirId, AnalysisError>
    pub fn method_receiver(span: Span, name_span: Option<Span>, receiver_id: HirId, open_prefix: bool,
        spelling: str, generics: TypeSyntax[], args: Vec<SourceArgument>&, expected: Option<TypeId>) -> Result<HirId, AnalysisError>
    pub(package) fn dynamic_method_arguments(span: Span, name_span: Option<Span>, receiver: HirId,
        trait_id: TypeId, name: NameId, values: Vec<SourceArgument>&) -> Result<HirId, AnalysisError>
    pub(package) enum MethodInputResult {
        Matched,
        Rejected,
        Incomplete { problem: AnalysisError },
    }
    pub(package) trait MethodInputCheck {
        fn check(method: TypeId, substitutions: HashMap<TypeId, TypeId>&, allow_deref: bool,
            query: QueryContext&) -> Result<MethodInputResult, AnalysisError>
        fn candidate_complete(prepared_method: TypeId, selected_method: TypeId) -> Result<(), AnalysisError>
    }
    pub enum DerefStep {
        Load { target: TypeId },
        Call { method: TypeId },
    }
    pub(package) fn lookup_method_checked(ctx: ResolutionContext&, target: TypeId, name: NameId,
        required: Option<TypeId>, explicit: Option<Vec<TypeId>&>, span: SourceSpan,
        allow_receiver_deref: bool, expected: Option<TypeId>, checker: MethodInputCheck&,
        query: Option<QueryContext&>)
        -> Result<(TypeId, Vec<DerefStep>), AnalysisError>
    pub(package) fn match_types_with_query(ctx: ResolutionContext&, parameters: Vec<Parameter>&, arguments: Vec<TypeId>&,
        substitutions: HashMap<TypeId, TypeId>&, bindable: Vec<TypeId>&,
        span: SourceSpan, contextual: bool, query: QueryContext&) -> Result<bool, AnalysisError>
```

`expression.an` passes only a real enclosing target, not a deferred-error sentinel. `methods.an` retains SourceArgument values and implements MethodInputCheck for source expressions and existing HirId inputs. Each candidate gets independent substitutions and prepared values. The callback receives the current QueryContext; ExprChecker keeps it active while lowering nested method arguments, normalizing candidate types and applying contextual dereference. The selected instance retrieves its prepared HIR once and calls call_values_prepared. `lookup_method_checked` owns the complete receiver search and returns the already selected `DerefStep` path; it shares one budget across receiver steps and searches the direct-argument round across the chain before contextual fallback. Static calls disable receiver traversal but still use contextual argument delivery. The lowerer applies the returned path to its receiver once. T007, A-T007-03/04 and A-T008-01/04.

`MethodInputCheck.candidate_complete` is a confirmed package-private cross-module callback. Candidate collection retains the precondition prepared-method key, and invokes the callback only after the candidate passes conditions, expected-result filtering, visibility and selection. The callback rekeys the already prepared HirId list to the final method TypeId; it does not expose HIR nodes to the type layer or repeat input checking. D007 remains unchanged: generic function addresses still require explicit generic arguments.

```an
pub(package) struct InputConstraint {
    pub expected: TypeId,
    pub actual: TypeId,
    pub expression: Option<HirId>,
}
pub(package) fn collect_input(ctx: ResolutionContext&, id: HirId, pattern: TypeId,
    constraints: Vec<InputConstraint>&, query: QueryContext&) -> Result<(), AnalysisError>
pub(package) fn input_matches(ctx: ResolutionContext&, id: HirId, expected: TypeId,
    contextual: bool, query: QueryContext&) -> Result<bool, AnalysisError>
pub(package) fn input_type(ctx: ResolutionContext&, id: HirId) -> TypeId
pub fn infer_input(ctx: ResolutionContext&, id: HirId, pattern: TypeId,
    substitutions: HashMap<TypeId, TypeId>&, numeric: Vec<(TypeId, TypeId, Option<HirId>)>&,
    bindable: Vec<TypeId>&, span: SourceSpan, contextual: bool,
    query: Option<QueryContext&>) -> Result<(), AnalysisError>
pub fn finish_numeric_inputs(ctx: ResolutionContext&, numeric: Vec<(TypeId, TypeId, Option<HirId>)>&,
    substitutions: HashMap<TypeId, TypeId>&, bindable: Vec<TypeId>&,
    span: SourceSpan, contextual: bool, query: Option<QueryContext&>) -> Result<(), AnalysisError>
pub(package) fn match_types_with_query(ctx: ResolutionContext&, parameters: Vec<Parameter>&, arguments: Vec<TypeId>&,
    substitutions: HashMap<TypeId, TypeId>&, bindable: Vec<TypeId>&,
    span: SourceSpan, contextual: bool, query: QueryContext&) -> Result<bool, AnalysisError>
```

`collect_input` records evidence from one input; `infer_input` merges nonliteral evidence in source order, and `finish_numeric_inputs` closes remaining numeric constraints at the input-list boundary. `bindable` contains only generic identities owned by the current call or candidate; already fixed substitutions remain fixed, and outer declaration parameters cannot be captured. These functions reuse the supplied query when present and create a root query only at independent call boundaries. `MethodInputResult.Incomplete` keeps a missing-generic diagnostic candidate-local until method groups finish; a complete candidate wins, otherwise condition failures take precedence and the incomplete diagnostic is preserved. `convert_direct` is package-only and called through `coerce`; its `allow_deref` mode is also passed to constructed branch and aggregate members so direct matching cannot use the contextual round. `typed_loop` applies the same mode to its exits. T003–T007, A-T003-01, A-T007-03/04 and A-T008-04.

```an
pub fn lookup_method(ctx: ResolutionContext&, target: TypeId, name: NameId, required: Option<TypeId>, span: SourceSpan) -> Result<TypeId, AnalysisError>
pub fn lookup_method_args(ctx: ResolutionContext&, target: TypeId, name: NameId, required: Option<TypeId>, arguments: Option<Vec<TypeId>&>, span: SourceSpan) -> Result<TypeId, AnalysisError>
```

ty/method_lookup.an 的两项供 deref_method、trait_object、format 等纯查询使用。保留参数信息缺失和零实参之别，适用 D005–D006 的分组和失败传播，禁止对仅有类型的输入补语法证据。T007，A-T007-04、05。

<a id="p2"></a>
### P002 已有操作数的方法调用

lowering/methods.an 的 ExprChecker 原无此项，新增完整声明如下。

```an
    pub(package) fn method_values(span: Span, target: TypeId, name: NameId, required: Option<TypeId>,
        values: Vec<HirId>&, receiver: Option<HirId>) -> Result<HirId, AnalysisError>
    pub(package) fn call_values_prepared(span: Span, type_id: TypeId, arguments: Vec<HirId>&,
        receiver: Option<HirId>, name_span: Option<Span>) -> Result<HirId, AnalysisError>
```

operators、propagation 和 format 已经持有 HirId，call_values 要求已选定方法，单用 lookup_method_args 会丢失操作数。用 checker.method_values(span,target,name,required,&values,receiver)? 一次完成选取和生成，成功直接取 HirId，失败原样传播 AnalysisError。选中候选准备的 HIR 由 call_values_prepared 消费，不重复执行交付。只用于没有显式泛型列表且无外部结果要求的生成调用。含结果要求的调用由表达式检查处带目标参与 D005，不能先选再检查。无外部兼容负担。T007，A-T007-02、04。

<a id="p3"></a>
### P003 删除重复入口

下列为完整原声明，迁移最后一个生产调用者后删除，无替代同名声明或兼容壳。

```an
pub enum CallArguments {
    Unspecified,
    Types { values: Vec<TypeId>& },
    Expressions { values: Vec<HirId>& },
}
pub fn match_parameters(ctx: ResolutionContext&, parameters: Vec<Parameter>&, arguments: CallArguments,
    substitutions: HashMap<TypeId, TypeId>&, span: SourceSpan, contextual: bool) -> Result<Option<(u64, TypeId, TypeId)>, AnalysisError>
pub fn infer_arguments(ctx: ResolutionContext&, constraints: Vec<ArgumentConstraint>&,
    substitutions: HashMap<TypeId, TypeId>&, span: SourceSpan, contextual: bool) -> Result<(), AnalysisError>
pub struct ArgumentConstraint {
    pub expected: TypeId,
    pub actual: TypeId,
    pub expression: Option<HirId>,
}
pub fn collect_argument(ctx: ResolutionContext&, id: HirId, pattern: TypeId,
    constraints: Vec<ArgumentConstraint>&) -> Result<(), AnalysisError>
pub fn coercion_matches(ctx: ResolutionContext&, id: HirId, expected: TypeId, contextual: bool) -> Result<bool, AnalysisError>
pub fn contextual_coercion_matches(ctx: ResolutionContext&, id: HirId, expected: TypeId) -> Result<bool, AnalysisError>
pub fn coercion_argument_type(ctx: ResolutionContext&, id: HirId) -> TypeId
pub fn address_operand_target(ctx: ResolutionContext&, operand: HirId, expected: TypeId) -> Result<Option<TypeId>, AnalysisError>
    pub fn expression_argument(expr: Expr&) -> Result<HirId, AnalysisError>
    pub fn convert(id: HirId, expected: TypeId) -> Result<Option<HirId>, AnalysisError>
pub fn lookup_method_with_generics(ctx: ResolutionContext&, target: TypeId, name: NameId, required: Option<TypeId>,
    arguments: Vec<HirId>&, explicit: Option<Vec<TypeId>&>, span: SourceSpan, allow_deref: bool) -> Result<TypeId, AnalysisError>
    pub fn convert_function_address(id: HirId, expected: TypeId, parameters: Vec<TypeId>&, result: TypeId) -> Result<Option<HirId>, AnalysisError>
    pub fn dynamic_method(span: Span, name_span: Option<Span>, receiver: HirId, trait_id: TypeId,
        name: NameId, values: Vec<HirId>&) -> Result<HirId, AnalysisError>
```

- ty/arguments.an 的 CallArguments、match_parameters、infer_arguments 与 ty/coercion.an 的 ArgumentConstraint、collect_argument、四项匹配及目标辅助函数把实参提前降为类型、布尔值或全表搜索。calls、aggregate、methods、method_lookup 迁至 D002、D004 的顺序检查，保留 loop_exits。T004、T005、A-T005-02。
- lowering/expression.an 的 expression_argument 由 sequences、builtins、propagation、arguments 等改为按位置综合或检查。lowering/conversion.an 的旧 `pub fn convert` 和 `convert_function_address` 入口删除；直接 HIR 动作保留为仅由 `coerce` 调用的 `pub(package) fn convert_direct(..., allow_deref)`。T004、T006、A-T004-03、A-T006-01、A-T008-04。
- ty/method_lookup.an 的 lookup_method_with_generics 不能接收尚未检查的源码或结果位置。methods 保留源码进入分组选择，生成调用按 P002 迁移。T007、A-T007-04。所有原调用方保留冲突位置与诊断，不把致命查询错误折成 None。A-T008-01 清查导入。
- trait_object.an 的 `dynamic_method` 原接收提前 Lowering 的 HirId 列表；改为 P001 的 `dynamic_method_arguments` 接收源码参数，并按唯一声明签名一次检查。它不参与静态候选搜索，但保持 trait object 的固定槽选择。T007，A-T007-02、A-T008-01。

<a id="p4"></a>
### P004 等式与默认化的边界

现有声明：

```an
pub fn common_target(ctx: ResolutionContext&, actual: TypeId, expected: TypeId) -> bool
pub fn unifies(ctx: ResolutionContext&, actual: TypeId, expected: TypeId) -> bool
```

替换为：

```an
pub fn unify(ctx: ResolutionContext&, left: TypeId, right: TypeId) -> Option<TypeId>
```

删除 `common_target` 与布尔型 `unifies`。`unify` 是唯一的严格同级类型合并决定点，成功产生实际公共 TypeId，失败返回 None；它不调用 coerce、不扩大转换范围。sequences、control_flow、match_support 和内建 numeric operations 使用它合并类型；数组/元组调用者先收集自身类型，再用已有 `coerce_direct` 将同形 HIR 递归落实到公共类型，不选择视图或解引用。调用者不得用左右次序重试或自行挑边。有外部目标的路径保持原目标检查。`infer` 仍只允许白名单内声明变量绑定，其余泛型刚性比较；替换表先复制，完整结构成功后才提交，并在绑定前拒绝自包含。调用者 trait_solver、method_lookup、arguments、calls、aggregate 和 methods 传入当前声明的可绑定变量。`default_type` 仅在既有边界负责具体默认。T003、T006、T008，A-T003-02/03、A-T006-01/03、A-T008-01/04。

<a id="p5"></a>
### P005 跨 trait、投影和解引用共享查询状态

`normalize` 的 trait 和 projection 子查询必须继承同一个 QueryContext。根入口按 `query_budget` 建立上下文；递归入口传递同一引用。Trait 与投影先用输入键进入，输入归一化后将活跃键换成规范化键。自动解引用使用独立路径 scope，但与其他查询共用深度。进入时先判断同类活跃键重复，再判断深度耗尽；`defer` 与 `restore_query_depth` 保证兄弟查询回到父级深度。结构类型自身的有限遍历不占递归查询预算，名义类型展开由 `visited` 集合停止重复。

impl 注册记录将扁平 `condition_order` 替换为 `condition_stages`。`condition_plan` 每轮基于同一份已确定集合找齐当前 frontier，再一次性登记这些条件产出的参数。静态计划无法推进的条件留在一个末阶段；运行时先检查替换表是否绑定了每项条件的 target 与投影输入，只检查当前完整 frontier。通过的兄弟条件使用独立替换表查询，整批成功后合并绑定；冲突视为候选不匹配。普通失败后仍检查同 frontier 的其余条件，再停止后续依赖阶段。循环或超限沿 Result 直接传播。若末阶段始终没有就绪项，候选不匹配且这些条件不执行。

```an
pub(package) enum QueryKind {
    Trait { query: TraitQuery },
    Projection { frame: ActiveProjection },
    Deref { target: TypeId, scope: u64 },
}
pub(package) enum QueryEntry { Entered, Cycle, Exhausted }
pub(package) struct QueryContext {
    limit: u64,
    depth: u64,
    next_deref_scope: u64,
    active: Vec<QueryKind>,
}
pub(package) fn new_query_context(limit: u64) -> QueryContext
pub(package) fn new_deref_scope(query: QueryContext&) -> u64
pub(package) fn enter_query(query: QueryContext&, kind: QueryKind) -> QueryEntry
pub(package) fn replace_query(query: QueryContext&, kind: QueryKind) -> QueryEntry
pub(package) fn leave_query(query: QueryContext&)
pub(package) fn restore_query_depth(query: QueryContext&, depth: u64)
pub(package) fn query_depth(query: QueryContext&) -> u64
pub(package) fn active_projection_frames(query: QueryContext&) -> Vec<ActiveProjection>
pub(package) fn normalize_with_query(ctx: ResolutionContext&, type_id: TypeId, span: SourceSpan,
    query: QueryContext&) -> Result<TypeId, AnalysisError>
pub(package) fn conditions_with_query(ctx: ResolutionContext&, impl_id: ImplId,
    substitutions: HashMap<TypeId, TypeId>&, inherited: Vec<TypeId>&,
    span: SourceSpan, query: QueryContext&) -> Result<TraitMatch, AnalysisError>
pub(package) fn select_projection_impl(ctx: ResolutionContext&, target: TypeId,
    required: Option<TypeId>, name: NameId, span: SourceSpan,
    query: QueryContext&) -> Result<TraitSelection, AnalysisError>
pub(package) fn validate_impl(ctx: ResolutionContext&, implementation: ImplId,
    local: HashMap<TypeId, TypeId>&, query: QueryContext&) -> Result<(), AnalysisError>
pub(package) fn condition_inputs_bound(ctx: ResolutionContext&, implementation: ImplId,
    condition_index: u64, substitutions: HashMap<TypeId, TypeId>&) -> bool
pub(package) fn contextual_deref_path_with_query(ctx: ResolutionContext&, actual: TypeId,
    expected: TypeId, span: SourceSpan, query: QueryContext&) -> Result<Option<Vec<DerefStep>>, AnalysisError>
pub(package) fn lookup_method_checked(ctx: ResolutionContext&, target: TypeId, name: NameId,
    required: Option<TypeId>, explicit: Option<Vec<TypeId>&>, span: SourceSpan,
    allow_receiver_deref: bool, expected: Option<TypeId>, checker: MethodInputCheck&,
    query: Option<QueryContext&>) -> Result<(TypeId, Vec<DerefStep>), AnalysisError>
pub(package) fn match_types_with_query(ctx: ResolutionContext&, parameters: Vec<Parameter>&,
    arguments: Vec<TypeId>&, substitutions: HashMap<TypeId, TypeId>&, bindable: Vec<TypeId>&,
    span: SourceSpan, contextual: bool, query: QueryContext&) -> Result<bool, AnalysisError>
pub(package) fn infer_input_with_query(ctx: ResolutionContext&, id: HirId, pattern: TypeId,
    substitutions: HashMap<TypeId, TypeId>&, numeric: Vec<(TypeId, TypeId, Option<HirId>)>&,
    bindable: Vec<TypeId>&, span: SourceSpan, contextual: bool, query: QueryContext&) -> Result<(), AnalysisError>
pub(package) fn finish_numeric_inputs_with_query(ctx: ResolutionContext&,
    numeric: Vec<(TypeId, TypeId, Option<HirId>)>&, substitutions: HashMap<TypeId, TypeId>&,
    bindable: Vec<TypeId>&, span: SourceSpan, contextual: bool, query: QueryContext&) -> Result<(), AnalysisError>
pub(package) fn coerce_candidate(id: HirId, expected: TypeId, allow_deref: bool,
    query: QueryContext&) -> Result<HirId, AnalysisError>
pub struct ImplRecord {
    pub span: SourceSpan,
    pub generics: Vec<TypeId>,
    pub target: TypeId,
    pub trait_id: Option<TypeId>,
    pub conditions: Vec<ImplCondition>,
    pub determined_parameters: Vec<TypeId>,
    pub condition_stages: Vec<Vec<u64>>,
    pub methods: HashMap<NameId, TypeId>,
    pub associated: HashMap<NameId, TypeId>,
}
pub fn set_condition_plan(id: ImplId, determined: Vec<TypeId>, stages: Vec<Vec<u64>>)
```

根 `normalize`、`implements`、`lookup_method`、`lookup_method_args`、`lookup_method_checked`、`deref_method` 与 `contextual_deref_path` 在无父查询时初始化预算。递归实现分别使用 `normalize_with_query`、`implements_with_query`、`lookup_method_args_with_query` 和其余 query-aware 入口；它们不重建上下文。`ExprChecker` 的私有 active-query 槽在候选回调、直接转换、格式化方法查询、trait-object 检查、参数推断和嵌套 lowering 期间携带同一状态。接收者链记录调用进入时的父深度，每次回退从该深度重放路径前缀，退出时恢复父查询。`impls.len() * 2 + 1` 只表示有限预算策略，不证明足以覆盖所有合法递归。所有根和递归调用保留源码位置，错误沿 Result 返回。更新所有真实调用者及 Python 冷恢复依赖子集。T007，A-T007-04/05、A-T008-01/04/05。

```an
pub(package) fn implements_with_query(ctx: ResolutionContext&, target: TypeId, trait_id: TypeId,
    span: SourceSpan, query: QueryContext&) -> Result<bool, AnalysisError>
pub(package) fn lookup_method_args_with_query(ctx: ResolutionContext&, target: TypeId, name: NameId,
    required: Option<TypeId>, arguments: Option<Vec<TypeId>&>, span: SourceSpan,
    query: QueryContext&) -> Result<TypeId, AnalysisError>
impl ExprChecker {
    pub(package) fn active_query() -> Option<QueryContext&>
    pub(package) fn has_active_query() -> bool
    pub(package) fn set_active_query(query: Option<QueryContext&>)
}
```

`implements_with_query`, `lookup_method_args_with_query` and the three `ExprChecker` accessors are confirmed package-private cross-file contracts for nested trait queries and query propagation through lowering. Existing public root wrappers retain their signatures. User confirmed all five interfaces on 2026-12-25; matching-tool verification remains pending new build authorization.

<a id="p6"></a>
### P006 空数组元素未知类型的表示

核心规范要求空数组先保留 `α[0]`，再由目标或严格等式补全 `α`。当前立即报错会阻止同级统一；用错误类型占位又会把恢复状态混入正常推断。使用专用、只供中端暂存的未知类型，并让现有统一和输入闭合边界消费它。

```an
pub enum TypeData {
    // Existing variants...
    EmptyArrayElement,
}
pub enum TypeKey {
    // Existing variants...
    EmptyArrayElement,
}
pub const EMPTY_ARRAY_ELEMENT_TYPE_ID: u64 = 23
pub(package) fn has_empty_array_element(store: TypeSpace&, type_id: TypeId) -> bool
```

`EmptyArrayElement` 是 `TypeData` 与 `TypeKey` 的公开枚举成员，并以固定内建 ID 注册，形状与 `IntLiteral`/`FloatLiteral` 对齐；它只代表空数组元素的未知类型，不能由源程序直接命名。`has_empty_array_element` 递归扫描结构，供输入推断和闭合校验共用。`unify` 对该叶类型作唯一公共类型决定，`compatible` 与转换路径不因此放宽。`infer_constraint` 不用含未知叶的实际输入绑定声明变量；实例闭合后的 `input_matches` 仍要检查形状，只有预期本身就是对应零长度数组时才接受空字面量。`validate_value` 拒绝残留未知量，并由 `discard`、显式 `return` 和过程根 HIR 的闭合路径覆盖不会经过局部变量的表达式。替换保持该标记，显示给出明确的内部未定文本，布局/CFG 消费拒绝残留标记，不得把它当成运行时值。

同步 `TypeData`、`TypeKey`、`TypeSpace`、严格统一、数组 lowering、输入推断、类型替换/未知检测、表达式闭合、CFG 类型边界与相关文档。添加最小产品夹具覆盖 `[[], row]`、`[row, []]`、无目标 `if` 汇合、`same([], row)`、`same([], 1u64)` 和未定 `let x = []`。用户已确认采用与字面量类似的专用空数组元素类型；`has_empty_array_element` 是唯一新增包内递归检测 helper。T009、A-T009-01；重新验收 M003、M006、A-F003。

## 4 实施与局部验收

<a id="legacy-tests"></a>
### 旧用例裁决 · 适用于全部任务和阶段

先依据 v3.8 判定选中用例是否合法，再对照实际结果。下文“正例”“负例”均按新规范解释，旧文件名、断言和预期输出仅作历史对照。

- 旧正例含非法写法时，记录文件、位置、对应条款、预期与实际诊断。确认编译器因该规则在正确位置拒绝，即可认定该拒绝符合规范。原测试如实记为失败或预期已失效，不要求把它改到通过，也不要求批量迁移旧测试。
- 若旧写法挡住了本项要检查的其他行为，保留原失败证据，另用合法的最小等价写法验证其余断言。下文要求迁移或运行的夹具可以用这种方式完成验收，无须改写原文件。旧负例按新规则已合法时，同样按新规则核实接受行为。
- 合法程序被拒、非法程序被接受、无关诊断、崩溃或错误运行结果均不能按旧用例失效豁免。原因未明时保持未验证。禁止删断言、照抄实际输出或只按退出码判定。
- 只处理授权范围内实际遇到的用例。仍须验证指定安全效果和自举工具调用，A-X002 最终隔离冷启动必须通过。

### 统一操作

下列局部检查由第 6 节既有授权覆盖，仅限实施期。每次先记录性质、选定文件、模式、预期与隐含成本。仓库根进入 yian-env，读取 AGENTS.md、yianc/AGENTS.md、.agents/skills/yian-writing/SKILL.md、yianc/docs/coding_style.md 和相关目录规则。保存 git status --short、diff、未跟踪文件摘要，核对 PROGRESS 及既有证据。先用 git ls-files 清点文档。禁止清空工作区、覆盖日常安装或手改 build。每次验证用独立 mktemp -d 目录，记录后清理。下列 F 为单个文件，P 为 A-X001 或 A-X002 已核验前缀，OUT 为独立空目录。以下各行按需单独使用，fat 不传选项，raw 在 yianc 参数中加 --raw-pointers。

```bash
conda activate yian-env
"$P/bin/yianc" --compiler-root . --output-dir "$OUT" -o probe "$F" && "$OUT/probe"
"$P/bin/yianc" --compiler-root . --output-dir "$OUT" --check "$F"
env PYTHONPATH=python python -m yianc.main --compiler-root . --analyze "$F"
"$P/bin/yian-fmt" --check "$F"
git diff --check -- <本任务路径>
```

正例编译含 std、链接和单程序运行，按夹具断言、退出码及已有输出核对。负例只分析，必须非零且定位到目标表达式，核对原诊断类别、夹具标记和附属预期文件，禁止因其他错误通过。每个不同拒绝原因独立文件。Python 只算分析证据。临时探针从指定夹具缩减，保留 main 内实例化和断言；长期回归优先补入已有夹具。未特别注明只用 fat。不得用目录、模糊筛选或测试框架自测代替单例。下文路径默认相对 tests/basic。新例按所给表达式单独放入临时 main，复用指定夹具的声明。所有示意表达式须落实为合法 YIAN 语法。局部探针按第 6 节授权说明执行。

实施顺序按 T 编号。T001–T004、T005–T006、T007–T008 各合并一个刷新窗口。窗口内先静态核查，再用匹配产物补齐本窗口的运行项。允许提前实施依赖已就绪的任务，未验证的阶段不得签收。跨窗口复用须证明相关源码未变，否则用最终产物复核受影响项。保留可编译的过渡调用点直至最后消费者迁走，不能在窗口边界留下悬空导入。

### T001 登记基线与冲突 · R001–R007 · 无依赖

在 PROGRESS 中按 §8 小节及数据行序编号，从 8.1-01 开始，8.3 第二张表续号。逐行登记预期、负责入口、已有夹具或人工推导、验证方式和结果。同一行的多个方向各自记录。对照 array-conversion 的历史阻断及当前源码，不能引用旧通过结论替代新验收。

- A-T001-01 人工清点 §8.1–8.7 各 16、15、24、9、10、5、7 行，共 86 行。逐项标记保留、迁移或新增，特别核对 generic_conversion.an 的 PointerPair、keep_pointer、row_width 与 aggregate_argument_conversion.an 的 &pointer。清单完整且能区分源码事实、规范要求和未运行项。
- A-T001-02 从 P001–P004 反查引用，在 PROGRESS 记录初始化、返回、普通调用、方法、构造、运算符、内建、格式化、传播、对象、投影的入口、证据、提交点及失败去向。检查 yianc、anx、fmt、lsp、lib、bootstrap 的自举调用，另列 bench/cve 兼容风险。不得将静态搜索无命中写为兼容通过。

### T002 分开综合与检查 · R001、R003 · 依赖 T001

在 lowering/expression、checker、source_control、arguments 明确每个入口的接收位置。沿父节点到子项传递已有模式，保留嵌套调用自己的闭合边界。分开普通不匹配与已产生诊断，删除捕获任意分析错误后改用另一目标重试的逻辑。

- A-T002-01 运行 diagnostics/inference_explicit.an，分析 diagnostics/inference_unbound_function.err.an。前者通过，后者 identity(7) 的形参是 i32，不能提供未使用的 T。人工追踪带标注初始化、赋值、尾返回与独立语句各一次，确认不读后续语句。

### T003 统一等式与数值闭合 · R002、R003 · 依赖 T002

从 types/substitution、ty/relations 的结构递归提取共用步骤，调用方持有当前可绑定集合。lowering/literals、operations、constant/definitions 的约束只在 D003 边界默认。区分数值未定和普通未知，先检验数值种类再检查最终范围，防止用默认值打破歧义。

- A-T003-01 运行 generics/func.an、generics/never_pointer_method.an，核对泛型结果与 !* 方法。由 same<T>(T,T) 构造 same(1,2u64) 正例及 same(identity(1),2u64) 独立负例，后者应在外层报 i32 与 u64 冲突。嵌套实例证据在 T005 后补验。
- A-T003-02 手推 T = T[1]、T = U 后 U = T[1]、长度 2 对 3、两个候选各自的 T。前三者拒绝，失败后父绑定不变，候选互不污染。核对 ! 与单元分别处理。
- A-T003-03 手工追踪 §8.4 的 Pair(1.0,2)、Pair<u64> 的 2i32、Box(value=300)、Box<u8>(value=300)。分别得到独立 f64/i32、冲突、Box<i32>、范围错误。检查负数最小值与越界一位按有符号值比较，核对 P004 的默认化调用点。

### T004 收拢转换与取址 · R001、R005、R006 · 依赖 T003

迁移 ty/coercion、lowering/conversion、pointers、sequences、trait_object。用 D004 的顺序同时决定合法性和实际操作。清除按目标重写原操作数及函数签名反推。核对现有 HIR 到 CFG 的数组范围检查和指针模式，禁止通过弱化运行时检查换取静态通过。

- A-T004-01 分别以 fat/raw 运行 array/conversion.an、nested_zst_conversion.an、row_slice.an，分析同目录 conversion_stored_array.err.an、conversion_stored_tuple.err.an、conversion_stored_address.err.an。检查静态 N、整行和普通指针区别、已存聚合拒绝。对照 §8.4 逐项核实零大小与普通元素资格一致。
- A-T004-02 仅 fat 编译运行 tests/safety/array/conversion_one_past_slice.an，要求编译成功、运行退出 1 并报 S002，不能提前拒绝指针移动。手查 raw 普通指针无切片路径。
- A-T004-03 从 array/aggregate_argument_conversion.an 缩减 &pointer 到 u64[]* 的负例及先存切片再取址的正例。以 fn(u64) -> u64 接收 &identity<u64> 并调用，结果等于输入。分别分析 &identity、&identity<i32> 和裸 identity<u64>，按 §8.7 区分缺参及签名或类型错误。

### T005 按输入固定调用与构造 · R002、R003、R005 · 依赖 T004

迁移 lowering/calls、arguments、aggregate 和 ty/aggregate、arguments。以同一次顺序遍历处理位置参数、命名字段、枚举载荷与零输入变体。输入先与声明位置对应，不按声明顺序重排求值。删除后项驱动的形状重试。迁移工具链调用点时先查原意，优先补显式类型，不能偷偷调换有副作用的表达式。

- A-T005-01 fat/raw 运行 array/aggregate_argument_conversion.an。将要求切片地址的初始化、函数、方法、引用及字段改为先存切片再取址，保留 choose 对原指针地址的直接匹配。take<u64[][2]>(&views,[p,q]) 应保持长度 2、3，省略列表的原式单独分析拒绝。检查同一源操作数只求值一次。
- A-T005-02 fat/raw 运行 array/generic_conversion.an。保留 row_width(&grid,row) 得 3；需要内层长度 2 的调用显式写 <u64,2>。deep 的内层案例显式写 <u64[2],3>。PointerPair(value=row,ptr=ptr) 通过，逆序要求整数组时显式固定 T，keep_pointer 及方法同理。单独分析 row_width(&grid,0) 和逆序省略参数的 PointerPair，应在后项失败。相同原则逐项核查夹具余下断言，不删原语义覆盖。
- A-T005-03 用 diagnostics/inference_explicit.an 的声明风格构造 make、identity、Box 和 Option。运行显式 make<u64>()、Option<u64>.None 和 identity(p) 交付切片的正例。分别分析带目标的 make()、Option.None、Box(value=p) 交付 Box<u64[]>，前两者缺参，后者类型冲突。沿实例创建和 HIR 位置核实 identity(p) 与 identity<u64[]>(p) 即使长度相同也分别在返回后和传入前转换。

### T006 聚合与控制流 · R001–R003 · 依赖 T005

迁移 lowering/sequences、control_flow、match_support、loop_exits、patterns、closure、source_control。区分裸未知量和开放数组或元组模式。出口归属按目标循环识别，静态检查包括未执行分支，禁止在分支末尾统一默认。用已有值和新建字面量分开检查。

- A-T006-01 复用 A-T005-01 的块、分支、循环和重复数组。无目标分别独立绑定 `if c { 1u64 } else { 2 }`、反序数值分支、match 两臂和带值 loop，再用下一条语句的类型标注检查结果；交换分支顺序仍得到 u64。补有标注 [p,q] 成功、无标注 [p,q] 失败及带外部标注的 identity([p,p]) 失败。用 §8.3 的 f、r 缩减交换分支探针，p 在先两模式拒绝，r 在先仅 fat 通过。手查 g 的对应元素顺序及嵌套 break 归属。
- A-T006-02 运行 closure/pass_generic.an。由 std/core/callable.an 缩减一个 Callable 签名实参与要求不等的负例，确认拒绝且没有尝试把闭包改成函数指针。
- A-T006-03 以下正例先无目标独立绑定，后续语句再检查类型：`[[0u64,0,0],[0,0,0]]` 和首个 u64 位于另一行的交换版本均为 `u64[3][2]`；`[(0u64,0),(0,0u32)]` 为 `(u64,u32)[2]`。另测无目标内建算术与重复数组。严格负例 `[1u32,2u64]`、`[[0u64],[0,0]]`、`[(1u64,2),(3i32,4u32)]` 必须拒绝；不同长度静态数组指针不能统一为切片。分别分析无目标 [] 和 u64[1] 接收 []，区分缺证据与长度冲突。手工核对 unify 交换律、幂等、结合与已定信息不退化，不以目标型消费者代替独立推断证据。

### T007 完整候选与有限查询 · R001、R002、R004、R006 · 依赖 T006

先在 ty/trait_solver、projection、impl_check、impl_registry、impl_overlap 统一必要查询边界，再接入 ty/method_lookup、trait_object 和 lowering/methods、operators、builtins、format、propagation。把 collect_methods 中声明头筛选与输入检查分开，按 D005 逐组按需调用 D002。拒绝未定对象目标。核对所有提前返回、失败恢复与缓存命中。最后迁移生成调用，移除 P003 的预选入口。

- A-T007-01 fat/raw 运行 array/slice_method_conversion.an，复用最终 A-T005-01、02。检查 (T,T[]) 接收 (0,p) 的函数和方法均推得 u64，0i32 时均拒绝。单独分析 array/conversion_stored_method_address.err.an 及直接传 &pointer 的相同方法，要求一致拒绝。
- A-T007-02 分别运行 std/core/ops/deref.an、fmt/fstring_basic.an、try/generic.an、associated_types/condition_projection.an。以 Vec<u64> 写入后读取下标 0 为最小生成调用，核对 Index 和字面量类型。按 §8.7 构造唯一 View<u64> 的 x，运行先传 1u64 再传 &x 并调用动态槽的正例，反序单独分析为推断不足。
- A-T007-03 用两个同级 trait 的同名方法构造歧义，交换声明顺序仍拒绝，限定 trait 后返回对应标记。另用同名近远方法返回不同标记，目标 u64，近处返回 u32 时选远处，改成 u64 时选近处。检查失败候选未重复生成接收者或实参。
- A-T007-04 沿 T001 清单人工核实 None、空表、仅类型、源码及已生成 HIR 的差异。对照 §8.6 全部五行，推演 D=1 的内建链、遇到命中停止、自然结束才回退和近处回退输给远处普通解。禁止为测试增设预算开关。
- A-T007-05 从 condition_projection.an 缩减同一活跃投影重入、trait→projection→trait 循环、trait/projection 交替增长两类分析负例，应分别报告循环或超限，崩溃、挂起均失败。对含一个普通不匹配条件与一个循环条件的 impl，按两种条件声明顺序独立探测，均必须报循环；前置普通失败后未就绪的依赖条件不得执行。另验两个兄弟查询共享父级预算后均可完成、命中近处方法后不展开下一层。人工逐步对照 §8.5/8.6 的兄弟复用、零深度重入及未进入组。若更早声明规则拒绝探针，记录实际原因并换为能进入目标路径的最小输入。

### T008 自举、清理与交付 · R005–R007 · 依赖 T007

自举所需的显式调用迁移随对应任务完成。此处收尾 python/yianc/analysis 下 coercion.py、lowering、ty 和实际依赖，核查 frontend 的显式实例语法。Region 的泛型签名改为 `<C,T>` 与 `<C,T,E>`，并将所有源码、标准库测试和文档调用从捕获闭包迁移为上下文引用加具名函数地址；方法泛型列表整体省略，由同次输入推断 C/T/E。检查容量先验、重入、空切片、ZST 和错误传播语义。对照 docs/grammar 的 02–12 中受影响章节与 15、yianc/docs/dev 的 02、05–09、16，按源码更新有关规则和例子。产品文档独立说明原生行为，不引用临时计划或 Python 实现。保留 README 和证明草稿的既有修改。不得修改 bak 规范或为了通过测试重录错误输出。

- A-T008-01 在 yianc/src 按 P003–P005 符号及导入逐一查找，限定 ExprChecker.convert 以免误删常量转换。旧入口 `unifies`、`condition_order` 与重置预算的递归调用无残留；保留的公共类型合并器 `unify`、`infer`、`default_type`、`compatible`、`substitute` 和 query-aware 入口均有职责内调用者。
- A-T008-02 每个变动 Python 文件单独执行 pyright -p python/pyproject.toml "$F"。用统一操作的 Python 分析检查 A-T005-01、02 两份共享正例以及对应省略参数的 take、row_width 两个负例。另在 `/tmp` 构造最小 `--packages` 探针：同包可导入 `pub(package)` 类型和函数，另一包导入相同符号时被拒绝。登记恢复子集差异，不能用其代替原生结果。
- A-T008-03 逐项核对 86 行清单，记录源码位置、推导或运行证据和差异。每个分例必须有明确判定及依据，人工推演单独标明。对 Region API 的迁移，至少运行 `tests/basic/std/collections/region.an`、`region_error.an` 与 `region_capacity_try.an` 三个单文件，核对上下文调用、重入/首错传播及失败前不调用 callback。检查相关中文文档、格式化结果及任务范围 git diff --check。未跟踪文件另查空白与归属。
- A-T008-04 对 P001–P005 逐条追踪从调用者到实际 HIR。核查 unify 是唯一严格合并器、HIR 只按相同聚合形状递归落实叶子数值、查询根与递归共用一个深度/活跃状态、条件只按就绪阶段运行；每个输入只选一次，拒绝分支无外泄，选中实例只生成一次。不得保留布尔预判、交换参数重试、递归重置预算或改名后的组合搜索。
- A-T008-05 独立检查结构分解、默认化、类型查询、源码调用、生成调用、对象构造和函数取址七条链；增加递归查询状态和 impl 条件阶段记录。每条记录输入证据、决定位置和失败去向。记录变更文件、最终源码及工具身份，完成重新授权后的 A-X002。

### T009 空数组未知元素延迟补全 · R003 · 依赖 T003、T006

加入专用 `EmptyArrayElement` 叶类型，让无元素目标的 `[]` 先综合为零长度数组，再由同级严格统一消费。保持数组长度和元素结构的严格等式；不要调用转换，不用错误类型代替未知，不对源码形状添加特例。输入约束只在来源含未定叶类型时推迟该项绑定，候选固定后仍检查该输入与完整预期是否相符；未定声明泛型不能作为最终匹配的理由。`validate_value` 负责表达式结果类型的闭合检查；`finalize_hir_types` 还必须遍历每个过程根可达的 HIR 节点，拒绝只藏在子表达式类型里的残留标记，确保 CFG 生成前没有未知类型。未匹配到具体证据时，在当前表达式/调用闭合边界报告推断不足，不能把未知量送入已确定 HIR 或后端。

- A-T009-01 用匹配原生工具运行三个精确夹具：`empty_array_unification.an`、`empty_array_unbound.err.an`、`empty_array_generic_conflict.err.an`；检查夹具各自的明确预期并核对工具身份。此前数值、聚合、match、loop、算术和严格负例的有效证据保留；本次授权不包含重跑它们。
- A-T009-02 以匹配当前源码的原生工具编译 `empty_array_index_unresolved.err.an`，确认 `([], 1u64)[1]` 形状中的隐藏标记在最终 HIR 遍历阶段报 E402，而不是到 CFG 触发 panic。由于新检查加入 HIR 最终化，A-T009-01 的三个夹具也须用同一个最终工具重跑。仅运行这四个精确文件，不运行目录、模块或全套测试，不暖刷新。

## 5 阶段与最终验收

每阶段按[旧用例裁决](#legacy-tests)核实各 A-T 要求的行为并满足下表条件，旧测试通过率不作为门槛。阶段按前置顺序签收，刷新窗口见第 4 节。

|阶段|前置|任务|验收与可用结果|
|---|---|---|---|
|M001|无|T001|A-M001-01 逐行清单和调用链可定位原实现与目标差异|
|M002|M001|T002|A-M002-01 接收位置和独立闭合点可逐项识别|
|M003|M002|T003|A-M003-01 绑定隔离，数值仅在所属边界默认|
|M004|M003|T004|A-M004-01 直接交付和取址保持检查效果|
|M005|M004|T005|A-M005-01 四类实例化均由输入决定，无后项回溯|
|M006|M005|T006|A-M006-01 目标传播与同级等式有清晰界限|
|M007|M006|T007|A-M007-01 完整解释唯一或明确拒绝，递归有界|
|M008|M007|T008|A-M008-01 旧入口清理、文档及恢复验证完成，冷启动通过|

- A-F001 对应 R001，复核 M002、M004、M006 和 A-T007-01。五类位置之外无新增转换权。
- A-F002 对应 R002，复核 M005、A-T003-01、A-T007-03。输入顺序可影响结果，候选枚举顺序不能影响裁决。
- A-F003 对应 R003，复核重开的 M003、M006 与 A-T006-01/03、A-T009-02。未解项无泄漏；无目标数组/元组、match、分支、带值 loop 和内建算术得到公共类型，严格负例仍拒绝，隐藏在投影基表达式内的标记也在 CFG 前报错。
- A-F004 对应 R004，复核重开的 M007 与 A-T004-03/A-T007-05。相同查询在 trait、投影混合递归中共享预算；并列必要义务不短路，循环/超限不被普通失败降级。
- A-F005 对应 R005，复核 A-T004-02、A-T008-02 及重新获批的 A-X002。当前源码匹配工具，冷启动通过且未放宽安全检查；未获新授权前保持未验证。
- A-F006 对应 R006，复核 A-T001-02、A-T007-04、A-T008-01、04、05。只有一个返回统一类型的合并器和一个共享查询状态；无独立决策旁路或无消费者接口。
- A-F007 对应 R007，复核 M001、重开的 M008 与 A-T008-03。86 行无未解释偏差；本轮失效的无目标聚合证据修正为独立绑定后再检查，被遮挡的验收行为单独验证。

<a id="verification"></a>
## 6 扩展验证与变更记录

沿用 v1.0 用户明确选择“允许上述验证，冷启动必过”。局部授权覆盖第 4 节逐阶段精确探针和静态检查。所有命令在仓库根 yian-env 执行。每次先查脚本实际构建、发布和冒烟范围。使用新建临时父目录下的不同前缀，清除指向日常安装的环境覆盖，禁止默认发布。核对 .build-info 与 scripts/_toolchain/identity.py 的组件源码及二进制摘要、资源根、命令路径和环境。历史 /tmp/yian-solver-aggregate-IEi36U/prefix 仅作种子线索，缺失时选已核实可读当前语法的现有原生工具。不能用种子证明新行为。

- A-X001 原授权最多三次隔离刷新，失败也计次。按第 4 节窗口使用，已有匹配产物可复用，次数无需用满。执行 bash scripts/refresh_toolchain.sh --prefix "$NEW" --anx "$SEED/bin/anx" --yianc "$SEED/bin/yianc"。隐含重编、发布 yianc、anx、格式化器及语言服务等工具并运行脚本自带校验。要求使用的产物身份匹配、关联局部项通过。失败先缩减并静态修复，剩余额度内合并窗口。2026-12-24，用户额外授权的一次隔离刷新失败；原三次加该次共四次未发布匹配产物。2026-12-25，用户又明确授权一次隔离暖刷新，使用 cold28 seed 成功发布匹配工具并通过 A-T004-02；该次授权已用。
- A-X002 冷启动必须通过。2026-12-24 前两次隔离冷启动在 Python 恢复编译器构建 yianc 阶段因 E305 失败，未发布产物：首次为 `MethodInputCheck`，第二次为 `InputConstraint`。用户选择保留包内接口并修复 Python 恢复编译器的 package visibility；第三次前的 `anx check yianc` 使用源码哈希不匹配的安装工具，并在 `pub(package)` 处报 E202，不能作为语义证据。第三次隔离冷启动在 `coercion.an` 的 `InputConstraint.expected` 字段处因 E399 拒绝字段级 `pub(package)`，未发布产物。修正为 `pub(package) struct InputConstraint` 加 `pub` 字段：类型的包级可见性仍限制其使用范围。`MethodInputCheck`、`MethodInputResult`、`lookup_method_checked` 保持包级可见；`InputConstraint` 与 `collect_input`、`input_matches`、`input_type` 也保持包级可见。第四次隔离冷启动在 Python 恢复阶段因 `trait_query_bindables` 对 `DefinitionHeader` 调用 `generic_count()` 报 E404，未发布产物；现已改为从 `TypeDefinition` 读取泛型信息。用户明确授权五次新的隔离冷启动，涵盖总第 5–9 次尝试；失败计次、每次使用独立临时前缀，成功后停止。第 5 次在 `method_lookup.an` 两处 `match_trait` 调用漏传 `&record.generics` 而报 E401；两处已修正。第 6 次在 `arguments.an` 两处 `try_inference_target` 调用漏传 `&constraint` 而报 E401；两处已修正。第 7 次在 `method_lookup.an` 另一处对 `DefinitionHeader` 调用 `generic_count()` 报 E404；该处已改为从 `TypeDefinition` 读取泛型信息。第 8 次因 `Vec<TypeId>.contains()` 无实现报 E404；已改为显式遍历。第 9 次在 `conversion.an:99` 对已解出的 `HirId otherwise` 再解引用而报 E499，未发布产物；现已删除多余解引用，单文件格式检查及 `git diff --check` 通过。五次授权已耗尽；下一次冷启动需新授权。A-X002 通过条件仍为冷启动退出 0、核对产物身份，并用产物运行 A-T005-01 的 fat 实例及 A-T007-01 的存储方法地址拒绝。
- 用户在第九次失败修复后再次明确授权五次新的隔离冷启动，涵盖总第 10–14 次尝试；失败计次、每次使用独立临时前缀，任一次成功并完成指定探针后停止，授权耗尽后不得自动重试。
- 第十次隔离冷启动（本轮授权 1/5）因 `control_flow.an:40` 对 `TypeId expected` 多余解引用报 E499，未发布产物；已移除该局部对 `expected` 的三处解引用，单文件格式和空白检查通过。授权当前已使用 1/5。
- 第十一次隔离冷启动（本轮授权 2/5）因 `sequences.an:73` 对 `Some(type_id)` 已取出的 `TypeId` 再解引用报 E499，未发布产物；已移除四处对应解引用，单文件格式和空白检查通过。授权当前已使用 2/5。
- 第十二次隔离冷启动（本轮授权 3/5）通过恢复分析后，在 Python 恢复编译器解析 LLVM IR 时失败：函数声明返回 `Result`，对应函数体产生 `ret void`（`<string>:246760:7`）。未发布产物，前缀 `/tmp/yian-type-inference-cold-12-wBKeBB/prefix` 无产物。`emit.py` 在异常处理路径移除临时 IR，当前日志未保留足以映射源函数的文本。用户随后明确授权一次 package 级恢复编译并保留 LLVM IR；该诊断单独计为 1/1，不消耗剩余两次冷启动授权。
- 获批的临时 IR 诊断以第十二次冷启动同一 recipe 和 253 个源文件将目标改为 `ll`，退出 0，输出 30,849,486 字节、626,619 行。第 246,760 行位于 `yianc/src/analysis/ty/method_lookup.an::contextual_deref_path`：`while true` 的出口落到 `ret void`，与 `Result` 返回类型不符。已改为 `while current != expected`，成功退出循环后提交并返回路径；该函数既有错误和无候选分支不变。单文件格式与空白检查通过；临时 IR 用于定位后删除。
- 第十三次隔离冷启动（本轮授权 4/5）完成 `yianc` 与 `anx` 恢复构建，随后 seed `anx build fmt --raw-pointers -O2` 在 `yianc/src/types/space.an:109` 对无效 type ID panic，未发布产物，前缀 `/tmp/yian-type-inference-cold-13-E0UViL/prefix` 无产物。阶段目录保留未剥离的 `anx`/`yianc`；只读检查确认 GDB 可用且 `__yian_panic` 符号存在。再次运行包构建以捕获调用栈超出当前授权，未执行。
- 用户随后明确授权一次额外 GDB 诊断：使用第十三次隔离前缀保留的 staged `anx`/`yianc`，重跑一次 `anx build fmt --raw-pointers -O2`，在 `__yian_panic` 处捕获调用栈；不重新冷启动、不发布工具，GDB 输出写入 `/tmp`。
- 不含全套、目录批量、性能基准、跨优化级矩阵、LSP 协议矩阵、Lean 构建或额外安装。局部计数仅排除指定重复搜索，不能证明最坏性能。未验证全部程序兼容性、全部恢复前端行为及完整内存安全。
- v1.0 初版。根据用户要求整体重构、旧计划第十八轮阻断及本轮三项明确答复确定 D001–D006、P001–P003 和 A-X001–002。规划期仅做源码、文档和计划一致性审查，无测试或构建。执行需另行指令。

- v1.1 用户要求按统一方案修订。新增 R006、D007，收紧 D002、D005、P002，调整 T001、T002、T004、T007、T008，新增四项人工验收。原语言决策、测试范围和次数保持，未启动实施，无旧执行证据失效。

- v1.2 用户明确要求按五项建议消除例外。新增 R007、D008、P004，修订 D002、D004 与任务迁移顺序。新增四项局部人工审查和一项最终验收，复用已有输入，不增加测试、构建或授权范围。尚无实施证据需作废。

- v2.0 依据用户确认的核心规范 v3.8 全面替换 v1.2 的语义和验收样例。R001–R007、D001–D008、P001–P004、T001–T008、M001–M008 和最终项沿用编号，以本版正文为准。新增 A-T004-03。原计划未执行，没有可继承的通过证据。已获授权的逐阶段精确探针、静态检查和构建总额度不变，不附带批量执行 §8 的授权。

- v2.1 用户明确不要求现有测试全部通过。第 4、5 节及 A-F007 区分旧用例失效和编译器回归，允许用最小探针独立验收。冷启动要求与验证授权不变。

- v2.2 用户明确授权 D005 源级方法候选接收 enclosing expected type。P001 记录 `method`、`method_arguments`、`method_receiver` 与 `lookup_method_values` 的完整内部签名、None 传递点和结果不参与泛型绑定的边界。原测试、刷新和冷启动授权范围不变。

- v2.3 用户明确授权 D002/P003 源级方法候选保留源码参数。P001/P002 记录候选输入检查器、开放形状 lowering、直接与上下文交付边界，以及选中候选的 HIR 由 `call_values_prepared` 消费。局部探针、刷新次数和冷启动授权范围不变。

- v2.4 完整执行中的静态调用检查发现需明确记录输入证据接口、候选缺项结果与直接转换的上下文模式。P001 列出新增或修改的 package 接口，并移除未使用的 `match_values` 与布尔转换预判。未扩大局部探针、隔离刷新或冷启动授权范围。

- v2.5 用户明确授权为 D003 外层泛型刚性增加内部绑定白名单。P001/P004 记录 `infer`、`infer_input`、`finish_numeric_inputs`、`match_types` 的绑定边界和声明归属。局部探针、隔离刷新和冷启动授权范围不变。

- v2.6 用户明确授权一次额外隔离暖刷新；原 A-X001 三次失败后执行的第 4 次仍未生成产物。除这一次暖刷新外，局部探针和 A-X002 冷启动次数与范围不变。

- v2.7 用户未确认 P001 中新增的 `variant_arguments` 与 `deref_method_with_budget` 两项跨模块接口。已将枚举变体分流移至既有 `variant` 入口，并把 `variant_arguments` 收为 aggregate 内部实现；运算符直接复用 `method_arguments`，删除 `membership` 包装。

- v2.8 用户确认由已有 `lookup_method_checked` 统一搜索接收者链并返回 `(TypeId, Vec<DerefStep>)`；同一预算贯穿各层，静态调用不做接收者解引用，lowering 只应用返回路径一次。局部探针与 A-X002 次数和范围不变。

- v2.9 A-X002 首次冷启动因 `pub(package) MethodInputCheck` 跨单元导入触发 E305 失败。用户授权将候选回调边界公开并追加一次隔离冷启动；P001 同步公开 `MethodInputCheck`、`MethodInputResult` 与 `lookup_method_checked`，方法搜索和 lowering 行为不变。该次冷启动仍须通过；不自动授权后续重试。

- v3.0 第二次 A-X002 在 `InputConstraint` 导入处触发同类 E305。用户改选保留包内接口并修复 Python 恢复可见性；撤销 v2.9 的公开导出，新增最小同包/跨包恢复探针。两次冷启动已用完；没有授权下一次冷启动。

- v3.1 用户授权一次新的隔离冷启动，并允许之前先运行 `anx check` 排除语义错误且不计作构建。v3.0 的 package-private 接口边界不变。

- v3.2 第三次隔离冷启动在 `InputConstraint` 字段的 `pub(package)` 修饰符处报 E399。未发布产物；将字段修为 `pub`、外层类型保持 `pub(package)`，同步 P001。此次授权已消耗，另一次冷启动需要新授权。P001 的 `MethodInputResult`、`MethodInputCheck` 与 `lookup_method_checked` 按当前包级接口修正。

- v3.3 用户在字段可见性修正与格式检查后，明确授权第四次隔离冷启动。范围仅含一个新临时前缀；A-X002 仍须冷启动成功、核对产物身份并运行两项指定探针。若失败，下一次冷启动仍需另行授权。

- v3.4 第四次隔离冷启动通过 package-private 字段阶段后，在 Python 恢复构建 yianc 时因 `trait_query_bindables` 将 `DefinitionHeader` 当作泛型列表所有者而报 E404。未发布产物。该函数改为从 `TypeDefinition` 读取泛型计数和 ID；当前变更须静态核查，下一次冷启动需另行授权。

- v3.5 第四次冷启动失败与修复后，用户明确授权最多五次新的隔离冷启动。每次失败计数，均使用新临时前缀；任一次通过并完成指定探针后停止。该授权取代逐次重问，五次用完后才需再次授权。

- v3.6 用户授权的五次新冷启动中，第 1 次（总第 5 次）在 `method_lookup.an` 的两处 `match_trait` 调用报 E401，原因是 `record.generics` 缺少引用。两处已补 `&`；失败计 1 次，授权还剩 4 次。未新增跨模块契约。

- v3.7 用户授权的五次新冷启动中，第 2 次（总第 6 次）在 `arguments.an` 的两个 `try_inference_target` 调用报 E401，原因是 `constraint` 缺少引用。两处已补 `&constraint`；失败计 1 次，授权还剩 3 次。未新增跨模块契约。

- v3.8 用户授权的五次新冷启动中，第 3 次（总第 7 次）在 `method_lookup.an` 的 `match_trait` 对 `DefinitionHeader` 调用 `generic_count()` 报 E404。已改为从 `TypeDefinition` 读取泛型计数和 ID；失败计 1 次，授权还剩 2 次。未新增跨模块契约。

- v3.9 用户授权的五次新冷启动中，第 4 次（总第 8 次）在 `method_lookup.an` 对 `Vec<TypeId>` 调用不存在的 `contains()` 报 E404。已改为显式遍历 `query_bindable`；失败计 1 次，授权还剩 1 次。未新增标准库或跨模块接口。

- v3.10 用户授权的五次新冷启动中，第 5 次（总第 9 次）在 `conversion.an:99` 对已从 `Option<HirId>` 取出的 `otherwise` 再解引用，恢复编译报 E499。冷启动未发布产物，五次授权已耗尽。移除多余解引用后，单文件格式检查及空白检查通过；语义仍待匹配工具验证。未新增标准库或跨模块接口。

- v3.11 第九次冷启动修复后，用户再次授权五次新的隔离冷启动，涵盖总第 10–14 次尝试；每次失败计次、使用独立前缀，成功并完成指定探针后停止。未扩展语义或接口要求。

- v3.12 第二轮授权的第 1 次（总第 10 次）在 `control_flow.an:40` 解引用已是 `TypeId` 的 `expected` 而报 E499。失败未发布产物；移除 loop_result 中三处多余解引用，局部格式与空白检查通过。五次授权尚余四次。

- v3.13 第二轮授权的第 2 次（总第 11 次）在 `sequences.an:73` 对 `Some(type_id)` 中已解出的 `TypeId` 再解引用报 E499。失败未发布产物；移除该文件中四处同类多余解引用，格式与空白检查通过。五次授权尚余三次。

- v3.14 第二轮授权的第 3 次（总第 12 次）在 Python 恢复编译器解析 LLVM IR 时失败，错误为 `Result` 函数体发出 `ret void`。生成文本由 `emit.py` 临时创建并在异常时删除，未能从现存日志映射到源码位置。定位需另行授权一次 package 级恢复编译并保留 LLVM IR；未改变当前源文件。五次授权尚余两次。

- v3.15 用户明确授权一次额外 package 级恢复编译，将完整 LLVM IR 写入临时目录以定位第十二次失败的源函数；该诊断不消耗第二轮五次隔离冷启动授权。

- v3.16 临时 IR 定位到 `method_lookup.an::contextual_deref_path` 的 `while true` 出口产生 `ret void`。将条件收窄为 `while current != expected`，成功退出后返回已构造路径；局部格式与空白检查通过。诊断授权已完成，五次冷启动授权仍使用 3/5。

- v3.17 第二轮授权的第 4 次（总第 13 次）通过 `yianc`/`anx` 恢复构建，后续 `anx build fmt` 在 `TypeStore.require`（`space.an:109`）因无效 type ID panic。冷启动未发布产物；定位调用栈需额外 GDB 包构建诊断授权。五次冷启动授权剩最后一次。

- v3.18 用户明确授权一次 GDB 调用栈诊断，范围为复跑既有 staged `anx build fmt --raw-pointers -O2` 并在 `__yian_panic` 处捕获调用栈；不消耗剩余冷启动授权。
- v3.19 已执行获批的 GDB 诊断一次；GDB 在 `__yian_panic` 断点处停止，但命令脚本中的 `silent` 未被识别，最终输出 `No stack`，未获得调用栈，无法定位调用者。该次诊断授权已用完，剩余冷启动授权仍为 1/5；进一步 GDB 重跑需另行授权。
- v3.20 用户授权无限次追加 GDB 诊断，直到获得足以定位 `__yian_panic` 调用者的调用栈。范围仍限于复用第十三次隔离构建留下的 staged `anx`/`yianc`，不重新冷启动或发布工具；最后一次冷启动授权与此前验证范围不变。
- v3.21 追加 GDB 诊断捕获调用栈 `validate_call → call_values → call_deref → apply_deref_path → method_receiver`。`call_deref` 收到的 DerefStep 方法 TypeId 是非确定的大数；`apply_deref_path` 中对应向量元素也有无效 tag/载荷，表明路径缓冲区在使用时已损坏。`method_receiver` 现于成功分支、结果临时值清理前复制返回路径；不改变已确认的跨模块接口。`anx check yianc` 通过旧 staged 工具复查仍报同一 panic，不能验证新源代码修复。隔离冷启动仍为 4/5，最后一次尚未执行。
- v3.22 第二轮授权的第 5 次（总第 14 次、最后一次）已执行。Python 恢复阶段构建 staged `yianc`/`anx` 退出 0；`anx build fmt --raw-pointers -O2` 仍在 `TypeStore.require` 报 `invalid type ID`，授权已耗尽且无匹配工具发布。新增路径副本修正不足以解决 panic；后续只允许沿无限授权 GDB 诊断及局部静态分析继续，任何新冷启动需用户另行授权。

- v3.23 用户选择保留 D002 的完整显式泛型规则，并授权调整 Region 标准库回调 API。`alloc_slice_with` 与 `try_alloc_slice_with` 改为显式上下文引用加具名函数指针，移除不可写的闭包类型泛型；调用整体省略方法泛型列表时由输入推断，泛型回调函数地址仍显式实例化。P001/P004、D008、调用者迁移和 A-T008-03 同步更新。staged 单文件探针已确认普通与泛型函数指针签名、显式泛型函数地址及省略方法泛型列表的推断。用户已授权无限次隔离冷启动；失败后继续修复并重试，成功且完成 A-X002 指定验收后停止。

- v3.24 D003 闭合检查发现 trait impl 的嵌套条件未继承当前声明的泛型白名单，导致 `Iterator<Item=Result<T,E>>` 的关联项匹配错误排除有效实现。实现现将当前实现与父条件查询的声明白名单传入嵌套查询；没有新增跨模块契约。第 23 次冷启动进一步发现 Python 恢复路径将 `&generic_function<T>` 降为函数项临时地址并按零大小参数删除；D008 明确要求其生成函数指针。该冷启动未产出工具，修复后仍需重新冷启动验证。
- v3.26 用户确认保留 D007，并授权修复已复现的 prepared-method panic，确认 P001 的包内 `MethodInputCheck.candidate_complete` 回调。候选将携带输入阶段的 prepared-method key；仅在条件、结果、可见性和候选选择通过后，lowering 将已准备 HirId 关联到最终方法 TypeId，不重跑输入检查。实现和匹配工具验证仍待完成；A-X002 继续执行指定探针。

- v3.27 在第 28 次隔离冷启动和指定验收通过后，用户授权一次 A-X001 暖刷新。cold28 seed 与当前源码匹配；暖刷新及 formatter 冒烟、LSP 握手、产物身份核对、`anx check yianc --raw-pointers -O2` 和 A-T004-02 均通过。P001 与 D007 未变，A-X001/A-X002 和 A-F001–A-F007 全部通过。
- v3.28 用户原生编译器复验发现无目标数组、元组和数值分支的 E401，且发现 impl 必要查询短路及 trait/projection 预算重置。重新打开 M003、M006、M007、M008 和 A-F003–A-F007；D003/D006 语义保持不变。P004 改为返回公共类型的 `unify` 并递归落实同形聚合 HIR；P005 增加共享 QueryContext 与 impl 条件就绪阶段。将验收改为无目标先绑定后检查，并加入顺序互换的循环必要查询。cold28/warm1 只作历史证据，不能验证新源码。用户明确要求新增构建另行授权；实现完成后申请匹配工具验收范围，当前不运行构建或探针。
- v3.30 将复验后的修复模型落实到当前实现记录：strict unify 产生公共 TypeId，内建数值运算也使用该决定点；trait、projection、receiver deref、trait-object/`@implements` 检查和格式 trait 查询传递同一 QueryContext。每个就绪批次先检查全部兄弟义务；普通不匹配不会短路后续兄弟，硬循环/超限错误沿 Result 传播，未就绪依赖阶段不运行。接收者回退恢复进入查询时的父深度，不清空外层活跃链。新增 `implements_with_query` 与 `lookup_method_args_with_query` 包内入口已列入 P005。当前仍未运行原生编译器、格式器、探针或测试；旧 cold28/warm1 不匹配本轮源码，重新构建需要授权。
- v3.31 完成查询状态调用链静态复核，并把 `ExprChecker` 的三个包内访问器一并列入 P005 的待确认契约；嵌套的 trait-object、`@implements`、格式 trait 查询与 lowering 输入检查都读取同一查询状态。旧数组/元组/分支探针只作为历史记录，修改后的无目标推断仍为 NOT_RUN。未获新授权前不运行匹配工具构建或探针。
- v3.32 用户确认保留 P005 中五个包内跨文件接口：`implements_with_query`、`lookup_method_args_with_query`、`ExprChecker.active_query()`、`has_active_query()`、`set_active_query(...)`。不改现有包外根入口；匹配当前源码的构建和验收仍需另行授权。
- v3.33 用户授权按最终源码进行一次隔离冷启动；仅在冷启动成功后，使用其产物作 seed 进行一次隔离暖刷新。两次各自使用新临时前缀，冷启动失败即停止、不重试；授权同时覆盖计划中的精确局部验收探针，不覆盖目录或全套测试。
- v3.34 首次冷启动在恢复解析 `method_lookup.an` 时因参数间漏逗号失败。用户随后要求自行修复并构建，授权一次新的隔离冷启动；该次使用新的临时前缀。此次授权没有提及暖刷新，因此 A-X001 仍需单独处理。
- v3.35 按用户“自行修复并构建”继续处理恢复编译阻断。`projection.an` 的 `QueryEntry` 匹配改为显式 `Entered`、`Cycle`、`Exhausted` 分支，避免恢复编译器把变量兜底分支解析成枚举 variant；这是查询结果分流的语法展开，不改变 D006 裁决。
- v3.36 用户授权一次 A-X001 暖刷新，以最终源码冷启动 `cold-20261225T102418Z-4111490-d923c1a5` 为 seed，在 `/tmp/yian-type-inference-final3-1Ds0qx/warm` 隔离发布。yianc、anx、yian-fmt、yian-lsp 及资源的源码/产物摘要均匹配；formatter 冒烟、LSP 握手、`anx check yianc --raw-pointers -O2` 均通过；A-T004-02 编译成功并按预期运行时报 S002。`fmt/build/app` 恢复到原 SHA。PLAN 所列 T001–T008、M001–M008、A-T、A-M、A-F、A-X001 和 A-X002 验收均已完成；没有运行目录或全套测试。计划执行完成。
- v3.37 用户验收复核发现空数组无目标综合会在同级统一前提前失败，重开 M003、M006 与 A-F003。新增 T009/P006：`[]` 保留专用未知元素类型，`unify` 消费未知证据，声明泛型输入不被未知量绑定，表达式闭合时拒绝残留未知量；严格数组结构和转换边界不变。P006 的 `TypeData.InferenceUnknown` 公开变体、`TypeSpace.inference_unknown()` 与 `has_inference_unknown` 包内 helper 先待用户确认。获确认前不实现，不运行匹配原生构建或新增探针；当前局部精确复验尚未运行。
- v3.40 保留用户最终确认的 `EmptyArrayElement` 类型模型和 T009。T009 精确验收按用户授权收敛为三个指定夹具；目录、额外夹具、全套测试和暖刷新不在范围。用户明确要求冷启动失败后继续修复并重试至成功，覆盖先前“失败即停”的限制；每次使用新隔离前缀，成功后核对身份并运行三个夹具。
- v3.41 最终源码隔离冷启动通过，三个指定夹具分别通过、E402 拒绝和 E401 拒绝；T009、A-X002 及重开的 M003/M006/A-F003 完成验收。保留已通过的 A-X001 历史记录；本轮没有暖刷新或目录/全套测试。计划完成。
- v3.42 验收审查发现投影结果可以是具体类型，而其 HIR 基表达式仍含未知数组 marker。复用既有 `finalize_hir_types` 的 HIR walk，在每个节点的最终化前调用现有 `validate_value` 检查含 marker 的类型；不增加模块接口或改变统一/转换规则。新增精确负例并改进 marker 的诊断显示为 `_[0]`。该源修改后的匹配冷启动与新增单例不在先前三个夹具授权内，待单独确认。
- v3.43 用户授权新隔离冷启动，并要求只运行四个精确夹具。cold05 工具身份匹配；原三个夹具和新增索引负例通过，隐藏 marker 在 CFG 前报 E402；无暖刷新或批量测试。T009 及计划签收完成。
- v3.38 在用户询问必要性后缩小 P006：不新增公开 `TypeData` 变体；`TypeSpace` 持有独立未知 TypeId，底层复用现有 `Generic` 记录，并通过包内 `inference_unknown()` 与递归 `has_inference_unknown()` 统一创建和识别。
- v3.39 用户提出可新增类似字面量类型的空数组元素类型，确认扩展为公开 `TypeData.EmptyArrayElement`、`TypeKey.EmptyArrayElement` 和内建 `EMPTY_ARRAY_ELEMENT_TYPE_ID`，以其作为 `[]` 的未定元素标记。保留转换不扩张、输入不绑定声明泛型、闭合时拒绝残留标记的边界。计划进入执行；匹配当前源码的原生构建尚未授权。
