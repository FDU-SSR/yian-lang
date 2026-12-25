# 空数组残留类型的子表达式边界

v3.43 · COMPLETE · [详细计划](PLAN.md)

三个获授权夹具已通过。静态审查又发现，`let x = ([], 1u64)[1];` 的结果类型为 `u64`，但 `TupleAccess` HIR 仍保留整个元组作为子节点。只校验绑定结果类型不能发现元组内部空数组的未知元素；CFG 下降会遍历该元组并触发 unresolved-type panic。

## 修复模型

保留 `EmptyArrayElement` 及现有 `unify` 规则。`finalize_hir_types` 已对每个过程根调用 `walk_expr`；在其 `TypeFinalizer` 访问每个节点时，若节点类型递归包含空数组 marker，则调用现有 `validate_value` 返回 E402。检查发生在 CFG 生成之前，不增加跨模块接口，也不改变合法的数组统一。

`EmptyArrayElement` 的用户诊断显示改为 `_`，因此空数组形状显示为 `_[0]`，不暴露内部类型名。新增单个负例验证隐藏在 tuple index 基表达式中的未知类型以 E402 在分析阶段拒绝，而不是在 CFG 阶段 panic。

匹配当前源码的隔离冷启动和四个精确夹具均通过。正例运行成功，两个空数组无类型场景报 E402，泛型冲突报 E401 并显示为 `_[0]`。最终化遍历在 CFG 前拦截藏于 tuple index 基表达式中的未知数组标记。未运行暖刷新、目录测试或全套测试。
