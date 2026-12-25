# 类型推断重构进度

v3.71 · COMPLETE

v3.60 曾完成 M003/M006/M007/M008 与 A-F003–A-F007 的最终源码复核和计划内精确探针。无目标数值分支、嵌套数组、混合元组数组、match、带值 loop 和内建运算当时均通过；`unify` 返回公共类型并递归处理同形数组/元组。空数组无证据时拒绝的历史验收结论已被本次用户复验修正：它不覆盖同级严格等式提供证据的情况。其余先前结论保留原证据，按新反例重开 M003、M006 与 A-F003。

此前源码复核确认候选内 trait 查询共享 QueryContext，恢复工具的冷启动、暖刷新和身份核对均通过。那些构建证据匹配 v3.60 源码；本次修复如获授权，将需要新的匹配工具。已有格式和空白检查记录不因本轮计划改动失效。

### 空数组未知元素复验缺口（2026-12-25）

用户以匹配当前源码的原生编译器复验后确认，上述“无目标空数组按预期拒绝”的结论不符合核心规范：如果同一严格等式边界存在具体同级类型，`[[], row]`、`[row, []]` 和 `if true { [] } else { row }` 应分别推得 `u64[0][2]`、`u64[0][2]` 与 `u64[0]`。原生复验中三者均 E499。`same([], row)` 通过且 `same([], 1u64)` 拒绝，表明缺口是数组/控制流综合早于统一闭合未知元素。

计划更新为 v3.39，新增 P006/T009，并重开 M003、M006、A-F003。用户确认新增类似字面量类型的公开 `TypeData.EmptyArrayElement`、`TypeKey.EmptyArrayElement` 与内建 ID；该标记只代表空数组元素未知。它不作为声明泛型绑定证据，不扩大转换，闭合时仍须拒绝残留标记。P006/T009 的实现、最小夹具和相关中文文档已完成，工作区及索引空白检查通过；尚未运行 formatter、编译器或语义探针。此前数值统一、trait 查询、递归预算和资源清理通过证据保留，但不覆盖空数组新反例。匹配源码的原生构建仍待单独授权。

### 最终格式化源码冷启动及复核（2026-12-25）

- **冷启动：** 以新前缀 `/tmp/yian-type-inference-final3-1Ds0qx/cold` 执行隔离 `scripts/bootstrap_toolchain.sh`，记录 ID `cold-20261225T102418Z-4111490-d923c1a5`，退出 0。Python 恢复、raw `yianc`/`anx`、formatter seed、formatter smoke、隔离发布均完成；原有 `fmt/build/app` 已恢复且 SHA-256 与原值 `17e64a76bdef27f9eac68ac21878cee8a754e1a7d70c48341d00ac2bec984dff` 一致。
- **身份：** `validate_install` 确认 yianc、anx、yian-fmt 和资源源码/产物身份匹配。产物摘要：yianc `030589a710bf1ddf273e8b54aa59eedb73b880e909d7427f90ee12b7f8b4c66c`；anx `02b4694824a89a556208d3e8d18415f69fe2aa0f3df11868f4d98b4cd51376d7`；yian-fmt `3cf02cf8838961db46abb5325883a790f6b1781dabc1ec1ef100adf0a701cc5d`；资源 `9d6a0d9d21f75bd7cf3f02e374621751c65de38d3d2ca0dd6bb2dba4d015ba3f`。
- **格式和静态检查：** 最终匹配 formatter 对本次 48 个改动 `.an` 文件报告 0 个需格式化；工作区和索引的 `git diff --check` 均通过。最终冷启动的 yianc 产物 SHA 与先前完整局部探针所用 final2 工具相同；final3 进一步确认该产物与格式化后的最终源码身份一致。
- **最终工具局部探针：** 数值和聚合的无目标正例、严格负例、方法输入顺序及结果筛选、trait 查询顺序不变性、投影循环/超限、依赖阶段跳过、兄弟查询和近层命中停止均通过。one-past 安全用例编译后按预期运行失败并报 S002；不把预期运行失败记为分析失败。没有运行目录、模块、全套测试或暖刷新。
- **边界：** 此冷启动记录完成时，A-X001 暖刷新尚未执行；后续用户授权及暖刷新结果见紧接的 A-X001 记录。

### A-X001 暖刷新（2026-12-25，用户授权一次，完成）

- **命令与范围：** `env -u YIAN_ROOT -u YIANC -u YIAN_FMT -u PREFIX conda run --no-capture-output -n yian-env bash scripts/refresh_toolchain.sh --prefix /tmp/yian-type-inference-final3-1Ds0qx/warm --anx /tmp/yian-type-inference-final3-1Ds0qx/cold/bin/anx --yianc /tmp/yian-type-inference-final3-1Ds0qx/cold/bin/yianc`，退出 0。新前缀执行前不存在且不是符号链接。一次构建并隔离发布 yianc、anx、yian-fmt、yian-lsp 与共享资源，无重试。
- **脚本冒烟：** formatter stdin 输出与预期相同且 stderr 为空；LSP initialize、shutdown 握手通过。
- **身份：** `validate_install` 和独立 LSP 检查确认四个组件 source/artifact SHA-256 均与当前 checkout 和安装记录匹配；资源 source/artifact 摘要匹配。冷 seed 的 anx/yianc 摘要与 warm `.build-info` seed 摘要匹配。
- **局部验收：** warm 工具 `anx check yianc --raw-pointers -O2` 退出 0。A-T004-02 的 `conversion_one_past_slice.an` 编译退出 0、运行退出 1，并报告 S002。
- **保全与范围：** 仓库 `fmt/build/app` 恢复后 SHA-256 为原值 `17e64a76bdef27f9eac68ac21878cee8a754e1a7d70c48341d00ac2bec984dff`。没有运行目录、模块、全套回归或额外构建。

### P006/T009 空数组实现（2026-12-25）

- **实现：** 按用户确认增加 `TypeData.EmptyArrayElement`、`TypeKey.EmptyArrayElement` 和固定内建 ID。`[]` 无元素目标时保留该标记；`unify` 在同形数组/元组/控制流结构中把标记与具体类型合并。输入推断不使用含标记的类型绑定声明泛型，`validate_value` 在局部声明、丢弃表达式、返回值、match 输入和过程根边界递归拒绝残留标记；CFG 类型契约也把标记列为未解析类型。
- **夹具和文档：** 新增 `empty_array_unification.an`，先独立绑定后用下一语句检查 `[[], row]`、`[row, []]`、if 汇合与 `same([], row)`；另加 `empty_array_unbound.err.an` 和 `empty_array_generic_conflict.err.an`。已更新类型系统 grammar 与 lowering/type-system 开发文档。
- **已执行检查：** 本次工作区和索引 `git diff --check` 退出 0。现有冷/暖工具早于此源码变化，不能作为证据。
- **验证边界：** T009 已实现但未验证。一次新授权的隔离冷启动失败，细节见下条；未运行 formatter 或夹具，也没有重试、暖刷新、目录测试或全套测试。

### A-X002 第一次空数组修复冷启动（2026-12-25，新授权 1/1，失败即停）

- **授权与环境：** 用户授权一次匹配当前源码的隔离冷启动；成功后只运行 `empty_array_unification.an`、`empty_array_unbound.err.an` 与 `empty_array_generic_conflict.err.an`，并核对工具身份。`yian-env` 的 Python 3.12.3、llvmlite 0.49.0 与 LLVM 工具 22.1.8 预检通过。
- **命令与结果：** `conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-empty-cold-20261225-01/prefix --python python` 退出 1。Python 恢复编译器构建 `yianc` 时，`yianc/src/identity/types.an:44` 的 `encode_type` 报 E504：`TypeData` 匹配缺少 `EmptyArrayElement`。失败记录目录为 `build/toolchain-workflows/cold-20261225T121238Z-4158742-5497484b`；未发布工具，目标 prefix 不存在。
- **停止与保全：** 按“失败即停”未修改源代码、未重试、未运行三个夹具。仓库 `fmt/build/app` SHA-256 与备份均为 `17e64a76bdef27f9eac68ac21878cee8a754e1a7d70c48341d00ac2bec984dff`，保持原样。

### A-X002 继续修复授权（2026-12-25）

- **授权变更：** 用户明确要求不再因冷启动失败停止，继续修复直到完成；原“失败即停”的限制由此指令替代。继续使用隔离前缀，不覆盖日常安装；每次保留失败记录并先修复再重跑。
- **当前修复：** 在 `identity/types.an::encode_type` 增加 `EmptyArrayElement` 的稳定身份 tag `empty-array-element;`，消除上次 E504 穷尽匹配错误。工作区与索引 `git diff --check` 通过。
- **下一步：** 使用新的 `/tmp` prefix 执行冷启动；成功后核对 `.build-info` 身份，使用产物运行 T009 三个精确夹具。未启动暖刷新或目录/全套测试。

### 冷启动初次失败与修复记录（2026-12-25，历史）

- **授权与命令：** 用户授权一次隔离冷启动；只有成功时才以 cold 产物为 seed 执行一次隔离暖刷新。执行 `conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-final-AuabKq/cold --python python`。Python 3.12.3、llvmlite 0.49.0、LLVM/clang/llvm-ar 22 预检通过。
- **结果：** 命令退出 1，阶段为 `build-yianc-python-recovery`。`yianc/src/analysis/ty/method_lookup.an:67` 报 E202：期望函数体左花括号，却读到参数名 `query`。源码显示 `description: str)` 后下一行直接是 `query: QueryContext&`，疑似缺少参数分隔逗号。失败日志：`build/toolchain-workflows/cold-20261225T085325Z-4079956-5ce4452d/commands.jsonl`。恢复分析阶段失败，未发布 cold 工具，cold 前缀不存在。
- **停止与保全：** 当前授权的一次冷启动已消耗；按“失败即停止，不重试”未执行暖刷新或局部探针。现存 `fmt/build/app` 已从 `/tmp/yian-type-inference-final-AuabKq/fmt-build-app.backup` 恢复，SHA-256 与原值 `17e64a76bdef27f9eac68ac21878cee8a754e1a7d70c48341d00ac2bec984dff` 一致。A-X002 保持 BLOCKED；A-X001 仍未执行。

### 修正后第二次冷启动授权（2026-12-25）

- **授权：** 用户在首次冷启动语法失败后要求自行修复并构建。此次授权只用于一次新隔离冷启动；不据此启动 A-X001 暖刷新。
- **修复：** `method_lookup.an::select_candidate` 的 `description: str` 参数后补充逗号，使 `query: QueryContext&` 成为同一参数列表的下一项。尚未以原生工具验证。
- **临时路径与保护：** 新前缀 `/tmp/yian-type-inference-rebuild-GSeS9H/cold` 执行前不存在且不是符号链接。现存 `fmt/build/app` 已备份至 `/tmp/yian-type-inference-rebuild-GSeS9H/fmt-build-app.backup`，SHA-256 与原值一致。命令为 `conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-rebuild-GSeS9H/cold --python python`。
- **预期：** Python 恢复分析、raw yianc/anx 构建、formatter 构建与 smoke、身份记录和隔离发布全部成功；任何失败均停止并记录，不重试。

### 第二次冷启动的失败与修复（2026-12-25）

- **实际结果：** 对 `/tmp/yian-type-inference-rebuild-GSeS9H/cold` 的冷启动退出 1，恢复分析在 `yianc/src/analysis/ty/projection.an:215` 报 E301：`entry` 被当作未知 enum variant。日志在 `build/toolchain-workflows/cold-20261225T091403Z-4084741-a20e5abc/commands.jsonl`；失败发生在发布前，cold 前缀不存在。
- **修复：** 四个 QueryEntry 匹配点改为显式处理 `Cycle` 与 `Exhausted`；`replace_query` 的不可达 `Exhausted` 分支作为内部不变量 panic。`rg` 未发现 query 相关 enum 匹配残留变量 catch-all；`git diff --check` 通过。
- **继续构建：** 用户随后要求自行修复并构建。新隔离前缀 `/tmp/yian-type-inference-rebuild2-Te8flY/cold` 执行前不存在且不是符号链接；命令为 `conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-rebuild2-Te8flY/cold --python python`。现存 `fmt/build/app` 原哈希已在该临时目录备份。A-X001 暖刷新仍未运行。

### 第三次冷启动的失败与修复（2026-12-25）

- **实际结果：** 对 `/tmp/yian-type-inference-rebuild2-Te8flY/cold` 的冷启动退出 1，恢复分析在 `yianc/src/analysis/ty/trait_solver.an:446` 报 E401：`contains_condition_index` 需要 `Vec<u64>&`，调用传入 `Vec<u64>`。日志在 `build/toolchain-workflows/cold-20261225T091818Z-4086113-3b2cc9a8/commands.jsonl`；失败发生在发布前，cold 前缀不存在。
- **修复：** 调用已改传 `&frontier`。本处任务范围 `git diff --check` 通过；未运行编译或探针以外的操作。
- **继续构建：** 用户“自行修复并构建”的指令仍在执行中；下一次使用独立新前缀。`fmt/build/app` 未被本次失败覆盖，原 SHA-256 保持不变。

### 当前源码构建授权（2026-12-25）

- **授权范围：** 用户先授权一次 `scripts/bootstrap_toolchain.sh` 隔离冷启动；成功后一次 `scripts/refresh_toolchain.sh` 隔离暖刷新，cold 产物作为 warm seed。首次冷启动失败后，用户另行要求自行修复并构建；此后逐次使用新隔离前缀继续冷启动。此指令不触发暖刷新。原授权还覆盖本计划的精确局部验收探针；不含目录、模块、全套测试或性能测试。
- **临时路径：** `/tmp/yian-type-inference-final-AuabKq/cold` 与 `/tmp/yian-type-inference-final-AuabKq/warm`，执行前均确认不存在且不是符号链接；不触碰日常安装前缀。
- **脚本影响：** cold 通过 Python 恢复编译器生成 raw `yianc`/`anx`，再用 seed `anx` 构建 raw `yian-fmt`，运行帮助和 formatter stdin 检查，核对源快照后发布到 cold 前缀；它会写仓库 `build/toolchain-workflows` 和 `fmt/build/app`。暖刷新用 cold seed 构建 raw/O2 的 yianc、anx、formatter、LSP，运行 formatter smoke 与 LSP handshake，再发布到 warm 前缀；其 `build/app` 先备份后恢复。现存 `fmt/build/app` 的 SHA-256 为 `17e64a76bdef27f9eac68ac21878cee8a754e1a7d70c48341d00ac2bec984dff`，已在 `/tmp/yian-type-inference-final-AuabKq/fmt-build-app.backup` 保存，冷启动后恢复并核验。
- **预期：** 每项构建退出 0，`.build-info` 中组件和资源源码哈希匹配当前 checkout，二进制哈希匹配产物；cold 和 warm 的局部验收分别使用对应前缀。任何阶段失败都保留准确日志与前缀，不自动重试。

### 第四次修复后冷启动（2026-12-25）

- **实际结果：** `/tmp/yian-type-inference-rebuild3-7z5zp8/cold` 的冷启动退出 1。运行记录 `build/toolchain-workflows/cold-20261225T091922Z-4086559-9878c982/commands.jsonl` 只保留了命令和退出码，没有诊断正文；失败在 `build-yianc-python-recovery`，没有发布 cold 工具。此轮未据不完整输出猜测修改源码。
- **保全：** `fmt/build/app` SHA-256 仍为 `17e64a76bdef27f9eac68ac21878cee8a754e1a7d70c48341d00ac2bec984dff`。

### 第五次修复后冷启动失败与修正（2026-12-25）

- **实际结果：** 新前缀 `/tmp/yian-type-inference-rebuild4-gI1imx/cold` 的冷启动退出 1。完整输出保存在 `/tmp/yian-type-inference-rebuild4-gI1imx/cold.log`；恢复分析在 `yianc/src/analysis/ty/impl_check.an:186` 报 E404：`HashMap<TypeId, TypeId>&` 上的 `get` 方法调用不匹配。运行记录为 `build/toolchain-workflows/cold-20261225T092155Z-4087403-bf905bf0/commands.jsonl`，发布前失败。
- **修正：** `condition_inputs_bound` 现在以 `substitutions.contains(&*parameter)` 检查键是否存在，符合 `HashMap.contains(K&)` 接口；不读取也不需要映射值。改动后任务范围 `git diff --check` 通过。`fmt/build/app` 与原 SHA-256 一致。
- **下一步：** 用户“自行修复并构建”仍在执行；用新隔离前缀重做冷启动并保存完整输出。成功后先核对产物身份和执行精确局部探针；暖刷新不在本次续行授权中。

### 第六次修复后冷启动失败与修正（2026-12-25）

- **实际结果：** 新前缀 `/tmp/yian-type-inference-rebuild5-IxbERY/cold` 的冷启动退出 1。完整输出保存在 `/tmp/yian-type-inference-rebuild5-IxbERY/cold.log`；恢复分析在 `yianc/src/analysis/ty/trait_solver.an:103` 报 E401：`same_query` 需要 `QueryKind&`，活动列表索引传入值。运行记录为 `build/toolchain-workflows/cold-20261225T092500Z-4088667-4ed67ab3/commands.jsonl`，发布前失败。
- **修正：** `replace_query` 现在调用 `same_query(&query.active[index], &kind)`；`enter_query` 的 range 迭代已有引用，不需改动。任务范围 `git diff --check` 通过，`fmt/build/app` 保持原 SHA-256。
- **下一步：** 使用新隔离前缀继续冷启动；成功后再做身份复核和精确局部验收，暖刷新仍未获续行授权。

### 第七次修复后冷启动失败与修正（2026-12-25）

- **实际结果：** 新前缀 `/tmp/yian-type-inference-rebuild6-dQKv5y/cold` 的冷启动退出 1。完整输出保存在 `/tmp/yian-type-inference-rebuild6-dQKv5y/cold.log`；恢复分析在 `yianc/src/analysis/ty/impl_check.an:223` 报 E401：`contains_index` 需要 `Vec<u64>&`，`ordered` 按值传入。运行记录为 `build/toolchain-workflows/cold-20261225T092613Z-4089226-8ce6aafe/commands.jsonl`，发布前失败。
- **修正：** `condition_plan` 的两个 `contains_index` 调用现在均传 `&ordered`；两个调用使用同一 Vec 局部值。任务范围 `git diff --check` 通过，`fmt/build/app` 保持原 SHA-256。
- **下一步：** 使用新隔离前缀继续冷启动；成功后再做身份复核和精确局部验收，暖刷新仍未获续行授权。

### 第八次修复后冷启动失败与修正（2026-12-25）

- **实际结果：** 新前缀 `/tmp/yian-type-inference-rebuild7-aoWJ9K/cold` 的冷启动退出 1。完整输出保存在 `/tmp/yian-type-inference-rebuild7-aoWJ9K/cold.log`；恢复分析在 `yianc/src/analysis/resolution/derive.an:180` 报 E401：`ImplRecord.condition_stages` 需要 `Vec<Vec<u64>>`，构造处传了 `Vec<u64>`。运行记录为 `build/toolchain-workflows/cold-20261225T092729Z-4089816-7cb3cac6/commands.jsonl`，发布前失败。
- **修正：** `resolution/derive.an` 与 `resolution/methods.an` 两个 `ImplRecord` 构造点均改用 `Vec<Vec<u64>>.new()`。任务范围 `git diff --check` 通过，`fmt/build/app` 保持原 SHA-256。
- **下一步：** 使用新隔离前缀继续冷启动；成功后再做身份复核和精确局部验收，暖刷新仍未获续行授权。

### 第九次冷启动的数值统一错误与修正（2026-12-25）

- **实际结果：** `/tmp/yian-type-inference-rebuild8-ySl2vO/cold` 的恢复编译器成功构建 raw `yianc` 与 `anx`，formatter seed 构建阶段失败。`lib/src/time.an:161` 的 `duration.nanoseconds == 0` 报 E499“binary operands have incompatible types”。完整输出在 `/tmp/yian-type-inference-rebuild8-ySl2vO/cold.log`，运行记录为 `build/toolchain-workflows/cold-20261225T092853Z-4090467-22d2bcd0/commands.jsonl`。冷工具未发布。
- **根因与修正：** `unify` 原有规则从左到右接受 `IntLiteral` 与具体数值，却没有接受反向顺序；浮点字面量与具体浮点也有同类缺口。`relations.an` 现为具体 `Integer`/`CScalar` 吸收右侧 `IntLiteral`，具体 `Float` 吸收右侧 `IntLiteral`/`FloatLiteral`。只增加统一结果，没有增加转换能力或调用点重试。任务范围 `git diff --check` 通过；`fmt/build/app` 原 SHA-256 保持不变。
- **下一步：** 以新临时前缀重新冷启动。成功后用其工具执行计划中的精确局部正反例并核对产物身份；暖刷新仍未获续行授权。

### 最终源码隔离冷启动与局部探针（2026-12-25）

- **冷启动：** 最终格式化后的源码使用新前缀 `/tmp/yian-type-inference-final2-mZuuFf/cold`；运行记录 `cold-20261225T095444Z-4099160-4e987c85`，日志 `/tmp/yian-type-inference-final2-mZuuFf/cold.log`。`scripts/bootstrap_toolchain.sh` 退出 0，Python 恢复、raw `yianc`/`anx`、formatter seed、formatter smoke、身份记录与隔离发布均完成。
- **身份与保全：** `yianc`、`anx`、`yian-fmt` 和资源的源码/产物身份核对均为匹配。产物 SHA-256 分别为 `030589a710bf1ddf273e8b54aa59eedb73b880e909d7427f90ee12b7f8b4c66c`、`f87c9ec1af895f8f615eb0840bbf9377cbb99d98a8f4c379cb12565cd3625e21`、`91c6a68fb0fa0611757888233e2c4b1ac7839967505e82275c4757e209d47625`。仓库 `fmt/build/app` 已恢复，SHA-256 为原值 `17e64a76bdef27f9eac68ac21878cee8a754e1a7d70c48341d00ac2bec984dff`。没有执行暖刷新。
- **统一与聚合探针：** 匹配工具下，未注解数值分支（两种分支顺序）、嵌套数组（u64 位于不同的行）、混合类型元组数组、match、带值 loop、内建算术、`u64 == 0` 和浮点字面量均独立推断并编译运行成功；重复数组探针也编译运行成功。`[u32,u64]`、行宽不同的嵌套数组、元组分量冲突、不同长度静态数组指针、无目标空数组和错误长度空数组均按预期拒绝。
- **方法与递归探针：** `aggregate_argument_conversion.an` 的 fat/raw 指定实例均编译运行成功；slice method fat 与合法 raw 最小变体、函数和方法的泛型输入 seed、存储方法取址拒绝均通过。必要条件中的普通失败与循环按两种顺序都报告循环；同一投影重入报告循环，增长投影报告深度超限；未就绪依赖被跳过，兄弟查询复用完成，近层方法命中后不继续展开。`condition_projection.an` 通过。
- **范围与遗留：** `slice_method_conversion.an` 原件在 raw 模式尝试普通指针到切片，按 D004 拒绝；合法 raw 变体单独通过。没有运行目录、模块或全套测试。A-X002 指定冷启动及其局部验收已通过；A-T006/A-T007 与 A-F003–A-F007 的最终逐行复核已在 v3.59 完成；A-X001 暖刷新仍待单独授权。

| 项 | 当前实现 | 当前验证 | 关联验收 |
|---|---|---|---|
| T003/M003 | IMPLEMENTED | LOCALLY_VERIFIED | A-T003-02/03, A-M003-01 |
| T006/M006 | IMPLEMENTED | LOCALLY_VERIFIED | A-T006-01/03, A-M006-01 |
| T007/M007 | IMPLEMENTED | LOCALLY_VERIFIED | A-T007-04/05, A-M007-01 |
| T008/M008 | IMPLEMENTED | LOCALLY_VERIFIED | A-T008-01/04/05, A-M008-01 |
| A-F003–A-F007 | IMPLEMENTED | LOCALLY_VERIFIED | 86 行已逐项更新并复核，匹配最终源码工具验收完成 |
| A-X001 | IMPLEMENTED | LOCALLY_VERIFIED | final3 seed 隔离暖刷新通过；四组件/资源身份、formatter/LSP 冒烟、包检查和 A-T004-02 通过 |
| A-X002 | IMPLEMENTED | LOCALLY_VERIFIED | 最终源码隔离冷启动通过；产物身份匹配；指定 fat 聚合和存储方法取址探针通过 |

## v3.43 历史执行证据（仅适用于旧源码）

第 28 次隔离冷启动以 `/tmp/yian-type-inference-cold28-UOAo86/prefix` 通过，当前源码、工具和资源摘要均与 `.build-info` 匹配。匹配工具的 `anx check yianc --raw-pointers -O2` 退出 0；A-T005-01 fat 聚合 fixture 编译运行退出 0，A-T007-01 存储方法取址在 `reader.take(&pointer)` 处按预期 E404。D007 保持不变。A-X002 通过。

A-X001 获得一次新授权后，以 cold28 为 seed 的隔离暖刷新在 `/tmp/yian-type-inference-warm1-2HeBjb/prefix` 成功发布 yianc、anx、formatter 和 LSP。四个组件与资源源码摘要、产物摘要均匹配；脚本 formatter 冒烟和 LSP 握手通过。暖工具 `anx check yianc --raw-pointers -O2` 退出 0；one-past 安全用例编译成功并按预期运行退出 1/S002。A-X001 通过。

T008/M008 与 A-F001–A-F007 全部通过。A-T008-03 的三个 Region 单文件测试均以各自预期结果通过；41 个改动 `.an` 文件由 cold28 formatter 检查为 0 个需格式化，86 行清单为 86/86 且每行有探针或人工推演标签。相关中文文档、旧入口静态搜索和 `git diff --check` 已完成。

基线 HEAD 为 d05910d6f9a6e616c42617638328396bedb32428。既有 README.md 修改与未跟踪 docs/type-inference-proof.md 保留。规范为本地 bak/type-inference-core.md v3.8，摘要见 [PLAN](PLAN.md)。规划阶段仅静态调查，未运行编译、探针、刷新或冷启动。

T001–T008 实施、A-X001/A-X002 和最终验收全部完成。既有 README.md 修改与未跟踪的 `docs/type-inference-proof.md` 均保留。

**不要求现有测试全部通过。** 按[旧用例裁决](PLAN.md#legacy-tests)分别记录原测试结果和规范符合性。遇到失效用例时，登记位置、条款、实际诊断及必要的替代验证。原因未明不得签收。本次未运行目录、模块或全套测试；除用户明确允许的 `anx check yianc --raw-pointers -O2` 外，测试运行均限计划指定单文件和局部探针。

## 保留记录

v1.0–v1.2 历史基线 HEAD 为 ec81d52f74d8ac77c115df847c6a72917eaae5f5。规划时 git status --short 有 78 条既有记录，包括未跟踪的原生 arguments.an 和 Python coercion.py。执行前重查实际差异，保留已有工作。array-conversion 第十八轮仍为历史阻断。本计划未执行编译、测试、刷新或冷启动。

当时安排按 [PLAN](PLAN.md) T001 逐项登记基线。隔离刷新使用 0/3，最终隔离冷启动使用 0/1，后者必须通过。证据逐项记录源码身份、命令、输入、预期、实际结果、成本和剩余风险。

v1.1 沿用原授权及全部进度。新增四项人工审查，未消耗构建次数。

v1.2 保留原记录及授权。新增五项人工验收，实施状态不变。

v2.0 按核心规范重订，新增 A-T004-03，原任务和验收均未执行，全部保留未验证状态和原授权计数。

v2.1 明确旧测试通过率不作门槛，未消耗验证额度，原进度不变。

## T001 基线证据

**记录时间：** 2026-12-24 06:09 UTC。**执行授权：** 用户要求完整执行 v2.1；局部探针、静态检查、最多三次隔离刷新和一次必须通过的冷启动沿用 PLAN §6 的既有授权。未授权目录批量、全套、性能基准或额外安装。

**基线：** HEAD `d05910d6`，分支 `dev`（`origin/dev` ahead 4）。原工作区只有既有 `README.md` 修改和未跟踪 `docs/type-inference-proof.md`；两者归属用户既有工作并保留。`bak/type-inference-core.md` SHA-256 为 `2ff9ece1f6cec6f147576895944cd8c6d268e9740d08c75d179ce193484781d7`，与 PLAN v2.1 一致。已盘点 130 个 Git 跟踪 Markdown 文件，计划列出的 `docs/grammar/02–12、15` 和 `yianc/docs/dev/02、05–09、16` 是本任务文档审查范围；README 与证明草稿不纳入改写。

**工具身份：** 当前要求环境为 `yian-env`，Python 3.12.3、llvmlite 0.49.0、LLVM/clang 22.1.8 可用。PATH `/home/zhx/.local/bin` 工具的 ELF 哈希与 `/home/zhx/.local/share/yian/.build-info` 相符，但清单源码哈希不符当前 checkout，故不作为实现验收产物。计划记录的 `/tmp/yian-solver-aggregate-IEi36U/prefix` 存在；其 yianc/anx artifact 哈希与该前缀 `.build-info` 相符，其 yianc、anx、yian-fmt、yian-lsp 及资源源码哈希与当前 checkout 逐项一致。该前缀只作刷新种子；源码修改后所有行为结论须使用新匹配产物。

**当前差异定位：** `expression_argument`、`infer_arguments`、`Choice/solve_choices`、`CallArguments`、`match_parameters`、`lookup_method_with_generics` 与函数取址辅助函数已从 `yianc/src/analysis` 移除。`ty/arguments.an` 当前按输入调用 `infer_input`，只延迟同次调用的无后缀数值，再做最终交付。`aggregate.an` 逐字段推断，`method_lookup.an` 通过 `MethodInputCheck` 接收 lowerer 对单个候选的输入检查，返回类型只筛完整候选。普通方法源码参数保留到候选签名确定，选中候选的 HIR 调整由 `call_values_prepared` 消费。尚未以匹配当前源码的原生工具编译或运行，不能据此证明规范行为。

**A-T001-02 调用链静态图（随实施更新）：** 初始化由 `expression`/`expression_expected` 进入 lowering；赋值沿左值类型检查，返回与尾值经 `expression_expected`/`block_expected`。普通源码调用由 `calls.an::call → call_target → call_with_receiver_arguments` 按每个参数调用 `infer_input`，数值在调用边界闭合，再进入 `call_values`。源码方法由 `methods.an::method → method_receiver → lookup_method_checked → MethodInputCheck → source_method_candidate → call_values_prepared`；`lookup_method_checked` 以一次有限预算按接收者距离扩展，先完成整条链的 direct 输入轮，再按记录的距离执行 contextual 输入轮，返回选中的方法和唯一解引用路径；lowering 只消费一次该路径。静态接收者禁止链扩展但仍检查参数上下文。trait object 以固定槽返回声明方法和同一路径，由 lowering 复用动态槽构造。结构体/变体在 `aggregate.an` 按字段书写顺序调用 `infer_input`。运算符、内建、格式化和传播沿 `method_values`/`lookup_method_checked` 把已有 HIR 交给同一候选检查；对象构造经 `trait_object.an → trait_solver/impl_check`；关联输出经 `projection.an::normalize → trait_solver`。失败可发生在参数 lowering、候选输入调整、条件/投影查询、结果交付筛选或最终 HIR 构造。该图是静态路径检查，不代替原生行为证据。

**外部调用风险：** 旧入口只在 `yianc/src/analysis` 内被当前静态搜索定位；`anx/`、`fmt/`、`lsp/`、`lib/`、`bootstrap/` 仍需逐项按新语义检查并由隔离刷新验证自举。`bench/` 与 `cve/` 不视为类型推断兼容证据；如实际遇到受规则影响的调用，只登记具体文件和新规范判定，不做批量改写。

### 规范 §8 逐行登记

每行的判定摘自唯一规范 v3.8 原表；入口列定位当前实现责任，输入列给出可复用夹具或规范最小推导来源。`T001` 阶段只做静态登记，探针结果不预填。

| 行 | 规范要求与预期 | 当前负责入口 | 现有输入或人工推导来源 | 行为证据 |
|---|---|---|---|---|
| 8.1-01 (L194) | let x = identity(p) → T = u64[2]* | `lowering/calls.an → lowering/expression.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 探针：A-T005-03 的 identity(p) 得到数组指针类型；HIR 显示外层接收目标时才在调用后转切片。 |
| 8.1-02 (L195) | let x: u64[] = identity(p) → T = u64[2]*，返回后转换 | `lowering/calls.an → lowering/expression.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 探针：A-T005-03 的 identity(p) 仍以数组指针实例化，HIR 在调用后交付 u64[]。 |
| 8.1-03 (L196) | let x: u64[] = identity<u64[2]*>(p) → T 固定为数组指针，返回后转换 | `lowering/calls.an → lowering/expression.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致：显式 T=u64[2]* 在调用输入前已固定，结果目标只负责外层切片交付；依据 calls.an::call 和 expression.an::expression_expected，见 D002/A-T005-03；未独立运行。 |
| 8.1-04 (L197) | let x: u64[] = identity(identity(p)) → 两层 T 均为 u64[2]*，仅最外层返回后转换 | `lowering/calls.an → lowering/expression.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；调用输入先定型、结果目标只交付完整结果；源码入口见本行责任列，见 D001/D002 与 A-T005。。 |
| 8.1-05 (L198) | 以 u64[] 接收 identity(if c { p } else { p }) 或 identity(if c { p } else { q }) → 前者返回后转换。后者无目标时分支类型不同，拒绝 | `lowering/calls.an → lowering/expression.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；调用输入先定型、结果目标只交付完整结果；源码入口见本行责任列，见 D001/D002 与 A-T005。。 |
| 8.1-06 (L199) | let x: u64[] = Box(value=p).value → 先得到 Box<u64[2]*>，读出指针后转换 | `lowering/aggregate.an → ty/arguments.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；调用输入先定型、结果目标只交付完整结果；源码入口见本行责任列，见 D001/D002 与 A-T005。。 |
| 8.1-07 (L200) | let x: Box<u64[]> = Box(value=p) 或 wrap(p) → 均得到 Box<u64[2]*>，整体交付失败。显式 Box<u64[]>(value=p) 通过 | `lowering/aggregate.an → ty/arguments.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 探针：A-T005-03 的 Box(value=p) 先按字段得到 Box<u64[2]*>，交付 Box<u64[]> 以 E401 拒绝。 |
| 8.1-08 (L201) | let x: Box<u64[]> = identity(Box(value=p)) → 拒绝，外部目标不能穿过 identity 指导字段构造 | `lowering/aggregate.an → ty/arguments.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；调用输入先定型、结果目标只交付完整结果；源码入口见本行责任列，见 D001/D002 与 A-T005。。 |
| 8.1-09 (L202) | let x: Option<Box<u64[]>> = Option.Some(Box(value=p)) → 拒绝。改为 Option.Some(Box<u64[]>(value=p)) 通过 | `lowering/aggregate.an → ty/arguments.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；调用输入先定型、结果目标只交付完整结果；源码入口见本行责任列，见 D001/D002 与 A-T005。。 |
| 8.1-10 (L203) | let x: Option<u64> = Option.None → 推断不足。显式 Option<u64>.None 通过 | `lowering/aggregate.an → ty/arguments.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 探针：A-T005-03 的目标接收 Option.None 仍 E499；显式 Option<u64>.None 运行通过。 |
| 8.1-11 (L204) | let x: Option<u64> = Option.Some(1) → 得到 Option<i32>，拒绝。显式 Option<u64>.Some(1) 通过 | `lowering/aggregate.an → ty/arguments.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；调用输入先定型、结果目标只交付完整结果；源码入口见本行责任列，见 D001/D002 与 A-T005。。 |
| 8.1-12 (L205) | let x: Result<u64,Error> = Result.Ok(42u64) → 错误类型无法推断。显式 Result<u64,Error>.Ok(42u64) 通过 | `lowering/aggregate.an → ty/arguments.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；调用输入先定型、结果目标只交付完整结果；源码入口见本行责任列，见 D001/D002 与 A-T005。。 |
| 8.1-13 (L206) | let x: Box<u64[]> = Box<u64[2]*>(value=p) → 拒绝，显式实例固定 | `lowering/aggregate.an → ty/arguments.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；调用输入先定型、结果目标只交付完整结果；源码入口见本行责任列，见 D001/D002 与 A-T005。。 |
| 8.1-14 (L207) | let tmp = Box(value=p) 后以 Box<u64[]> 接收 tmp → 拒绝，已保存值不能重建 | `lowering/aggregate.an → ty/arguments.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；调用输入先定型、结果目标只交付完整结果；源码入口见本行责任列，见 D001/D002 与 A-T005。。 |
| 8.1-15 (L208) | let x: Box<u64> = make() → 推断不足。显式 make<u64>() 通过 | `lowering/calls.an → lowering/expression.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 探针：本轮临时 Box<T>-return make<T> 正例中 make<u64>() 编译通过；未显式实例的目标接收变体 E499。 |
| 8.1-16 (L209) | let tmp = make() 后使用 tmp → 在绑定处报告推断不足，后续使用不能补缺 | `lowering/calls.an → lowering/expression.an` | tests/basic/diagnostics/inference_explicit.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 探针：本轮临时 make<T> 无目标绑定在绑定处 E499；后续用途没有补全机会。 |
| 8.2-01 (L215) | same(p,s) → 拒绝。先定 T = u64[2]*，s 不能恢复为数组指针 | `lowering/calls.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；按参数声明位置依序固定绑定，后项不回改；依据 ty/arguments.an::infer_input/finish_numeric_inputs，见 D002 与 A-T005。。 |
| 8.2-02 (L216) | same(s,p) → 通过。先定 T = u64[]，第二项 p 在传入前转为切片 | `lowering/calls.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；按参数声明位置依序固定绑定，后项不回改；依据 ty/arguments.an::infer_input/finish_numeric_inputs，见 D002 与 A-T005。。 |
| 8.2-03 (L217) | same<u64[]>(p,s) → 通过，显式类型提供转换目标 | `lowering/calls.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；按参数声明位置依序固定绑定，后项不回改；依据 ty/arguments.an::infer_input/finish_numeric_inputs，见 D002 与 A-T005。。 |
| 8.2-04 (L218) | foo(p,q) 或 foo(q,p) → T = u64，长度分别来自各自数组 | `lowering/calls.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；按参数声明位置依序固定绑定，后项不回改；依据 ty/arguments.an::infer_input/finish_numeric_inputs，见 D002 与 A-T005。。 |
| 8.2-05 (L219) | same(make(),box)，box 为 Box<u64> → 推断不足，交换实参也不能补全 make 的 T | `lowering/calls.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；按参数声明位置依序固定绑定，后项不回改；依据 ty/arguments.an::infer_input/finish_numeric_inputs，见 D002 与 A-T005。。 |
| 8.2-06 (L220) | same(make(),make()) → 无其他证据时推断不足 | `lowering/calls.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；按参数声明位置依序固定绑定，后项不回改；依据 ty/arguments.an::infer_input/finish_numeric_inputs，见 D002 与 A-T005。。 |
| 8.2-07 (L221) | same(Box(value=p),boxed)，boxed 为 Box<u64[]> → 两个顺序均拒绝。Box(value=p) 独立得到 Box<u64[2]*> | `lowering/aggregate.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；按参数声明位置依序固定绑定，后项不回改；依据 ty/arguments.an::infer_input/finish_numeric_inputs，见 D002 与 A-T005。。 |
| 8.2-08 (L222) | same(identity([p,q]),views) → 两个顺序均拒绝，必须显式 identity<u64[][2]>([p,q]) 才能指导数组构造 | `lowering/aggregate.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；按参数声明位置依序固定绑定，后项不回改；依据 ty/arguments.an::infer_input/finish_numeric_inputs，见 D002 与 A-T005。。 |
| 8.2-09 (L223) | take<T>(T*,T) 接收 (&views,[p,q]) → 第一项选 T = u64[]，第二项不能交付切片，拒绝。显式 take<u64[][2]>(&views,[p,q]) 通过 | `lowering/aggregate.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 探针：A-T005-01 的 take<u64[][2]> 输入通过；省略实例列表时第二个数组元素 E499，绑定不回溯。 |
| 8.2-10 (L224) | 形参 (T[N]*,T) 接收 (&grid,0)，grid 为 u64[2][3] → 第一项选 T = u64[2]，N = 3。0 不能交付数组，拒绝，不改选 T = u64、N = 2 | `lowering/aggregate.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 探针：A-T005-02 的 row_width(&grid,0) 在第二输入 E401；第一输入已固定数组行形状。 |
| 8.2-11 (L225) | 同一形参接收 (&grid,a) → T = u64[2]，N = 3 | `lowering/aggregate.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 探针：A-T005-02 的 row_width(&grid,row) 运行通过；数组行和长度保持同一解释。 |
| 8.2-12 (L226) | (T,T[]) 接收 (0,p) 或 (0i32,p) → 前者 T = u64，后者冲突 | `lowering/aggregate.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 探针：A-T007-01 中 0u64 与数组指针的函数/方法输入通过；0i32 变体按已定元素类型拒绝。 |
| 8.2-13 (L227) | 形参 u64[]* 接收 &p 或先保存的 let addr = &p → 均拒绝。所得 u64[2]** 不能交付为 u64[]* | `lowering/calls.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 探针：A-T004-03 的 take(&pointer) 在地址实参 E401，实际类型 u64[2]** 不改写。 |
| 8.2-14 (L228) | let tmp: u64[] = p 后以 u64[]* 接收 &tmp → 通过。切片转换发生在 tmp 初始化时 | `lowering/calls.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 探针：A-T004-03 先存 u64[] 再取址，两种指针模式均编译运行通过。 |
| 8.2-15 (L229) | 形参 u64[] 接收 &a，a 为 u64[2] → 通过。先形成 u64[2]*，再将指针整体转为切片 | `lowering/calls.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an；规范原行 | 探针：A-T004-01 的数组引用到切片和数组指针到切片正例通过；D004 先形成地址类型再交付。 |
| 8.3-01 (L235) | let y = [p,q] 或无目标的 if c { p } else { s } → 拒绝，不能从兄弟项获得转换权 | `lowering/sequences.an / lowering/source_control.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具探针：不同长度数组指针的无目标数组在第二项 E499，无目标分支在 branch types differ 处 E499；严格公共类型由 `unify` 决定。 |
| 8.3-02 (L236) | let y: u64[][2] = if c { [p,q] } else { [q,p] } → 通过，两个分支各自受目标指导 | `lowering/sequences.an / lowering/source_control.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具 fat/raw 探针：目标 `u64[][2]` 下交换顺序的数组指针分支均编译运行成功，各切片长度保持。 |
| 8.3-03 (L237) | 以 u64[][2] 接收 identity([p,p])、identity([p,q]) 或 identity(identity({ [p,p] })) → 全部拒绝。同型指针数组不能整体改建，异型元素无目标不能统一 | `lowering/sequences.an / lowering/source_control.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具探针：`identity([pointer])` 的已形成 `u64[3]*[1]` 不能整体改建为 `u64[][1]`，于最终交付 E401。 |
| 8.3-04 (L238) | 无目标的 identity([p,q]) → 拒绝，裸 T 不提供切片目标 | `lowering/sequences.an / lowering/source_control.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具探针：`identity([r,p])` 不从裸 `T` 获得共同指针类型，在数组元素处 E499。 |
| 8.3-05 (L239) | let saved = [p,p] 后以 u64[][2] 接收 identity(if c { [p,q] } else { saved }) → 拒绝，保存的出口不能重建 | `lowering/sequences.an / lowering/source_control.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 源码推演：`saved` 已闭合为指针数组；结果位置不重建已存在的数组节点。对应 `identity([pointer])` 最终工具探针 E401。 |
| 8.3-06 (L240) | let x: u64[] = a → 拒绝，数组值衰减不连转 | `lowering/sequences.an / lowering/source_control.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；开放目标逐出口检查，无目标同级结果结构统一；依据 lowering/sequences.an/source_control.an 与 ty/relations.an::unify，见 D001/D003 与 A-T006。 |
| 8.3-07 (L241) | 形参 (T*,T) 接收 ([1,2],3u64) → 数组元素与 T 建立等式，第二项将 T 固定为 u64，数组整体衰减一次 | `lowering/calls.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；开放目标逐出口检查，无目标同级结果结构统一；依据 ty/arguments.an 与 ty/relations.an::unify，见 D001/D003 与 A-T006。 |
| 8.3-08 (L242) | 形参 T* 接收 [] → 只有元素变量与 T 的等式，闭合时推断不足 | `lowering/calls.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；开放目标逐出口检查，无目标同级结果结构统一；依据 ty/arguments.an 与 ty/relations.an::unify，见 D001/D003 与 A-T006。 |
| 8.3-09 (L243) | 形参 T* 接收 (1,2) → 元组没有到指针的整体交付路径，拒绝 | `lowering/calls.an → ty/arguments.an → ty/coercion.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；开放目标逐出口检查，无整体元组变形；依据 ty/arguments.an 与 ty/relations.an::unify，见 D001/D003 与 A-T006。 |
| 8.3-10 (L244) | [[0u64,0,0],[0,0,0]] → u64[3][2]，交换两行不变 | `lowering/sequences.an → lowering/operations.an → ty/relations.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具无目标探针：u64 位于第一行或交换到第二行，均在后续独立类型检查处验证为 `u64[3][2]`。 |
| 8.3-11 (L245) | [(0u64,0),(0,0u32)] → (u64,u32)[2] | `lowering/sequences.an → lowering/operations.an → ty/relations.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具无目标探针：混合元组数组独立绑定后由下一语句检查为 `(u64,u32)[2]`。 |
| 8.3-12 (L246) | if c { [1] } else { [2u64] } → u64[1] | `lowering/sequences.an → lowering/operations.an → ty/relations.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具无目标探针：数值数组分支独立绑定后检查为 `u64[1]`，并运行成功。 |
| 8.3-13 (L247) | [[0u64],[1+2]] → u64[1][2]，加法按 u64 执行 | `lowering/sequences.an → lowering/operations.an → ty/relations.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具无目标探针：嵌套数组中的 `1 + 2` 吸收外层统一类型，随后独立检查 `u64[1][2]` 并运行成功。 |
| 8.3-14 (L248) | [identity(identity(1)),2u64] → 拒绝，内层 1 已默认成 i32。改为 1u64 则通过 | `lowering/sequences.an → lowering/operations.an → ty/relations.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具负例：内层 `identity(identity(1))` 已闭合后与 `2u64` 冲突，在第二元素处 E499。 |
| 8.3-15 (L249) | [fixed(1),2u64]，fixed<T>(T) 返回 i32 → 拒绝，固定返回类型不能改写 | `lowering/sequences.an → lowering/operations.an → ty/relations.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具负例：`fixed<T>` 的 i32 返回类型不被第二元素 u64 改写，在第二元素处 E499。 |
| 8.3-16 (L250) | [[0u64],[0i32]] 或 [[0u64],[0,0]] → 分别为类型和长度冲突 | `lowering/sequences.an → lowering/operations.an → ty/relations.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具负例：元素类型冲突和长度冲突分别在第二行处 E499。 |
| 8.3-17 (L251) | let row = [0,0,0] 后构造 [[0u64,0,0],row] → 拒绝，row 已闭合 | `lowering/sequences.an → lowering/operations.an → ty/relations.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具负例：已绑定的 `row` 保留既定元素类型，与新 u64 行严格不统一，在 `row` 处 E499。 |
| 8.3-18 (L252) | let x: u64[0] = [] 或 zero<T>(T[0],T) 接收 ([],1u64) → 元素为 u64 | `lowering/sequences.an → lowering/operations.an → ty/relations.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具：`zero([],1u64)` 运行成功；同次调用后项为首个元素类型证据。 |
| 8.3-19 (L253) | let x = [] 或 let x = [[],[]] → 推断不足 | `lowering/sequences.an → lowering/operations.an → ty/relations.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具负例：`[]` 与 `[[],[]]` 均以 E499 拒绝，缺少元素类型证据。 |
| 8.3-20 (L254) | let x: u64[1] = [] → 长度冲突 | `lowering/sequences.an → lowering/operations.an → ty/relations.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 探针：A-T006-03 的 u64[1] 接收 [] 以 E499 报数组长度不符。 |
| 8.3-21 (L260) | f(if c { p } else { r }) → 先定 T = u64，r 不能一次展开两层，拒绝 | `lowering/sequences.an / lowering/source_control.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具负例：p-first 在 r 的 `u64[2][3]*` 与已定 `u64[]` 冲突，E401。 |
| 8.3-22 (L261) | f(if c { r } else { p }) → 先定 T = u64[2]。fat 下 p 按整行交付，通过；raw 下拒绝 | `lowering/sequences.an / lowering/source_control.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具：r-first fat 编译运行成功；raw 在 p 处按 D004 拒绝 `u64[2]*` 到 `u64[2][]`。 |
| 8.3-23 (L262) | g([p,r]) 与 g([r,p]) → 分别与上述两个分支例同判，元素共享声明提供的 T[] | `lowering/sequences.an / lowering/source_control.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具：g 的 p-first 在 r 处 E401；r-first fat 运行成功，raw 在 p 处按 D004 拒绝。 |
| 8.3-24 (L263) | identity(if c { r } else { p }) 或 identity([r,p]) → 裸 T 没有提供开放形状，两种表达式都要求严格统一，均拒绝 | `lowering/sequences.an / lowering/source_control.an` | tests/basic/array/generic_conversion.an; tests/basic/array/aggregate_argument_conversion.an; tests/basic/generics/func.an；规范原行 | 最终工具：identity 分支在 p 处 E401，identity 数组在第二元素处 E499；裸 `T` 不开放数组/切片形状。 |
| 8.4-01 (L269) | Box<T = u64>，无目标的 Box(value=1) 或 Box(value=1i32) → 均为 Box<i32>。类型标注 Box 补为 Box<u64>，与构造结果不匹配 | `lowering/aggregate.an → resolution/types.an → ty/relations.an` | tests/basic/generics/struct.an; tests/basic/array/nested_zst_conversion.an; tests/basic/array/row_slice.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；字段和载荷按书写顺序独立推断，数值只在构造边界默认；依据 lowering/aggregate.an 与 ty/relations.an::default_type，见 D003/A-T003-03。。 |
| 8.4-02 (L270) | Box<T = u8>，无目标的 Box(value=300) → 推得 Box<i32>。显式 Box<u8>(value=300) 越界。仅标注接收类型 Box 则为整体类型不匹配 | `lowering/aggregate.an → resolution/types.an → ty/relations.an` | tests/basic/generics/struct.an; tests/basic/array/nested_zst_conversion.an; tests/basic/array/row_slice.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；字段和载荷按书写顺序独立推断，数值只在构造边界默认；依据 lowering/aggregate.an 与 ty/relations.an::default_type，见 D003/A-T003-03。。 |
| 8.4-03 (L271) | join<T>(A<T>,B<T>) 接收 A(value=1)、B(value=2)，分别默认 u8、u64 → 两个声明默认均不生效，T = i32。仅第一项改为 1u16 时第二项仍为 B<i32>，拒绝 | `lowering/aggregate.an → resolution/types.an → ty/relations.an` | tests/basic/generics/struct.an; tests/basic/array/nested_zst_conversion.an; tests/basic/array/row_slice.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；字段和载荷按书写顺序独立推断，数值只在构造边界默认；依据 lowering/aggregate.an 与 ty/relations.an::default_type，见 D003/A-T003-03。。 |
| 8.4-04 (L272) | Pair<T,U = T>，无目标的 Pair(first=1.0,second=2) → 两组数值独立默认，得到 Pair<f64,i32> | `lowering/aggregate.an → resolution/types.an → ty/relations.an` | tests/basic/generics/struct.an; tests/basic/array/nested_zst_conversion.an; tests/basic/array/row_slice.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；字段和载荷按书写顺序独立推断，数值只在构造边界默认；依据 lowering/aggregate.an 与 ty/relations.an::default_type，见 D003/A-T003-03。。 |
| 8.4-05 (L273) | Maybe<T = u64> 的空载荷变体 Maybe.Empty → 无目标或仅标注接收类型 Maybe 均推断不足。显式 Maybe<u64>.Empty 通过 | `lowering/aggregate.an → resolution/types.an → ty/relations.an` | tests/basic/generics/struct.an; tests/basic/array/nested_zst_conversion.an; tests/basic/array/row_slice.an；规范原行 | 探针：A-T005-03 的显式 Option<u64>.None 运行通过；仅标注接收类型不能补变体泛型。 |
| 8.4-06 (L274) | Pair<T,U = T> 的字段为 T、U，Pair<u64>(first=1,second=2i32) → 拒绝，U 已固定为 u64。省略列表则 U 为 i32 | `lowering/aggregate.an → resolution/types.an → ty/relations.an` | tests/basic/generics/struct.an; tests/basic/array/nested_zst_conversion.an; tests/basic/array/row_slice.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；字段和载荷按书写顺序独立推断，数值只在构造边界默认；依据 lowering/aggregate.an 与 ty/relations.an::default_type，见 D003/A-T003-03。。 |
| 8.4-07 (L275) | p 交付 u64[] 或 u64[2][] → 前者两种模式均可，长度 2。后者仅 fat，按完整行计数 | `ty/coercion.an → lowering/conversion.an` | tests/basic/generics/struct.an; tests/basic/array/nested_zst_conversion.an; tests/basic/array/row_slice.an；规范原行 | 探针：A-T004-01 覆盖数组指针/引用到元素视图；fat/raw conversion 与 nested-ZST 文件运行通过。 |
| 8.4-08 (L276) | Z 是零大小类型，Z* 交付 Z[] → fat 允许，raw 拒绝 | `ty/coercion.an → lowering/conversion.an` | tests/basic/generics/struct.an; tests/basic/array/nested_zst_conversion.an; tests/basic/array/row_slice.an；规范原行 | 探针：A-T004-01 的 ZST pointer-to-slice fat/raw 运行通过；具体 raw 类型资格来自静态数组长度路径。 |
| 8.4-09 (L277) | Z[N]* 或 Z[N]& 交付 Z[] → 两种模式均允许，长度 N | `ty/coercion.an → lowering/conversion.an` | tests/basic/generics/struct.an; tests/basic/array/nested_zst_conversion.an; tests/basic/array/row_slice.an；规范原行 | 探针：A-T004-01 的 Z[N]* 与 Z[N]& 转换及长度断言在 fat/raw 均通过。 |
| 8.5-01 (L285) | 近处 m 返回 u32，较远 m 返回 u64 并满足其余义务；调用目标 u64，u32 无到 u64 的合法转换 → 选较远 m；近处 m 的结果不能交付返回目标，不构成完整解 | `ty/method_lookup.an → lowering/methods.an` | tests/basic/associated_types/condition_projection.an; tests/basic/generics/inherent_method.an; tests/basic/array/slice_method_conversion.an；规范原行 | 探针：A-T007-03 近处 u32、远处 u64，u64 目标选远处；运行结果为远处标记。 |
| 8.5-02 (L286) | 近处 m 与较远 m 均返回 u64 并满足其余义务；调用目标 u64 → 两者均满足全部义务，按第 7 节优先关系选近处 m | `ty/method_lookup.an → lowering/methods.an` | tests/basic/associated_types/condition_projection.an; tests/basic/generics/inherent_method.an; tests/basic/array/slice_method_conversion.an；规范原行 | 探针：A-T007-03 两处均返回 u64 时选近处；运行结果为近处标记。 |
| 8.5-03 (L287) | 当前活跃投影链上再次遇到同一已代入投影，如 R 的 A.Out 投影 → 循环 | `ty/trait_solver.an → ty/projection.an` | tests/basic/associated_types/condition_projection.an; tests/basic/generics/inherent_method.an; tests/basic/array/slice_method_conversion.an；规范原行 | 探针：A-T007-05 同一 Item 投影重入在 check 处报告 projection cycle，退出 1。 |
| 8.5-04 (L288) | 两个并列分支各自查询 R 的 A.Out 投影；一个分支完成后再查同一投影 → 不是循环，按已完成查询处理 | `ty/trait_solver.an → ty/projection.an` | tests/basic/associated_types/condition_projection.an; tests/basic/generics/inherent_method.an; tests/basic/array/slice_method_conversion.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；完整候选先检查输入/条件，再由完整返回类型筛选；依据 ty/method_lookup.an 与 ty/trait_solver.an，见 D005/D006/A-T007。。 |
| 8.5-05 (L289) | 投影链沿 R、Wrap<R>、Wrap<Wrap<R>>、… 的 A.Out 逐步增长且无重复，下一次查询剩余深度为零 → 递归深度超限，本次推断失败 | `ty/trait_solver.an → ty/projection.an` | tests/basic/associated_types/condition_projection.an; tests/basic/generics/inherent_method.an; tests/basic/array/slice_method_conversion.an；规范原行 | 探针：A-T007-05 Wrap 持续增长报告 projection depth limit，退出 1，未崩溃或挂起。 |
| 8.5-06 (L290) | 已有一个可用方法，同优先级组另一候选的必要条件查询超限 → 本次推断失败，不选已可用的方法，交换枚举顺序也一样 | `ty/trait_solver.an → ty/projection.an` | tests/basic/associated_types/condition_projection.an; tests/basic/generics/inherent_method.an; tests/basic/array/slice_method_conversion.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；完整候选先检查输入/条件，再由完整返回类型筛选；依据 ty/method_lookup.an 与 ty/trait_solver.an，见 D005/D006/A-T007。。 |
| 8.5-07 (L291) | 普通匹配轮已有完整解，只有未进入的回退轮需要递归查询 → 直接按普通轮裁决，不触发回退轮的查询 | `ty/trait_solver.an → ty/projection.an` | tests/basic/associated_types/condition_projection.an; tests/basic/generics/inherent_method.an; tests/basic/array/slice_method_conversion.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；完整候选先检查输入/条件，再由完整返回类型筛选；依据 ty/method_lookup.an 与 ty/trait_solver.an，见 D005/D006/A-T007。。 |
| 8.5-08 (L292) | 深度 D = 1，根查询直接完成；或根查询还要求一个子查询 → 前者可完成。后者若重复根键则报循环，否则报超限 | `ty/trait_solver.an → ty/projection.an` | tests/basic/associated_types/condition_projection.an; tests/basic/generics/inherent_method.an; tests/basic/array/slice_method_conversion.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；完整候选先检查输入/条件，再由完整返回类型筛选；依据 ty/method_lookup.an 与 ty/trait_solver.an，见 D005/D006/A-T007。。 |
| 8.5-09 (L293) | let x: u64[] = identity(q) → T = u64[3]*，q 在返回后转切片 | `lowering/calls.an → ty/arguments.an` | tests/basic/associated_types/condition_projection.an; tests/basic/generics/inherent_method.an; tests/basic/array/slice_method_conversion.an；规范原行 | 探针：A-T005-03 的 identity(p) HIR 证明返回后交付切片；q 仅更换同类型源值。 |
| 8.5-10 (L294) | let x: u64[] = identity<u64[3]*>(q) → T 固定为 u64[3]*，返回后转切片 | `lowering/calls.an → ty/arguments.an` | tests/basic/associated_types/condition_projection.an; tests/basic/generics/inherent_method.an; tests/basic/array/slice_method_conversion.an；规范原行 | 人工推演，与本行预期一致：显式 T=u64[3]* 固定后，完整结果在外层交付为切片；A-T005-03 的 HIR 探针验证了相同的返回后转换位置，数组长度只替换常量；未独立运行。 |
| 8.6-01 (L302) | Wrap<T> 解引用到 Wrap<Wrap<T>>，起点已有唯一完整的普通固有方法 → 直接选中，不查询 Deref；若全链无匹配则有限深度内超限 | `ty/method_lookup.an → lowering/methods.an` | tests/basic/std/core/ops/deref.an; tests/basic/array/conversion_stored_method_address.err.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；一次预算贯穿接收者链，direct 轮先于 contextual 回退；依据 ty/method_lookup.an::lookup_method_checked，见 D006/A-T007-04。。 |
| 8.6-02 (L303) | 近处仅回退轮可行，远处普通轮有完整解 → 选远处。普通轮若先超限则中止，不选近处 | `ty/method_lookup.an → lowering/methods.an` | tests/basic/std/core/ops/deref.an; tests/basic/array/conversion_stored_method_address.err.an；规范原行 | 人工推演：A-T007-04 静态核对 select_method_path 先跑全链 direct 轮，只有自然无解才按距离执行 contextual 轮；A-T007-03 另以返回结果探针验证完整远近候选筛选。前者未独立运行。 |
| 8.6-03 (L304) | 当前组两个不同完整解，更远处有唯一方法 → 当前组歧义，不再展开 | `ty/method_lookup.an → lowering/methods.an` | tests/basic/std/core/ops/deref.an; tests/basic/array/conversion_stored_method_address.err.an；规范原行 | 探针与人工推演：A-T007-03 交换 impl 顺序后均报告同级歧义；A-T007-04 核对当前组歧义即停、不继续查询更远组。 |
| 8.6-04 (L305) | 路径 A → B → A → 在 B 命中就停止；若还要回到 A，则报循环 | `ty/method_lookup.an → lowering/methods.an` | tests/basic/std/core/ops/deref.an; tests/basic/array/conversion_stored_method_address.err.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；一次预算贯穿接收者链，direct 轮先于 contextual 回退；依据 ty/method_lookup.an::lookup_method_checked，见 D006/A-T007-04。。 |
| 8.6-05 (L306) | D = 1，内建路径 u64** → u64* → u64 → 目标 u64* 时成功，目标 u64 时超限 | `ty/method_lookup.an → lowering/methods.an` | tests/basic/std/core/ops/deref.an; tests/basic/array/conversion_stored_method_address.err.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；一次预算贯穿接收者链，direct 轮先于 contextual 回退；依据 ty/method_lookup.an::lookup_method_checked，见 D006/A-T007-04。。 |
| 8.7-01 (L314) | 形参 (T, View<T>&) 接收 (1u64, &x) → 第一项确定 T，第二项构造 View<u64>& | `lowering/trait_object.an → ty/impl_check.an → ty/trait_solver.an` | tests/basic/trait_object/; tests/basic/func_var/pass_generic.an; tests/basic/diagnostics/inference_unbound_function.err.an；规范原行 | 探针：A-T007-02 的 View 正序输入运行通过，先定 T=u64 再构造 View<u64>&。 |
| 8.7-02 (L315) | 形参 (View<T>&, T) 接收 (&x, 1u64) → 第一项目标未定，推断不足，即使 S 只有一个实现 | `lowering/trait_object.an → ty/impl_check.an → ty/trait_solver.an` | tests/basic/trait_object/; tests/basic/func_var/pass_generic.an; tests/basic/diagnostics/inference_unbound_function.err.an；规范原行 | 探针：A-T007-02 的 View 反序输入在首项报 E402；唯一实现不提供未定的 trait-object 目标。 |
| 8.7-03 (L316) | 以 View<u32>& 接收 &x → 没有匹配的完整实现，拒绝 | `lowering/trait_object.an → ty/impl_check.an → ty/trait_solver.an` | tests/basic/trait_object/; tests/basic/func_var/pass_generic.an; tests/basic/diagnostics/inference_unbound_function.err.an；规范原行 | 人工推演，与本行预期一致；本行没有独立运行探针；先闭合 trait-object 目标；泛型函数地址只接受显式完整实例；依据 lowering/trait_object.an/conversion.an，见 D007/D008。。 |
| 8.7-04 (L317) | 以 fn(u64) -> u64 接收 &identity → 缺少显式类型实参，拒绝 | `frontend/parse/expr.an → lowering/conversion.an` | tests/basic/trait_object/; tests/basic/func_var/pass_generic.an; tests/basic/diagnostics/inference_unbound_function.err.an；规范原行 | 探针：A-T004-03 的 &identity 缺少泛型实参时报 E499；函数指针目标不补参。 |
| 8.7-05 (L318) | 以 fn(u64) -> u64 接收 &identity<u64> → 直接形成同签名函数指针，恒等交付 | `frontend/parse/expr.an → lowering/conversion.an` | tests/basic/trait_object/; tests/basic/func_var/pass_generic.an; tests/basic/diagnostics/inference_unbound_function.err.an；规范原行 | 探针：A-T004-03 的 &identity<u64> 赋给 fn(u64)->u64 并调用，运行退出 0。 |
| 8.7-06 (L319) | 以 fn(u64) -> u64 接收 identity<u64> 或 &identity<i32> → 前者为函数项，后者签名不符，均拒绝 | `frontend/parse/expr.an → lowering/conversion.an` | tests/basic/trait_object/; tests/basic/func_var/pass_generic.an; tests/basic/diagnostics/inference_unbound_function.err.an；规范原行 | 探针：A-T004-03 裸 identity<u64> 以 E401 拒绝，&identity<i32> 因签名不符以 E499 拒绝。 |
| 8.7-07 (L320) | 以 fn() -> Box<u64> 接收 &make → 返回类型不能补泛型参数，须写 &make<u64> | `frontend/parse/expr.an → lowering/conversion.an` | tests/basic/trait_object/; tests/basic/func_var/pass_generic.an; tests/basic/diagnostics/inference_unbound_function.err.an；规范原行 | 探针：本轮 &make 目标为 fn()->Box<u64> 仍 E499；&make<u64> 形成回调并通过编译。 |

A-T001-01 的 86 行数量核对：8.1=16，8.2=15，8.3=24，8.4=9，8.5=10，8.6=5，8.7=7。A-T001-02 调用图如上。A-M001-01 已完成静态基线定位；具体行为仍按 T002–T008 的单例输入与源码证据更新。

### T002 执行记录

- **实现：** `expression` 与 `expression_expected` 现在分别走综合入口和带目标检查入口；只在明确目标路径执行 `coerce`。`expression_argument` 暂保留为未定实参 lowering 的过渡入口，供 T005 前现有调用者使用。`Break` 依据归属循环的 `expected` 明确选综合或检查入口，不再调用合并模式。
- **静态核查：** 确认变量初始化、赋值右侧、返回/尾值、布尔条件、分支结果和循环 `break` 的目标来源；未增加从下一条语句获取类型的路径。完整分支等式、默认化与跨输入顺序由 T003、T005、T006 继续改造。
- **A-T002-01 局部验收（cold27 匹配工具）：** `tests/basic/diagnostics/inference_explicit.an` 编译并运行退出 0。`inference_unbound_function.err.an` 单文件 `--check` 退出 1，E499 精确定位 `identity(7)`，说明形参的 `i32` 不提供未使用泛型 `T` 的证据。带标注初始化从 `VarDecl` 的注解进入 `expression_expected`；赋值右侧由 `operations.an` 以左侧类型进入 `expression_expected`；显式 return 使用声明返回类型；block 只把调用方期望交给最后一个未终止语句，先前语句独立综合。没有读取下一条语句来重写已完成表达式的路径。命令使用 `/tmp/yian-type-inference-cold27-38mKlS/prefix/bin/yianc --compiler-root .`，均在 `yian-env` 执行。
- **格式检查：** 2026-12-24，仅检查 `yianc/src/analysis/lowering/expression.an`。首次 `yian-fmt --check` 发现需格式化；对该文件执行 `yian-fmt -w` 后重跑，`0 of 1 file(s) need formatting`，退出 0。格式器取自计划记录的隔离前缀，源码 SHA 匹配改动前 checkout。

### T003 执行记录

- **实现：** `types/substitution.an::infer` 现在对一次完整结构匹配使用私有替换副本，成功后才提交；失败不会留下已匹配前缀的绑定。递归匹配先沿既有替换链归一化，泛型绑定检查直接/间接出现；常量变量只接受同值类型的常量变量或已求值常量。顶层 `!`、错误恢复、未定数值和常量表达式不能作为普通类型变量证据。新增声明变量白名单，由输入调用方按所属声明提供。
- **外层泛型边界：** 2026-12-24，用户授权 D003 白名单契约。`infer`、`infer_input`、`finish_numeric_inputs` 与 `match_types` 接收当前声明的可绑定泛型身份。调用和聚合使用所属定义形参，方法候选只使用方法自有形参；替换后的外层泛型不在白名单，因此与不相同的具体类型匹配失败。PLAN v2.5 P001/P004 记录完整接口。静态格式检查通过；尚未有匹配当前源码的原生证据。
- **A-T003-02 人工推导：** `T = T[1]` 在数组元素处发现 `T`，拒绝；先 `T = U` 后 `U = T[1]` 会将元素中的 `T` 经替换链解析为当前 `U`，拒绝且原替换表保持 `T = U`；长度 2 与 3 在常量叶节点不等，失败试探不提交元素绑定。若当前声明只允许绑定 `T_inner`，以 `T_outer` 匹配不同具体类型会因不在白名单而失败，替换表不变；以 `T_inner` 匹配 `T_outer` 则只建立 `T_inner = T_outer`，不改写外层身份。每个 `infer` 使用独立副本，候选无绑定外泄。类型 `!` 不绑定普通泛型，单元按普通具体类型处理，`!*` 作为指针构造保留。
- **A-T003-03 人工推导：** Pair 的两个未定数值组在构造边界分别默认 `f64` 和 `i32`；显式 `Pair<u64>` 将 `U` 代入为 `u64`，`2i32` 冲突；`Box(value=300)` 的无目标输入按数值默认得到 `Box<i32>`，显式 `Box<u8>` 的范围由 `literal_cast` 检查。带符号负数和边界使用 `IntegerValue` 数学符号后调用 `integer_fits`。结构入口和具体范围证据留给 A-T003-01 及构造路径 T005。
- **A-T003-01 局部验收（cold27 匹配工具）：** `tests/basic/generics/func.an` 与 `tests/basic/generics/never_pointer_method.an` 均编译、运行退出 0。最小 `same(1, 2u64)` 正例退出 0；`same(identity(1), 2u64)` 单文件检查退出 1，E401 定位第二项，期望 `i32`、实际 `u64`，证实内层调用闭合后不被外层第二项改写。
- **A-T003-02/03：** 保留上方逐步人工推导。绑定副本和提交边界已按 `types/substitution.an::infer/infer_inner` 复核；数字默认和范围边界按 `ty/relations.an::default_type`、`ty/arguments.an::finish_numeric_inputs` 与 `lowering/literals.an::literal_cast` 复核。手推部分不作为运行证据。
- **静态检查：** 2026-12-24，两个变更 `.an` 文件的 `yian-fmt --check` 退出 0；任务范围 `git diff --check` 退出 0。当前改动源码哈希已不同于历史种子，未使用其运行行为探针。

### T004 执行记录

- **实现：** `lowering/conversion.an` 删除了 `address_operand_target` 驱动的按目标重写。`&pointer` 现在先保留操作数自身类型，再按整个地址类型选择交付路径；已存的 `u64[2]*` 不能先变成临时 `u64[]` 再取址。泛型函数取址先归一化已显式实例，只允许完整实例与目标函数指针签名逐项相等；未实例化泛型函数报告需显式类型实参，函数指针目标不再反向补参。`ty/coercion.an` 移除了地址重写辅助项及对应预判分支。
- **静态审查：** `checker.an::coerce` 顺序为恒等、`direct_conversion` 选定直接动作、最后尝试上下文解引用。`relations.an::direct_conversion` 已区分数组/数组指针到元素视图、普通指针到切片和 raw 模式拒绝；`codegen/llvm/pointer/representation.an::array_slice_source` 保留静态数组长度，普通指针切片交付走剩余范围路径，`activation.an` 为数组指针切片配置完整范围及有效性检查。`lowering/pointers.an` 的指针移动仍允许形成 one-past 指针，后续切片转换才检查完整跨度。`sequences.an` 只在数组/元组字面量构造时检查分量，已存聚合节点不会进入重建分支。`lowering/trait_object.an` 仍从已定具体指针/引用检查实现与槽。以上路径未见安全检查被削弱；这些文件本轮无需额外修改。
- **A-T004-01 局部验收（cold27，后续仅 Region 格式变化）：** `conversion.an` 和 `nested_zst_conversion.an` 在 fat/raw 下均编译、运行退出 0。`row_slice.an` fat 编译、运行退出 0；raw 在 `row_count(pointer)` 以 E499 拒绝 `u64[3]*` 到 `u64[3][]`，该目标是普通指针到切片，D004 仅 fat 允许。针对数组指针的静态元素长度路径，最小 `u64[3]* → u64[]` 调用 fat/raw 均编译、运行退出 0。`conversion_stored_tuple.err.an` 和 `conversion_stored_address.err.an` 分别在保存的聚合实参处以 E401 拒绝；`conversion_stored_array.err.an` 在 `reader.take(stored)` 以 E404 拒绝，最小普通函数等价例在 `take(stored)` 处以 E401 拒绝。三个旧负例均未重建已存聚合。
- **A-T004-02 局部验收（cold27 匹配工具）：** fat 下 `conversion_one_past_slice.an` 编译退出 0、运行退出 1 并报告 S002；`pointer += 1` 的 one-past 指针先形成，随后切片转换按完整范围检查失败。raw 下普通 `u64* → u64[]` 最小负例以 E499 拒绝。
- **A-T004-03 局部验收（cold27 匹配工具）：** 先把数组指针交付到 `u64[]` 局部变量，再对该变量取址并传入 `u64[]*`，fat/raw 编译运行均退出 0。`&pointer` 直接传入同参数以 E401 拒绝。`&identity<u64>` 赋给 `fn(u64) -> u64` 并调用退出 0；`&identity` 因缺显式泛型以 E499 拒绝，`&identity<i32>` 因签名不匹配以 E499 拒绝，裸 `identity<u64>` 以 E401 拒绝。
- **静态检查：** 2026-12-24，`ty/coercion.an` 与 `lowering/conversion.an` 由历史匹配格式器 `yian-fmt --check` 检查，0 个文件需要格式化；任务范围 `git diff --check` 退出 0。尚无修改后原生行为证据。
- **刷新记录：** A-X001 原定第 1/3 次于 `build-yianc` 失败，尚未发布任何前缀产物；诊断为 `substitution.an` 常量类型比较中的 `TypeId&`/`TypeId` 不匹配。已将比较改为显式解引用。第 2/3 次完成 `yianc` 和 `anx`，但 `build-yian-fmt` 在 `lib/src/core/vec.an:361` 发现 `expression_expected(ERROR_TYPE_ID)` 仍执行 `coerce`，把过渡占位当作可交付目标。已在 `check_expression` 中保留此占位的原有短路行为；该文件单例分析无法独立运行（`duplicate module location in package map`），其余四个变更 `.an` 文件格式检查通过。第 3/3 次于 `build-yianc` 失败：`methods.an` 从 `method_lookup` 导入未导出的 `query_budget`，实际定义在公开的 `trait_solver` 接口中。已修正导入位置；隔离历史格式器对该文件的单文件检查为 `0 of 1`，任务范围空白检查通过。日志在 `build/toolchain-workflows/warm-xrnnwG/commands.jsonl`，目标前缀 `/tmp/yian-type-inference-warm-azjWXz/prefix` 未发布。用户随后明确授权一次额外刷新；第 4 次于 `build-yianc` 失败，`trait_solver.an` 两处和 `method_lookup.an` 一处对 `infer` 传入 `record.generics` 时遗漏引用。现已三处改为 `&record.generics`；三文件格式检查和任务范围空白检查通过。日志在 `build/toolchain-workflows/warm-EeM5fi/commands.jsonl`，目标前缀 `/tmp/yian-type-inference-extra-warm-n88eKv/prefix` 未发布。四次尝试无匹配产物；再次刷新须另行授权。

### T007 执行记录（实施完成；局部验收完成）

- **已批准的契约：** 2026-12-24，用户先授权 D005 源级方法路径接收可选外层期望结果类型并在 iterator 调用传 `None`，后授权 D002/P003 保留源码参数至候选输入模式已知；随后授权 D003 的泛型绑定白名单；最后确认 v2.8 由 `lookup_method_checked` 搜索完整接收者链并返回 `(TypeId, Vec<DerefStep>)`，以一份预算限制链扩展，静态调用不扩展接收者。A-X002 两次导入 package-private 符号均触发 E305 后，用户选择保留包内接口并修复 Python 恢复编译器对 `pub(package)` 的可见性；用户随后授权第三次隔离冷启动，并授权先运行 `anx check yianc` 排除语义错误。第三次冷启动因 `InputConstraint.expected` 字段的 `pub(package)` 修饰符 E399 失败，已按外层 package-private 类型保留接口并将字段修为 `pub`。第四次冷启动因 `trait_query_bindables` 在 `DefinitionHeader` 上调用 `generic_count()` 报 E404 失败，已修为从 `TypeDefinition` 取泛型。用户随后明确授权五次新的隔离冷启动。PLAN v3.5 记录授权边界。
- **实现：** `expression.an` 过滤 `ERROR_TYPE_ID` 后只传真实外层目标。`methods.an` 以 `MethodInputCheck` 实现源码参数和已有 HIR 参数两种候选检查；每个候选独立按顺序推断、默认化和准备调整，结果类型只筛选完整候选。未闭合的方法专属泛型作为 `Incomplete` 候选结果保留；不完整候选仍检查已具体化参数，明确类型冲突会先淘汰该候选。显式方法实参按声明顺序对应自有泛型，缺失必需项不会被输入推断补齐。优先级组无完整候选时返回缺证据诊断，若已有完整候选则忽略未完成者。方法、trait 限定方法和动态 trait 方法保持源码参数到签名可用；选中候选后由 `call_values_prepared` 消费调整。v2.8 将接收者搜索和解引用路径收进 `lookup_method_checked`：每层先跑 direct 输入轮，所有可达层均无解后再跑 contextual 输入轮；静态调用仅搜索当前层但仍允许参数 contextual 检查。自定义 `Deref` 查询继承同一剩余预算，路径循环与超限沿错误通道返回。动态 trait object 在链内按固定槽解析；普通 lowering 对返回路径只应用一次。iterator `into_iter`/`next` 仍传 `None`。
- **路径返回修正（2026-12-25）：** 在接收者回退轮中，先用 `steps.truncate(receiver[1])` 保留匹配接收者的路径前缀，再把原 `steps` 移交给结果；删除原先分配的 `deref_path_prefix`。该实现保持已确认的返回接口。
- **静态检查：** 历史格式检查与空白检查结果保留为对应时间点证据。当前工具身份由 cold27 `.build-info` 重核，三个组件源码/二进制和资源摘要均匹配。旧 `deref_method_with_budget` 在 `yianc/src` 无命中；三个 `lookup_method_checked` 调用点均消费 `(TypeId, Vec<DerefStep>)`。`method_values` 的 caller 和 receiver 所有权、路径单次 lowering、方法泛型白名单及 P003 入口清理已由源码审查覆盖。T007 当前语义证据见下方 A-T007-03/04/05 记录。
- **当时阻塞（cold28 历史快照）：** A-X001 的四次已授权隔离暖刷新均未发布匹配工具；该状态于 v3.60 被用户新授权的 final3 暖刷新取代。A-X002 已由第二十七次隔离冷启动及指定探针通过，历史失败和修复记录仍按时间顺序保留。

### A-X002 第四次隔离冷启动

- **授权：** 2026-12-24，用户在 `InputConstraint` 字段修正及格式检查后，明确授权一次新的隔离冷启动；此前三次失败不计为本次授权。该次授权已消耗。
- **性质与输入：** 以当前 checkout 的 Python 恢复编译器、yianc/anx 两份固定包闭包、`fmt` 包和 `lib/src`、`runtime/src`、`runtime/include` 资源构建新冷工具链。唯一安装前缀为 `/tmp/yian-type-inference-cold-rerun-ksOgLj/prefix`，初始不存在且位于新建临时目录。命令为 `conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-rerun-ksOgLj/prefix --python python`。
- **实际结果：** 命令退出 1，阶段为 `build-yianc-python-recovery`。恢复分析在 `yianc/src/analysis/ty/trait_solver.an:264` 报 E404：`header` 为 `DefinitionHeader`，不存在 `generic_count()`；泛型计数和 ID 位于 `TypeDefinition`。日志位于 `build/toolchain-workflows/cold-20261224T125304Z-3756809-85d22310/commands.jsonl`。在发布步骤前失败，临时前缀没有产物。
- **修复与限制：** `trait_query_bindables` 现从 `TypeDefinition` 读取 `generic_count` 与 `generic`。修改后历史隔离格式器对 `ty/trait_solver.an` 检查为 `0 of 1` 需格式化，`git diff --check` 为 0。此证据只覆盖格式与空白。第四次授权已用完，用户现授权最多五次新冷启动。
- **成本与范围：** 已检查 `bootstrap_toolchain.sh`、`cold.py` 和 bootstrap 手册。脚本用 Python 恢复编译器构建 raw yianc/anx，再以 seed anx `-O2` 构建 raw formatter，复制标准库/runtime 资源并发布到唯一临时前缀；其 workflow 日志写入仓库 `build/toolchain-workflows`，不构建 LSP，也不写入日常安装前缀。`yian-env` 预检为 Python 3.12.3、llvmlite 0.49.0、clang/LLVM/llvm-ar 22.1.8。脚本未到达 formatter 或发布阶段。

### A-X002 第五次隔离冷启动（本轮授权 1/5，进行中）

- **输入：** 当前 checkout（含 `InputConstraint` 字段修复及 `trait_query_bindables` 泛型记录修复），新前缀 `/tmp/yian-type-inference-cold-5-yODSWp/prefix`；已确认前缀初始不存在且非符号链接。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-5-yODSWp/prefix --python python`。
- **预期：** 冷启动退出 0，产物身份摘要与本 checkout 匹配；脚本帮助与 formatter stdin 冒烟通过；随后运行 A-T005-01 fat 实例和 A-T007-01 存储方法取址拒绝。脚本范围、环境和成本见上一个 A-X002 记录。
- **授权计数：** 这是前四次之后的第 1 次，总第 5 次；失败计数。成功并完成指定探针后停止，不再使用余下授权。
- **实际结果：** 命令退出 1，阶段为 `build-yianc-python-recovery`。恢复分析在 `yianc/src/analysis/ty/method_lookup.an:186` 报 E401：期望 `Vec<TypeId>&`，调用传入 `Vec<TypeId>`；相同调用点在原文件第 257 行也漏了引用。日志位于 `build/toolchain-workflows/cold-20261224T130352Z-3760124-ce3d89a9/commands.jsonl`。在发布步骤前失败，临时前缀没有产物。
- **修复与限制：** 两处调用已改传 `&record.generics`。修改后历史隔离格式器检查 `ty/method_lookup.an` 返回 `0 of 1`，任务范围 `git diff --check` 退出 0。五次新增授权已使用 1 次，还剩四次；下一次需另建临时前缀。

### A-X002 第六次隔离冷启动（本轮授权 2/5，进行中）

- **输入：** 当前 checkout（含第四次失败修复及第五次失败的两处引用修复），新前缀 `/tmp/yian-type-inference-cold-6-URYYMD/prefix`；已确认前缀初始不存在且非符号链接。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-6-URYYMD/prefix --python python`。
- **预期：** 冷启动退出 0，产物身份摘要与本 checkout 匹配；脚本帮助与 formatter stdin 冒烟通过；随后运行 A-T005-01 fat 实例和 A-T007-01 存储方法取址拒绝。
- **授权计数：** 这是五次新授权中的第 2 次，总第 6 次；失败计数。成功并完成指定探针后停止。
- **实际结果：** 命令退出 1，阶段为 `build-yianc-python-recovery`。恢复分析在 `yianc/src/analysis/ty/arguments.an:208` 报 E401：期望 `InputConstraint&`，调用传入 `InputConstraint`；同函数中第二个候选目标调用也漏传引用。日志位于 `build/toolchain-workflows/cold-20261224T130723Z-3761221-e4c229bd/commands.jsonl`。在发布步骤前失败，临时前缀没有产物。
- **修复与限制：** `try_inference_target` 的两处调用已补 `&constraint`。修改后历史隔离格式器检查 `ty/arguments.an` 返回 `0 of 1`，`git diff --check` 退出 0。五次新增授权已使用 2 次，还剩三次；下一次需另建临时前缀。

### A-X002 第七次隔离冷启动（本轮授权 3/5，进行中）

- **输入：** 当前 checkout（含 `InputConstraint` 字段、`trait_query_bindables`、`match_trait` 与 `try_inference_target` 修复），新前缀 `/tmp/yian-type-inference-cold-7-mI4dob/prefix`；已确认前缀初始不存在且非符号链接。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-7-mI4dob/prefix --python python`。
- **预期：** 冷启动退出 0，产物身份摘要与本 checkout 匹配；脚本帮助与 formatter stdin 冒烟通过；随后运行 A-T005-01 fat 实例和 A-T007-01 存储方法取址拒绝。
- **授权计数：** 这是五次新授权中的第 3 次，总第 7 次；失败计数。成功并完成指定探针后停止。
- **实际结果：** 命令退出 1，阶段为 `build-yianc-python-recovery`。恢复分析在 `yianc/src/analysis/ty/method_lookup.an:981` 报 E404：此处 `header` 是 `DefinitionHeader`，没有 `generic_count()`，泛型信息仍在 `TypeDefinition`。日志位于 `build/toolchain-workflows/cold-20261224T131019Z-3762188-aeca73b4/commands.jsonl`。在发布步骤前失败，临时前缀没有产物。
- **修复与限制：** `match_trait` 现从 `TypeDefinition` 读取泛型计数与 ID。修改后历史隔离格式器对 `ty/method_lookup.an` 检查为 `0 of 1` 需格式化，`git diff --check` 为 0。本次冷启动授权序列已用 3 次，还剩两次；下一次需新前缀。

### A-X002 第八次隔离冷启动（本轮授权 4/5，进行中）

- **输入：** 当前 checkout（含 `InputConstraint` 字段、`trait_query_bindables`、`match_trait` 泛型来源、`match_trait` 引用及 `try_inference_target` 引用修复），新前缀 `/tmp/yian-type-inference-cold-8-4zlDGV/prefix`；已确认前缀初始不存在且非符号链接。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-8-4zlDGV/prefix --python python`。
- **预期：** 冷启动退出 0，产物身份摘要与本 checkout 匹配；脚本帮助与 formatter stdin 冒烟通过；随后运行 A-T005-01 fat 实例和 A-T007-01 存储方法取址拒绝。
- **授权计数：** 这是五次新授权中的第 4 次，总第 8 次；失败计数。成功并完成指定探针后停止。
- **实际结果：** 命令退出 1，阶段为 `build-yianc-python-recovery`。恢复分析在 `yianc/src/analysis/ty/method_lookup.an:991` 报 E404：`Vec<TypeId>` 没有 `contains()` 方法。`lib/src` 的同名方法只存在于 `HashMap`、`HashSet` 和 `str`，`Vec` 没有该接口。日志位于 `build/toolchain-workflows/cold-20261224T131303Z-3763113-72119bf0/commands.jsonl`。在发布步骤前失败，临时前缀没有产物。
- **修复与限制：** 以显式 `while` 遍历 `query_bindable` 替代 `Vec.contains()`。修改后历史隔离格式器检查 `ty/method_lookup.an` 返回 `0 of 1`，`git diff --check` 退出 0。五次新授权已使用 4 次，还剩一次。

### A-X002 第九次隔离冷启动（本轮授权 5/5，失败）

- **输入：** 当前 checkout（含前八次失败修复，`query_bindable` 已用循环判断成员），新前缀 `/tmp/yian-type-inference-cold-9-5BcpNU/prefix`；已确认前缀初始不存在且非符号链接。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-9-5BcpNU/prefix --python python`。
- **预期：** 冷启动退出 0，产物身份摘要与本 checkout 匹配；脚本帮助与 formatter stdin 冒烟通过；随后运行 A-T005-01 fat 实例和 A-T007-01 存储方法取址拒绝。
- **授权计数：** 这是五次新授权中的第 5 次，也是该授权最后一次，总第 9 次；成功后停止，失败后不得自动再试。
- **实际结果：** 命令退出 1，阶段为 `build-yianc-python-recovery`。恢复分析在 `yianc/src/analysis/lowering/conversion.an:99` 报 E499：`otherwise` 已是 `HirId`，不能再次解引用。日志位于 `build/toolchain-workflows/cold-20261224T131749Z-3764504-55f55f25/commands.jsonl`。失败发生在发布前；已确认 `/tmp/yian-type-inference-cold-9-5BcpNU/prefix` 不存在产物。
- **修复与局部检查：** `convert_child` 接收 `HirId`，`if let Some(otherwise)` 已解出其值，删除 `*`。`/tmp/yian-solver-aggregate-IEi36U/prefix/bin/yian-fmt --check yianc/src/analysis/lowering/conversion.an` 退出 0（`0 of 1 file(s) need formatting`）；`git diff --check -- yianc/src/analysis/lowering/conversion.an` 退出 0。两项只检查格式和空白，不是语义证据。五次新授权全部使用；再次冷启动需另行授权。

### A-X002 第十次隔离冷启动（本轮授权 1/5，失败）

- **输入：** 当前 checkout（含第九次 `conversion.an` 修复），新临时前缀 `/tmp/yian-type-inference-cold-10-Fxttyi/prefix`；启动前确认目标不存在且非符号链接。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-10-Fxttyi/prefix --python python`。
- **预期：** 冷启动退出 0、核对产物身份；随后使用该工具运行 A-T005-01 fat 实例及 A-T007-01 存储方法取址拒绝。
- **实际结果：** 命令退出 1，阶段为 `build-yianc-python-recovery`。`yianc/src/analysis/lowering/control_flow.an:40` 报 E499：`expected` 已为 `TypeId`，不能解引用。日志为 `build/toolchain-workflows/cold-20261224T132734Z-3767393-08cc234c/commands.jsonl`；发布前失败，前缀无产物。
- **修复与局部检查：** `loop_result` 中 `if let Some(expected)` 已获得 `TypeId`，删除比较、泛型查询和返回处的三处 `*`。历史隔离格式器检查该文件返回 `0 of 1 file(s) need formatting`；`git diff --check -- yianc/src/analysis/lowering/control_flow.an` 退出 0。检查范围仅为空白与格式，不是语义证据。第二轮授权当前使用 2/5。

### A-X002 第十一次隔离冷启动（本轮授权 2/5，失败）

- **输入：** 当前 checkout（含第十次 `control_flow.an` 修复），新临时前缀 `/tmp/yian-type-inference-cold-11-FLylVs/prefix`；启动前确认目标不存在且非符号链接。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-11-FLylVs/prefix --python python`。
- **预期：** 冷启动退出 0、核对产物身份；随后使用该工具运行 A-T005-01 fat 实例及 A-T007-01 存储方法取址拒绝。
- **实际结果：** 命令退出 1，阶段为 `build-yianc-python-recovery`。`yianc/src/analysis/lowering/sequences.an:73` 报 E499：`Some(type_id)` 已解出 `TypeId`，不能再次解引用。日志为 `build/toolchain-workflows/cold-20261224T132959Z-3768195-db89510f/commands.jsonl`；发布前失败，前缀无产物。
- **修复与局部检查：** 按模式匹配得到值的语义，删除 `Some(type_id)`/`if let Some(type_id)` 下四处 `*type_id`。历史隔离格式器检查该文件返回 `0 of 1 file(s) need formatting`；`git diff --check -- yianc/src/analysis/lowering/sequences.an` 退出 0。检查范围仅为空白与格式，不是语义证据。第二轮授权当前使用 2/5。

### A-X002 第十二次隔离冷启动（本轮授权 3/5，失败）

- **输入：** 当前 checkout（含第十、十一次修复），新临时前缀 `/tmp/yian-type-inference-cold-12-wBKeBB/prefix`；启动前确认目标不存在且非符号链接。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-12-wBKeBB/prefix --python python`。
- **预期：** 冷启动退出 0、核对产物身份；随后使用该工具运行 A-T005-01 fat 实例及 A-T007-01 存储方法取址拒绝。
- **实际结果：** 命令退出 1，阶段为 Python 恢复编译器 LLVM IR 解析。llvmlite 在 `<string>:246760:7` 报错：函数结果类型为 `Result`，函数体发出 `ret void`。日志为 `build/toolchain-workflows/cold-20261224T133135Z-3768836-a91b916c/commands.jsonl`；发布前失败，前缀无产物。
- **诊断限制：** `python/yianc/codegen/llvm/pipeline/emit.py` 将 IR 写入系统临时文件，并在解析异常的 `finally` 路径删除。当前 build 目录只保留命令记录，无 `.ll` 文件可定位源函数。重复冷启动会再次执行相同代码生成阶段，不能区分源码位置。用户已授权并完成一次额外 package 级恢复编译，保留 LLVM IR 后定位源函数；该诊断单独计为 1/1，不消耗剩余两次冷启动授权。第二轮授权当前使用 3/5。

### A-X002 第十二次失败后的临时 IR 诊断（额外授权 1/1，待执行）

- **授权：** 用户明确授权一次 package 级恢复编译诊断，限于输出完整 LLVM IR 到临时目录并定位 `Result`/`ret void` 对应源函数；不消耗总第 10–14 次冷启动授权中的剩余两次。
- **输入：** 使用第十二次冷启动的相同包 recipe 和 253 个 `.an` 源文件闭包，将目标从可执行文件改为文本 LLVM IR，输出放入新的 `/tmp` 目录。不安装或发布工具。
- **预期：** 成功保留 IR，按第十二次解析报错行附近的最近 `define`/函数体定位返回类型与 `ret void` 的源码；若输出仍不能定位，不启动额外尝试。

### A-X002 第十二次失败后的临时 IR 诊断（额外授权 1/1，完成）

- **授权与命令：** 用户授权一次 package 级恢复编译，仅输出 LLVM IR 到 `/tmp`。复用第十二次 `build-yianc-python-recovery` 的 recipe 和全部 253 个 `.an` 源文件，保持 `YIAN_ROOT` 与 `PYTHONPATH` 为 checkout 路径，将 `-t exe -O2` 的目标改为 `-t ll`，不安装或发布工具。
- **结果：** 命令退出 0，输出 `/tmp/yian-type-inference-ir-diag-z98x2k8p/yianc.ll`，大小 30,849,486 字节，共 626,619 行。原解析错误行 246,760 位于生成函数 `contextual_deref_path.879`，对应 `yianc/src/analysis/ty/method_lookup.an::contextual_deref_path`。源码中 `while true` 的 `loop.exit` 生成 `ret void`，与函数的 `Result<Option<Vec<DerefStep>>, AnalysisError>` 返回类型不符。
- **修正：** 循环改为 `while current != expected`，移除循环体内命中时的提前返回，并在循环成功结束后执行 `commit`、返回 `Some(path)`。循环体现有循环错误、预算错误及无候选返回保持原样。历史隔离格式器检查 `ty/method_lookup.an` 为 `0 of 1 file(s) need formatting`；`git diff --check` 退出 0。临时 IR 已在定位后删除；此项为诊断证据，不替代原生行为验证。

### A-X002 第十三次隔离冷启动（本轮授权 4/5，失败）

- **输入：** 当前 checkout（含第十至十二次修复），新临时前缀 `/tmp/yian-type-inference-cold-13-E0UViL/prefix`；启动前确认目标不存在且非符号链接。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-13-E0UViL/prefix --python python`。
- **预期：** 冷启动退出 0、核对产物身份；随后使用该工具运行 A-T005-01 fat 实例及 A-T007-01 存储方法取址拒绝。
- **实际结果：** `build-yianc-python-recovery` 与 `build-anx-python-recovery` 均退出 0。第三阶段 `build-yian-fmt-seed-anx` 以退出 1 失败：新 staged `anx` 运行 `anx build /home/zhx/workspace/yian/fmt --raw-pointers -O2` 时输出 `yian: panic: invalid type ID`。日志为 `build/toolchain-workflows/cold-20261224T134333Z-3772327-f7f9aebc/commands.jsonl`；失败在发布前，前缀无产物。
- **静态定位：** 消息来自 `yianc/src/types/space.an:109` 的 `TypeStore.require`；暂时无法从 panic 文本定位调用者。阶段目录留下 raw `anx` 与 `yianc`，GDB 可用，`anx` 未剥离且有 `__yian_panic` 符号。`git status --short -- fmt` 无文件变化。
- **剩余动作：** 捕获 `fmt` 构建 panic 调用栈需要复跑包构建；这是超出冷启动授权的额外诊断，尚未执行。第二轮冷启动授权当前使用 4/5。

### A-X002 第十三、十四次失败后的 GDB 诊断（追加授权无限次，路径损坏已定位）

- **授权：** 用户明确授权无限次追加 GDB 调用栈诊断，复用第十四次隔离构建留下的 staged `anx`/`yianc`，重跑 `anx build fmt --raw-pointers -O2` 并在 `__yian_panic` 捕获栈；不重新冷启动、刷新或发布工具。
- **环境与副作用：** 在 `yian-env`、仓库根目录运行；设置 `YIAN_ROOT` 与 `YIANC` 为当前 checkout 和第十四次 staged 编译器，清除 `YIAN_FMT`/`PYTHONPATH`。GDB 日志放入新的 `/tmp` 目录。panic 前可能生成的文件限于既有 `fmt/build` 路径，运行后核对其状态。
- **首次结果：** 获批的第一次调用因命令列表格式错误，`silent` 被当作独立命令；GDB 没有打印调用栈。记录在 `/tmp/yian-type-inference-gdb-XrOWe7/gdb.txt`。用户随后授权无限次追加 GDB 诊断，直到定位调用者。
- **调用栈：** 修正命令文件并让 GDB 在 `/usr/bin/test` 预检和前置 `yianc --version` 后继续 staged `anx` 主进程，捕获：`validate_call → call_values → call_deref → apply_deref_path → method_receiver → lower_expression → ... → check_procedures`。日志 `/tmp/yian-type-inference-gdb-continue-4N32sz/gdb.txt`。`validate_call` 首次 `TypeStore.require(type_id)` 所收 TypeId 在不同重跑中为 `0xdbb0f2b00005550`、`0xbaf471eb00005550`、`0x2755727b00005550`，即非确定的无效大数。
- **载荷检查：** 断在 `apply_deref_path` 调 `call_deref` 前，路径向量项的 tag 和载荷同样是非确定字节；`call_deref` 收到该载荷作为 method TypeId，并原样转交给 `call_values`。这证明无效值在进入 `call_deref` 前已存在于 `DerefStep` 路径内。现场输出还符合向量存储区已释放后被分配器重用的模式；对应现场进程日志未单独写入文件。
- **源码链与修正：** `method_receiver` 通过 `lookup_method_checked` 获取 `(method_type, steps)`，再用 `steps.as_slice()` 调 `apply_deref_path`；`DerefStep.Call(method)` 由 `call_deref` 交给 `call_values`，在 `validate_call` 检查方法 TypeId。成功分支现先复制 `steps`，再离开持有 lookup `Result` 的 match 块，避免结果临时值清理后继续使用其路径存储。该修正保留 `lookup_method_checked` 契约且尚未经过匹配工具验证。
- **本地复查：** 以第十三次 staged `anx`/`yianc` 执行用户已授权的 `anx check yianc`，仍在旧 staged compiler 中报 `yian: panic: invalid type ID`；该二进制未包含刚作的源码修正，此结果不作为新实现的语义结论。已安装 `yian-fmt --check` 对该文件报 `cannot be formatted`，该工具身份与格式支持不匹配，未证明源码格式通过。
- **授权状态：** 无限次追加 GDB 诊断已授权。第二轮冷启动授权总计 5/5 已使用；冷启动验证需要新的单独授权。
- **追加诊断与源码修正：** `/tmp/yian-type-inference-gdb-cold14-uYKKLD/ownership.txt` 记录同一运行中 `lookup_method_checked` 释放 `0x5555764973b0`，随后 `method_receiver` 以该地址作为路径复制源、计数为 1；释放区保存 `method;0;receiver;slice;generic;...` 描述文本。源码现删除 `deref_path_prefix` 分配，命中候选后执行 `steps.truncate(receiver[1])` 并直接返回 `(selected, steps)`。#14 staged 工具不包含此改动。2026-12-25 的用户授权 `anx check yianc` 仍在旧 staged compiler 报 `invalid type ID`，不构成修正验证。第二轮五次冷启动已用完，新冷启动需另行授权。

### A-X002 第十四次隔离冷启动（本轮授权 5/5，失败，授权耗尽）

- **输入：** 当前 checkout（含 `methods.an` 对方法候选返回解引用路径的独立副本修正），新前缀 `/tmp/yian-type-inference-cold-14-Ob0EFV/prefix`；启动前确认前缀不存在且非符号链接。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-14-Ob0EFV/prefix --python python`。
- **预期：** 冷启动退出 0、核对产物身份；随后使用匹配工具运行 A-T005-01 fat 实例和 A-T007-01 存储方法取址拒绝。任一失败计为第十四次并停止冷启动。
- **授权计数：** 这是第二轮五次授权的第 5 次（总第 14 次），也是剩余最后一次。此前 GDB 诊断已定位调用链；成功分支路径副本修正尚未经匹配工具验证。
- **实际结果：** 阶段 `build-yianc-python-recovery` 与 `build-anx-python-recovery` 退出 0，随后 `build-yian-fmt-seed-anx` 以退出 1 失败，仍输出 `yian: panic: invalid type ID`。命令日志 `build/toolchain-workflows/cold-20261224T150431Z-3793120-175d2360/commands.jsonl`；stage 位于 `build/toolchain-workflows/cold-20261224T150431Z-3793120-175d2360/stage/bundle/bin/`。隔离前缀无发布产物。
- **修正结论：** 新源码包含 `method_receiver` 成功分支中的 `steps.clone()`，但相同 panic 仍出现；该复制修正无效。后续 GDB 诊断确认返回路径源地址被 lookup 内的描述文本清理释放。已在源码中删除 `deref_path_prefix` 副本并将原路径截断后移交；#14 staged 工具不含此新修正。第二轮五次隔离冷启动授权已全部使用，后续冷启动必须另行授权。

### A-X002 第十五次隔离冷启动（用户新授权 1/1，失败，按指示停止）

- **输入与命令：** 当前 checkout；新隔离前缀 `/tmp/yian-type-inference-cold-15-rjYbtv/prefix`，启动前确认不存在且不是符号链接。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-15-rjYbtv/prefix --python python`。
- **预期：** 冷启动退出 0、核对工具与源码身份；成功后运行计划指定的 A-T005-01 和 A-T007-01。失败则停止。
- **授权计数：** 用户在第十四次失败后新授权一次隔离冷启动，计 1/1；用户明确要求失败即停止。
- **实际结果：** `build-yianc-python-recovery` 与 `build-anx-python-recovery` 退出 0，随后 `build-yian-fmt-seed-anx` 退出 1，输出 `yian: panic: invalid type ID`。这次运行包含 `steps.truncate(receiver[1])` 修正，仍未能通过。日志：`build/toolchain-workflows/cold-20261224T161225Z-3809875-b0ef32da/commands.jsonl`。没有发布工具，A-T005-01 和 A-T007-01 未运行；未重试。临时前缀及本次 `fmt/build/.anx-cache` 已清理，原有 `app`、`compile.log`、`pkg.json` 保留。


### A-X002 第十六次隔离冷启动（2026-12-25，新授权 1/1，失败即停）

- 实现。lookup_method_checked 在同一块登记 rollback 和 commit，私有 select_method_path 只填充传入的路径并返回选中的方法。三个调用点均登记 defer 清理，去掉已释放路径上的 clone。相关原生源码和调用文档 git diff --check 通过。
- 验证。用户授权一次隔离冷启动和成功后的两个局部用例。执行 `conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-inference-16-5IYDjl/prefix --python python`。yianc、anx 恢复成功。build-yian-fmt-seed-anx 退出 1，本次未见 invalid type ID，在 lib/src/core/io.an:87 的 String.from(self.msg.as_str()) 报 E404。没有发布产物，原崩溃修复未获完整运行验证。A-T005-01、A-T007-01 未运行，没有重试。
- 日志 `build/toolchain-workflows/cold-20261224T162228Z-3813038-08132d99/commands.jsonl`。本次新增 fmt 缓存移至临时目录，原有构建文件保留。
- 错误定位与修正。用该次 staged 工具执行获批的 `anx check fmt --raw-pointers -O2`，确认诊断为 `Unknown static method call 'from' on String`。临时单文件 `yianc --check --raw-pointers` 探针中，`String.from("x")` 通过，而 `String.from(value.as_str())` 复现 E404。源码审查定位到候选输入中的嵌套 `as_str()` 因当前候选的 expected result 不符返回 `NoSuchMethod`；`source_method_candidate` 将该错误直接传播，阻止后续 `From<str> for String` 候选。已在 `candidate_input_error` 将 `NoSuchMethod` 归为当前候选拒绝，让搜索继续。任务文件 `git diff --check` 通过，临时探针已删除。staged 工具早于这项改动，未能验证修正；冷启动授权仍是 1/1 已失败，不能重跑。

### A-X002 第十七次隔离冷启动（2026-12-25，新授权 1/1，失败即停）

- **授权与输入：** 用户授权一次隔离冷启动以验证 `NoSuchMethod` 候选修正，并明确要求失败即停。使用新前缀 `/tmp/yian-type-inference-cold-17-b4bU2B/prefix`；不复用日常安装。
- **预期：** staged `yianc` 与 `anx` 恢复构建成功，fmt seed 构建退出 0；如失败则停止，不运行后续探针。
- **实际结果：** `build-yianc-python-recovery` 和 `build-anx-python-recovery` 均退出 0。`build-yian-fmt-seed-anx` 退出 1，在 `lib/src/core/str.an:136` 报 `Unknown method call 'len' on u8[]`。本次未再报告 `io.an:87` 的 `String.from` E404；这只说明构建推进到下一处诊断，不代替完整验证。未发布工具，A-T005-01、A-T007-01 未运行。
- **日志与停止：** 日志为 `build/toolchain-workflows/cold-20261224T163917Z-3819786-1d37f6e0/commands.jsonl`。隔离前缀不存在；本次新建的 `fmt/build/.anx-cache` 已清理，原有 `app`、`compile.log`、`pkg.json` 保留。按授权失败即停，没有诊断、修改或重跑。
- **后续局部诊断与修正：** 用第十七次 staged `yianc` 的单文件检查确认 `Vec<u8>.as_slice().len()` 通过，而 `same(0, values.as_slice().len())` 报同一 E404。后者让 `len()` 的外层 expected 为未解泛型 `T`。`result_matches` 原先只将错误占位视为开放目标，因而把 `u64` 返回值筛掉；现对含泛型的 expected 同样暂缓筛选，不建立替换，交由外层调用根据实参类型推断。修正后的 `git diff --check` 通过；第十七次 staged 工具早于此改动，尚无原生行为复核。下一次冷启动需另行授权。

### A-X002 第十八次隔离冷启动（2026-12-25，新授权 1/1，失败即停）

- **授权与输入：** 用户授权一次隔离冷启动验证 `result_matches` 的开放 expected 处理，并明确要求失败即停。使用新前缀 `/tmp/yian-type-inference-cold-18-p5YK4A/prefix`；不复用日常安装。
- **预期：** staged `yianc`、`anx` 恢复构建成功，fmt seed 构建退出 0；如失败即停止。
- **实际结果：** `build-yianc-python-recovery` 和 `build-anx-python-recovery` 均退出 0。`build-yian-fmt-seed-anx` 退出 1，在 `bootstrap/toml/src/parse.an:72` 报 `No matching implementation of trait 'Index' for type 'Vec<u8>'`。未再报告 `str.an:136` 的 `len` E404；构建推进到另一处诊断不能代替完整验证。A-T005-01、A-T007-01 未运行。
- **日志与停止：** 日志为 `build/toolchain-workflows/cold-20261224T171206Z-3827822-5c7c39f0/commands.jsonl`。隔离前缀不存在；本次新建的 `fmt/build/.anx-cache` 已清理，原有构建文件保留。按授权失败即停，没有诊断、修改或重跑。

### A-X002 第十九次隔离冷启动（2026-12-25，无限次授权序列 1，失败后继续）

- **授权与输入：** 用户明确授权无限次隔离冷启动。新前缀 `/tmp/yian-type-inference-cold-19-INRpXr/prefix` 初始不存在。运行前 `fmt/build/.anx-cache` 也不存在。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-19-INRpXr/prefix --python python`。
- **阶段结果：** Python 恢复构建 `yianc` 与 `anx` 均退出 0。seed `anx build /home/zhx/workspace/yian/fmt --raw-pointers -O2` 退出 1，在 `yianc/src/frontend/desugar/propagation.an:64` 报 E499，无法从 `&validator` 推断 `try_walk` visitor 泛型。冷启动未发布工具，前缀不存在；日志为 `build/toolchain-workflows/cold-20261224T172957Z-3832918-9e9be764/commands.jsonl`。本次首次创建了 `fmt/build/.anx-cache`。
- **最小语义探针：** 用 staged `yianc` 执行 `--check --raw-pointers --compiler-root .`。`Vec<u8>[0]` 与 `let wide: i64* = &1` 均退出 0，确认原 `Index` E499 消失且地址字面量用法保留。另一个最小泛型方法探针中，`try_walk<Error>(&visitor)` 复现“cannot infer generic type”；`try_walk<Visitor, Error>(&visitor)` 通过。
- **修正：** `validate_propagation` 现调用 `program.try_walk<ContextValidator, DesugarError>(&validator)`，只补足此调用的 visitor 类型，不改变 `Walk` 契约。下一次隔离冷启动继续验证。

### A-X002 第二十次隔离冷启动（2026-12-25，无限次授权序列 2，失败后继续）

- **输入与命令：** 新前缀 `/tmp/yian-type-inference-cold-20-VHUTCd/prefix` 初始不存在。清理第十九次首次生成的 `fmt/build/.anx-cache` 后，运行 `conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-20-VHUTCd/prefix --python python`。
- **阶段结果：** `build-yianc-python-recovery` 和 `build-anx-python-recovery` 均退出 0；formatter seed 退出 1，在 `yianc/src/frontend/ast/node.an:15` 的泛型 `Node<D>` 派生遍历内，`self.data.try_walk<E>(visitor)` 报 E499，无法推断 visitor 泛型。未发布工具，前缀不存在；日志为 `build/toolchain-workflows/cold-20261224T173912Z-3835477-8b070c6b/commands.jsonl`。这次新建了 `fmt/build/.anx-cache`。
- **静态修正：** `ast/walk.an` 的结构体、枚举、`Option<T>` 和切片递归调用现显式传 `<V, E>`。`imports.an`、`restricted.an`、`propagation.an` 及 `yianc/tests`、LSP 的指针 visitor 调用也显式传入 visitor 类型与错误类型。接口未变；任务范围 `git diff --check` 通过。下一次冷启动继续验证。

### A-X002 第二十一次隔离冷启动（2026-12-25，无限次授权序列 3，失败后继续）

- **输入与命令：** 新前缀 `/tmp/yian-type-inference-cold-21-XyY7Ys/prefix` 初始不存在。清理第二十次新建的 `fmt/build/.anx-cache` 后，运行 `conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold-21-XyY7Ys/prefix --python python`。
- **阶段结果：** `yianc` 与 `anx` 恢复构建退出 0。formatter seed 在 `yianc/src/frontend/desugar/propagation.an:13` 报 E499，无法推断 `body.try_walk<DesugarError>(self)` 的 visitor 泛型。未发布工具，前缀不存在；日志为 `build/toolchain-workflows/cold-20261224T174615Z-3838030-6b7b92c7/commands.jsonl`。本次新建 `fmt/build/.anx-cache`。
- **修正：** `ContextValidator.callable` 与闭包 capture 遍历现都显式传 `<ContextValidator, DesugarError>`。这次 formatter seed 已越过前两轮的索引、顶层 visitor 和泛型派生递归错误。下一次隔离冷启动继续验证。

### A-X002 第二十二次隔离冷启动（2026-12-25，无限次授权序列 4，需修订契约）

- **输入与命令：** 新隔离前缀 `/tmp/yian-type-inference-cold-22-1MaqXK/prefix` 初始不存在。清理第二十一次新建的 `fmt/build/.anx-cache` 后运行冷启动。日志：`build/toolchain-workflows/cold-20261224T175017Z-3839275-74942550/commands.jsonl`。
- **阶段结果：** `yianc` 和 `anx` Python 恢复构建均退出 0；formatter seed 退出 1，在 `yianc/src/frontend/artifact/yast.an:605` 报 E499，无法从匿名 closure 推断 `try_alloc_slice_with<F, T, E>` 的剩余泛型。隔离工具未发布；本次新建 `fmt/build/.anx-cache`，下一次冷启动前需清理此新目录。
- **最小探针：** 使用本次 staged `yianc` 的单文件 `--check --raw-pointers --compiler-root .` 检查同签名 Region 调用。完整省略泛型列表报 E499，具体闭包类型可得但 `T/E` 仍无绑定；`try_alloc_slice_with<_, u64, str>` 在语法阶段报 E202，现有方法泛型参数位置不接受 `_`。
- **契约冲突：** D002 要求显式列表完整且不得用外层结果回填；`F` 是匿名闭包类型，调用点无法写出。`alloc_slice_with<F,T>` 和 `try_alloc_slice_with<F,T,E>` 的 YAST/标准库测试调用都显式写结果类型参数并依赖 `F` 由 callback 推断。沿现计划继续需选择一项：修订 D002，允许完整列表中以 `_` 显式留出由输入绑定的位置；或保留 D002 并修改标准库回调 API，使调用点能提供完整且可写的类型实参。该决定涉及已确认语言语义或公共标准库 API，暂不实施。
- **修正方向：** 用户选择保留 D002 并调整 Region 公共 API。v3.23 将两项方法统一为显式上下文引用加函数指针：`alloc_slice_with<C,T>(count, context:C&, init:fn(C&,u64)->T)` 与 `try_alloc_slice_with<C,T,E>(count, context:C&, init:fn(C&,u64)->Result<T,E>)`。staged `yianc --check` 探针确认普通和泛型回调都能从上下文与函数指针签名推断方法泛型，调用时不必写方法泛型列表；泛型 callback 函数地址仍显式实例化。迁移标准库实现、YAST、所有仓库调用点及产品文档。

### A-X002 第二十三次隔离冷启动（2026-12-25，无限次授权序列 5，失败后继续）

- **输入与命令：** 新临时前缀 `/tmp/yian-type-inference-cold23-X6hFrt/prefix`。运行 `conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold23-X6hFrt/prefix --python python`。日志在 `build/toolchain-workflows/cold-20261224T192023Z-3863486-90f78d08/commands.jsonl`。
- **阶段结果：** Python 恢复编译器在构建 `yianc` 的 LLVM 生成期间退出 1，`llvmlite` 报参数列表越界；未发布原生工具。诊断将调用定位到 `yianc/src/frontend/artifact/yast.an::decode` 的 `try_alloc_slice_with`：callee 需要接收者、count、context、callback 四个 LLVM 实参，实际发出三个。
- **根因与修正：** 原始 CFG 有四个实参，但回调类型为 `PointerType(FunctionType)`，并被 `is_zst` 删除。HIR 和候选输入仍是正确的 `FunctionPointerType`；Python `ValueLowerer.resolve_addr_fat` 先对非 place 的 `HIR.Ty` 建临时地址，早于后面的 FunctionType 分支。现已在该分支之前识别函数项并直接调用 `build_func_ptr`。单文件 Pyright 退出 0；`git diff --check` 退出 0。修正后的恢复构建和原生行为待下次隔离冷启动。

### A-X002 第二十四次隔离冷启动（2026-12-25，无限次授权序列 6）

- **输入与命令：** 新隔离前缀 `/tmp/yian-type-inference-cold24-OaSXh3/prefix`。命令：`conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold24-OaSXh3/prefix --python python`。工作流日志：`build/toolchain-workflows/cold-20261224T192023Z-3863486-90f78d08/commands.jsonl`。
- **冷启动结果：** 退出 0 并发布 raw、`-O2` 的 `yianc`、`anx`、`yian-fmt`。用 `scripts/_toolchain/identity.py` 对照当前 checkout，三项组件源码摘要和资源摘要均与 `.build-info` 相同；三个二进制 SHA-256 也与其 artifact 摘要一致。`yianc` 源码摘要 `5c72f9f0edb78e312a05171532bed2caa183a5b249535f5da89d4ebf9a5f2d7f`，`anx` 为 `6d9b7d1c8eb6dbad0cb9b58b785c28a45520d375e15b7f92c43342d12911c8e3`，formatter 为 `bf7229b079c66142ab858be51c545ea732f4b260aee3829a5f7c359c26fbd198`，资源为 `bb170b17574c0ba26903ecf92bec754eb5600492e6c8552fdefd017c876e4501`。
- **获准语义检查：** 使用该匹配前缀执行 `conda run --no-capture-output -n yian-env env YIAN_ROOT=/home/zhx/workspace/yian YIANC=/tmp/yian-type-inference-cold24-OaSXh3/prefix/bin/yianc /tmp/yian-type-inference-cold24-OaSXh3/prefix/bin/anx check yianc --raw-pointers -O2`，退出 1，输出 `yian: panic: selected method candidate has no prepared arguments`。此检查不是构建。GDB 在 staged `yianc` 的 `method_receiver` 中捕获 panic；相邻调用序列中的 51 字节消息与该 panic 文本相符。
- **静态原因与状态：** source/HIR candidate check 将准备列表存到输入阶段规范化的 `instance` 键；`collect_methods` 随后检查 trait conditions，再归一化候选并把最终 `candidate` 放进 lookup 结果。lowering 只按最终方法 TypeId 取 prepared map，之间没有键关联回调。当前证据未定位到单个调用表达式，但把 panic 限定在 `method_receiver` 的已选实例构造路径。P001 v3.25 提出 `MethodInputCheck.candidate_complete(prepared_method, selected_method)`，回调只关联现有 HirId、不会重跑输入；这是包内跨模块新契约，实施待确认。A-T005-01、A-T007-01 尚未运行，A-X002 还未完成。

### A-X002 第二十五次隔离冷启动（2026-12-25，无限次授权序列 7）

- **输入与命令：** 清除上次运行产生的 `fmt/build/.anx-cache` 后，以新前缀 `/tmp/yian-type-inference-cold25-FzzbwO/prefix` 运行 `conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold25-FzzbwO/prefix --python python`。
- **冷启动结果：** 退出 0，发布与当前源码匹配的 `yianc`、`anx` 和 `yian-fmt`。`yianc`、`anx`、formatter 的源码摘要依次为 `e9044420a0a834cbdec1315e1189af8350ca0d2b989ff29172bf978340788ba0`、`39fffbd4b088e99e7d271236eb23412d99b036bb9e9449e2589cfd6be272b057`、`d78f81be8a1474ecef3cd9c27ddd2b4054cc4c9125b96f0c86f3fc822aae199b`；资源摘要为 `bb170b17574c0ba26903ecf92bec754eb5600492e6c8552fdefd017c876e4501`。三项 artifact 摘要与 `.build-info` 一致。
- **修复与语义检查：** `MethodCandidate` 保存输入阶段 normalized method key；通过条件、期望结果、可见性及最终候选选择后，`candidate_complete` 将已准备参数列表重挂到最终 TypeId。Source/HIR 两种输入路径都通过 `remove_entry` / `insert_or_replace` 转移列表并显式释放被替换值。使用该匹配前缀运行 `anx check yianc --raw-pointers -O2`，退出 0；原 `selected method candidate has no prepared arguments` panic 消失。两个受影响源码文件的 `yian-fmt --check` 与 `git diff --check` 通过。

### A-T007-02 D007 对象目标顺序探针（cold25 工具，后续源改动前）

- **输入与结果：** 单文件 `View<u64>` 唯一实现探针中，`read(1u64, &item)` 正序退出 0；`read(&item, 1u64)` 反序也退出 0，但 D007 §5.2/§8.7 要求反序报告推断不足。这个结果不满足计划，A-T007-02 未通过。
- **静态原因：** `calls.an::call_with_receiver_arguments` 按源顺序调用 `infer_input`，但 `infer_constraint` 对当前输入无法绑定的开放目标仍返回成功；后面的实参绑定 T 后，`call_values` 才把较早的 `&item` 转为 `View<u64>&`。该延后交付让后项补全了前项目标。
- **修正：** `ty/arguments.an` 新增私有 `has_unbound_input_target`，只标记当前约束仍含当前声明未绑定泛型的情况。非字面量输入经过结构推断后若目标仍未定，且源类型与该开放目标不兼容，则在当前输入位置报告推断不足。已绑定目标、同形已有对象和数值字面量待定路径不走此拒绝。无接口或 D007 规则改动。格式与空白检查通过；新匹配工具行为待验证。

### A-T007-02 剩余局部验收（cold27 匹配工具）

- **指定单文件：** `fmt/fstring_basic.an`、`try/generic.an`、`associated_types/condition_projection.an` 均编译并运行退出 0。`std/core/ops/deref.an` 原件在第 113 行旧断言 `first(if ..., i)` 因 E401 拒绝：前序分支目标不能由后项补齐。临时副本只删除该旧断言后，下一条 `first_pair((&i, &n), i)` 在第 113 行因 E401 拒绝；临时副本删除这两条顺序依赖断言后，剩余文件编译运行退出 0。仓库 fixture 未改。
- **生成调用与对象顺序：** 临时 `Vec<u64>` 程序用 `push(7)` 写入后读取 `values[0]`，编译运行退出 0；使用预lude `Vec`，没有导入警告。正序 `read(1u64, &item)` 完整编译运行退出 0；反序 `read(&item, 1u64)` 单独 `--check` 在 `&item` 处以 E402 拒绝。探针文件及输出目录均在 `/tmp`，运行后删除。

### A-T005-03 与 A-T006-01/02/03 局部验收（cold27 匹配工具）

- **工具身份：** 使用 `/tmp/yian-type-inference-cold27-38mKlS/prefix/bin/yianc`，资源根为当前 checkout。复核 `.build-info`：yianc、anx、formatter 二进制摘要与 artifact 摘要相等；三个组件源码摘要及资源摘要均与当前 checkout 相等。
- **A-T005-03 正例：** 临时程序定义 `make<T>() -> Option<T>`、`identity<T>(T) -> T` 与 `Box<T>`；`make<u64>()`、`Option<u64>.None`、`identity(p)` 交付 `u64[]`、`identity<u64[]>(p)` 及 `Box(value=p)` 均编译且运行退出 0。相同长度为 2 的 identity 两式中，`identity(p)` 的 HIR 是 `Cast(Call(...))`，`identity<u64[]>(p)` 是 `Call(Cast(argument))`；对应源码行为分别为返回后转换和传入前转换。
- **A-T005-03 负例：** 目标类型为 `Option<u64>` 的 `make()` 与 `Option.None` 均以 E499 报泛型无输入证据；将 `Box(value=p)` 交付给 `Box<u64[]>` 以 E401 拒绝，诊断为期望 `Box<u64[]>`、实际 `Box<u64[2]*>`。
- **A-T005-03 Box-return 补充：** 独立临时定义 `make<T>() -> Box<T>`。`make<u64>()` 和 `&make<u64>` 的目标签名均完成实例化并编译；调用放在 `if false` 中，故该 `@panic` 占位函数未被运行。目标接收 `make()` 和无目标 `let value = make()` 均在调用处 E499；`fn() -> Box<u64>` 也不能替 `&make` 推断泛型，E499。临时探针程序退出 0 只证明编译和未执行分支行为，不声称运行过 `make`。
- **A-T006-01：** 有标注 `[p,q]` 及带相同目标的 if 两分支均编译运行退出 0；无标注 `[p,q]` 以 E499 拒绝，`let values: u64[][2] = identity([p,p])` 以 E401 拒绝。对 §8.3 的 f/g，p 先时 `f(if p else r)` 和 `g([p,r])` 均以 E401 在 r 处拒绝；r 先时 `f(if r else p)` 与 `g([r,p])` fat 编译运行退出 0，raw 各以 E499 拒绝 p 到 slice 的转换。第一次 probe 的 `g([r,p])` 断言误写为长度 3；修正为两个 slice 的长度和 4 后运行通过，编译行为未变。人工核对 `aggregate_argument_conversion.an:137–141`：内层 loop 的 `break 1` 由 `let n: u64` 接收；两个数组 `break` 都属于外层 loop，外层调用提供数组目标。
- **A-T006-02：** 计划指定的 `tests/basic/closure/pass_generic.an` 编译运行退出 0。Callable 负例通过 `StandardCallable<(u64,)>` 的关联输出查询，给泛型 `invoke` 传入返回 `()` 的闭包并要求外部结果为 `u64`；检查以 E401 拒绝 `()` 到 `u64`。其实参泛型 `F` 先由闭包自身类型绑定，形参不提供函数指针目标，因此没有闭包到函数指针的转换入口。
- **A-T006-03：** 固定消费者的 `[[0u64,0,0],[0,0,0]]` 与 `[[0u64],[1+2]]`、`zero([],1u64)` 编译运行退出 0。无目标 `[]` 以 E499 报空数组缺元素类型；`u64[1]` 接收 `[]` 以 E499 报数组长度冲突。手工核对：保存后的 row 已闭合，之后的调用目标不能重建其类型；裸 `identity` 的 T 在输入处按源类型闭合，之后结果目标只能筛选或转换完整返回值；`zero` 的第二个同次输入可为此前空数组的 T 提供等式，数字字面量在同次输入完成后才默认化。

### A-T007-03/04/05 局部验收（cold27 匹配工具）

- **A-T007-03 运行探针：** 两个同级 trait `MarkLeft`/`MarkRight` 都实现 `mark`。交换 impl 声明次序后，`target.mark()` 两种输入都在方法名处以 E499 报歧义；限定调用 `MarkLeft.mark<Target>(&target)` 与 `MarkRight.mark<Target>(&target)` 分别运行得到 11 与 22。接收者链探针中，`Narrow.rank` 返回 u32、经 Deref 可达的 `Far.rank` 返回 u64；外部目标 u64 选择远处结果 307。`Wide.rank` 与 `Far.rank` 都返回 u64 时选择近处结果 27。带副作用的接收者函数和实参函数各计数 1，确认获选 HIR 各执行一次。
- **A-T007-04 静态核对：** `lookup_method_args(None)` 形成 `MethodInputs.Unspecified`，不校验参数个数；`Some(empty)` 是已知零个类型实参，必须与零形参匹配；`Some(types)` 做已知 TypeId 的 `match_types`；源码实参经 `MethodInputs.Checked(SourceMethodInput)`，生成 HIR 经 `Checked(HirMethodInput)`，分别保留表达式与既有节点的交付路径。`expected=None` 不筛结果；`Some(type)` 只在完整候选阶段调用结果匹配，不参与绑定。`query_budget` 在 `lookup_method_checked` 开始时取一次实现表大小；直接轮先遍历接收者链，只有自然无解后才按近到远执行 contextual 轮；预算耗尽会先报超限，不进入 fallback。D=1 时根直接命中不消耗步数；根无解后可消费一次内建解引用并在新层直接命中，若还需要第二步则超限。A→B→A 在检查 B 命中前停止扩展，若 B 无解并将下一步指回 A 则报循环。较远直接候选先于较近 contextual 候选；静态调用 `allow_receiver_deref=false`，仍在根层进行参数 contextual 检查。代码依据 `method_lookup.an::select_method_path`、`collect_method_round`、`lookup_method_candidates` 与 `trait_solver.an::query_budget`/`solve_trait`，没有添加预算开关。
- **A-T007-05 运行探针：** 从 `condition_projection.an` 缩减的相同 `Item` 投影重入在方法调用处报 `associated type projection cycle: Item -> Item`；`Wrap<T>.Item = Wrap<Wrap<T>>` 配合 `T.Item: Check` 的持续增长输入在同一处报 `associated type projection depth limit exceeded`。两项均退出 1，未崩溃或挂起。
- **A-T007-05 人工核对：** `solve_trait` 以规范化 `(target, trait)` 检查当前 active stack，再检查 `depth >= budget`，并在返回时 pop；相同 sibling 查询不同时活跃，先完成后不误报循环。必要条件中的 `solve_trait(...)?` 以及 `collect_methods`/`collect_method_round` 的错误传播使循环或超限中止当前查询，即使同组另有已完整候选也不会降级；普通 `Unmatched`/`Unsatisfied` 仅淘汰本候选。`collect_method_round` 选中 direct priority 后立即返回，未进入的 contextual group 不执行查询。D=1 推演基于上述入口检查次序；没有调低或注入预算。

### A-X002 第二十六次与第二十七次隔离冷启动（2026-12-25，无限次授权序列 8–9）

- **第二十六次：** 清理本次之前生成的 `fmt/build/.anx-cache`，以 `/tmp/yian-type-inference-cold26-51l3ob/prefix` 冷启动，退出 0。当前 yianc/anx/formatter 源码摘要为 `615b2c1d4e751ad2011d5e5f6aa23b4b28d468600860daf416dc6e5046ca067c`、`04af2b72fd035b478e2c81cb3346444a67e95d95e0a49954bc11f5422c4a83a6`、`5ceb7b97ad145db5315dd0745c57116f202a7a1afc0bfcd6b7332865176ed326`；资源摘要与源码一致。`anx check yianc --raw-pointers -O2` 退出 0。该版对象顺序探针显示正反序都退出 0。
- **第二十七次：** 为修正开放目标检查将 `compatible` 改为只允许已同型或 Never 的直接交付；trait-object 转换须等目标固定。清理 `.anx-cache`，以 `/tmp/yian-type-inference-cold27-38mKlS/prefix` 冷启动，退出 0。源码摘要为 yianc `30725da354db201e6a53b1a8e6b29397b82e778d9c876f1248ebcab272d041f5`、anx `3317686ff5880e9c27047bde282b5bd4294cabf491224b0e8a5b68064787b6e2`、formatter `e653ce0c8c1a37412d348763f15f0b87751d285d19bad9e5a2f6e38a23cf7396`，资源摘要匹配。`anx check yianc --raw-pointers -O2` 退出 0。正序 `read(1u64, &item)` `--check` 退出 0；反序 `read(&item, 1u64)` 在 `&item` 处 E402，退出 1，符合预期。

### A-X002 第二十八次隔离冷启动（2026-12-25，无限次授权序列 10，最终通过）

- **命令与前缀：** `conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh --prefix /tmp/yian-type-inference-cold28-UOAo86/prefix --python python`，退出 0。冷启动以独立临时前缀发布工具；既有 `fmt/build/.anx-cache` 被保留。命令记录为 `build/toolchain-workflows/cold-20261224T192023Z-3863486-90f78d08/commands.jsonl`。
- **身份：** yianc 源码/产物摘要分别为 `929019ab43ce730a827ca385d417915e0f716756f84a79cd5bb02a6e08059a95` / `8ab71a3bd04f11488821f16c97da6797dafd54339ad5b980a8c13a6fd68da83d`；anx 为 `8e6d8450945dec8742f17c8f195e0bda4e197614055a3b63dbc5078b51f1148e` / `1d0d0a53ef685a4a09f4ef6b1bb31c25846c6733293d897f475e88b234115c71`；formatter 为 `d7334474bdb718b3fe3623a6cbb114900ed824d05f5765738b738d04b98559c6` / `17e64a76bdef27f9eac68ac21878cee8a754e1a7d70c48341d00ac2bec984dff`；资源源码摘要为 `9d6a0d9d21f75bd7cf3f02e374621751c65de38d3d2ca0dd6bb2dba4d015ba3f`。逐项与当前 checkout 计算结果相等。
- **指定语义验收：** 匹配工具 `anx check yianc --raw-pointers -O2` 退出 0，prepared-method panic 未复现。`aggregate_argument_conversion.an` fat 编译并运行退出 0。`conversion_stored_method_address.err.an` 以 E404 在 `reader.take(&pointer)` 处拒绝。

### A-X001 第五次隔离暖刷新（2026-12-25，用户新授权 1/1，通过）

- **命令与范围：** `conda run --no-capture-output -n yian-env bash scripts/refresh_toolchain.sh --prefix /tmp/yian-type-inference-warm1-2HeBjb/prefix --anx /tmp/yian-type-inference-cold28-UOAo86/prefix/bin/anx --yianc /tmp/yian-type-inference-cold28-UOAo86/prefix/bin/yianc`，退出 0。使用 cold28 已核验 seed，独立临时前缀发布 yianc、anx、yian-fmt、yian-lsp 与共享资源；脚本的 formatter stdin 冒烟和 LSP initialize/shutdown 握手均通过。此前四次失败后，本次是新授权的唯一一次执行。
- **身份与局部项：** 四个组件的源码摘要与二进制摘要均分别匹配当前 checkout 与 `.build-info`；共享资源源码摘要匹配。暖工具运行 `anx check yianc --raw-pointers -O2` 退出 0。A-T004-02 one-past-slice fixture 编译成功，程序按预期以 S002 退出 1。A-X001 通过，无重试。

### A-T005-01、A-T005-02 与 A-T007-01 当前源复验（cold27 匹配工具）

- **A-T005-01：** `aggregate_argument_conversion.an` fat/raw 均编译运行退出 0。临时省略 `take<u64[][2]>` 的泛型列表后，E499 定位第二个数组元素，退出 1。
- **A-T005-02：** `generic_conversion.an` fat/raw 均编译运行退出 0，覆盖完整正例与调用顺序。临时 `row_width(&grid, 0)` 在 `0` 处 E401（期望 `u64[2]`）；临时逆序 `PointerPair(ptr=ptr, value=row)` 在 `row` 处 E401（期望 `u64`），均退出 1。
- **A-T007-01：** `slice_method_conversion.an` fat 编译运行退出 0。raw 原件的 `counter.count(pointer)` 以 E499 拒绝 pointer-to-slice；临时改传已有 `elements: u64[]` 后 raw 编译运行退出 0。完整 `generic_conversion.an` fat/raw 正例退出 0；`seeded(0i32, ap)` 在后续 `ap` 处 E401，`reader.seeded(0i32, ap)` 以 E404 淘汰候选。`conversion_stored_method_address.err.an` 在 fresh `&pointer` 处 fat/raw 均 E404；去掉 fresh 调用后，stored pointer 的单独变体 fat/raw 也均 E404。所有临时文件和输出在 `/tmp` 并已删除。

### A-T005-01、A-T005-02、A-T007-01 与 Region 局部验收（cold24 工具）

- **工具身份：** 均使用 `/tmp/yian-type-inference-cold24-OaSXh3/prefix/bin/yianc`，以 `--compiler-root .` 读取 checkout 资源；fat 命令省略 `--raw-pointers`，raw 命令显式传该选项。每项输出在独立 `/tmp` 目录并于运行后删除。
- **A-T005-01：** `tests/basic/array/aggregate_argument_conversion.an` 在 fat、raw 下均编译退出 0、程序退出 0。临时副本把 `take<u64[][2]>(&pair_views, [second_pointer, pointer])` 改为整表省略；`--check` 退出 1，E499 定位在第二个数组元素，报告数组元素类型不兼容。该负例符合输入先固定、后续不回溯的预期。
- **A-T005-02：** `tests/basic/array/generic_conversion.an` 在 fat、raw 下均编译和运行退出 0。临时 `row_width(&grid, 0)` 副本退出 1，E401 指向 `0`，要求 `u64[2]` 但得到 `IntLiteralType`。临时省略逆序 `PointerPair<u64[2]>(ptr=ptr, value=row)` 的列表后退出 1，E401 指向 `row`，要求 `u64` 但得到 `u64[2]`。
- **A-T007-01：** `slice_method_conversion.an` fat 编译和运行退出 0。raw 原文件在 `counter.count(pointer)` 处以 E499 拒绝 `u64[3]*` 到 `u64[3][]`，符合 D004 的 raw 模式限制；临时最小合法变体改传已构造的 `elements: u64[]`，raw 编译和运行退出 0。复用 `generic_conversion.an` 的函数 `seeded(0, ap)`、方法 `reader.seeded(0, ap)` 均随 fat/raw 正例通过；`0i32` 函数变体以 E401 拒绝，方法变体以 E404 拒绝。`conversion_stored_method_address.err.an` 在 fat/raw 下均于新取址 `reader.take(&pointer)` 以 E404 拒绝；单独保留存储实参 `reader.take(stored)` 的 fat/raw 临时变体也均以 E404 拒绝。
- **A-T008-03 Region 最低要求：** `region.an`、`region_error.an` 均编译、运行退出 0。`region_capacity_try.an` 编译退出 0，运行退出 1 并报告预期的 R001 allocation size overflow；输出没有 `initializer must not run`，确认容量失败早于 callback。A-T008-03 的 86 行逐项清单与文档、格式核对仍未完成。
- **探针构造纠正：** 第一次把函数负例替换成 `0i32` 时，字面串命中数护栏拒绝生成文件；随后从唯一完整断言行构造并得到上述 E401。中间一次缺失临时输入造成的 panic 是命令输入路径不存在，不是产品语义证据；临时目录已清理。

### A-T008-03 Region 指定文件复验（cold27 匹配工具）

- **范围与选择：** 使用 `scripts/run_tests.py --suite basic --implementation native --pointer-mode fat --prefix /tmp/yian-type-inference-cold27-38mKlS/prefix`，分别用完整相对文件名过滤三次；每次 runner 都报告恰好选择 1 个 test。
- **结果：** `std/collections/region.an@fat`、`region_error.an@fat`、`region_capacity_try.an@fat` 各 1/1 通过。前两项覆盖 callback/context、重入及首错后资源保持；容量溢出项匹配预期 exit 1/R001，预期输出中没有 callback 的 `initializer must not run` 字样。
- **边界：** 仅跑 PLAN 指定的三份 fat-pointer 单文件测试；没有运行 Region 目录或 basic suite。86 行逐项证据已写入上方清单，A-T008-03 现在只剩相关中文文档、格式和空白审查。

### A-T008-03 与最终文档/格式复核（cold28 匹配工具）

- `scripts/run_tests.py` 分别用完整相对文件名过滤 `region.an`、`region_error.an`、`region_capacity_try.an`；三次各只选择 1 个 fat 测试并各自 1/1 通过。容量用例按期望退出码 1 且匹配 R001，输出不含 initializer 的副作用文本。
- cold28 formatter 对 `git diff --name-only -- '*.an'` 列出的 41 个修改文件执行 `--check`，结果为 0/41 需要格式化。PLAN §8 对应 86 行逐项核对为 16、15、24、9、10、5、7 行；每行标记探针或人工推演，没有空证据行。受影响的十份中文 grammar/dev 文档与当前调用/签名一致，旧入口静态搜索无命中；`git diff --check` 与 PLAN/REVIEW/PROGRESS 行尾空白检查均通过。

### T008 执行记录（完成）

- **恢复子集：** 变更文件仅为 `python/yianc/analysis/ty/generic_inference.py`。2026-12-24 在 `yian-env` 对该单文件执行 `pyright -p python/pyproject.toml`，退出 0：0 errors、0 warnings、0 informations；工具提示有较新版本，但未安装或更改环境。
- **A-T008-02 Python 分析（本轮重核）：** 五个改动文件 `global_resolve.py`、`context.py`、`symbol.py`、`generic_inference.py` 和 `values.py` 分别用 `pyright -p python/pyproject.toml FILE` 检查，均退出 0，0 errors/warnings/informations。`PYTHONPATH=python python -m yianc.main --compiler-root . --analyze` 对 `aggregate_argument_conversion.an` 和 `generic_conversion.an` 退出 0；临时副本省略 `take<u64[][2]>` 在数组参数处 E499，`row_width(&grid,0)` 变体以 E499 拒绝。此前的当前源码 package probe 仍有效：同包导入 `MethodInputCheck`、`MethodInputResult`、`lookup_method_checked` 并调用通过，跨包导入 E305；alias/function 同包通过、跨包 E305。所有 Python 结果只证明恢复路径，不代替原生证据。
- **Python 包可见性实现：** `PubPackage` 作为恢复符号属性保留，符号和别名仍进入候选导入表，但 `GlobalResolve` 依据 `PackageMap.package_of` 只允许同包使用；派生 recipe 也走同一边界。未配置 package map 时 package-private 导入仍拒绝。三个本轮修改的 Python 文件逐文件 Pyright 通过。两组包探针确认同包 callback 类型/trait/函数及 alias/function 可用，跨包导入被 E305 拒绝。
- **文档与静态核查：** 已清点 `docs/grammar` 和 `yianc/docs/dev` 的 39 个跟踪 Markdown 文件，按计划复核 grammar 02–12、15 与 dev 02、05–09、16。旧入口和全表搜索描述在受影响文档中无残留；函数、方法、聚合和恢复边界均按当前源码叙述。v2.8 后更新 dev 06、07 的接收者链、输入轮次、动态槽与 `in` 调用入口。27 个变更 `.an` 文件的历史格式检查仍有效；本轮 `method_lookup.an` 路径修正未能用匹配 formatter 复查（#14 staged bundle 无 `yian-fmt`，已安装 formatter 对该文件返回 `cannot be formatted`）。`InputConstraint` 字段修正后，`coercion.an` 格式检查为 `0 of 1` 需格式化，2026-12-25 的任务范围 `git diff --check`（排除既有 `README.md`）退出 0。
- **A-T008-01 静态入口清查：** 在 `yianc/src` 按旧符号及导入搜索，`expression_argument`、`convert_function_address`、`lookup_method_with_generics`、`deref_method_with_budget`、`common_target` 均无命中；`conversion.an` 仅保留 package-private `convert_direct`，剩余 `convert` 仅为常量转换，不是 `ExprChecker.convert`。`infer`、`default_type`、`compatible`、`substitute` 均有实际调用，`ERROR_TYPE_ID`、数值字面量占位仍由 lowering、relations 和 coercion 处理。该项为源码静态清查，不代表行为验证。
- **A-T008-04 人工链路审查：** `expression_expected` 做最终交付，`expression_candidate` 只按开放形状降低，`coerce` 通过 `convert_direct` 后才尝试上下文解引用。源码方法从 `method_arguments`/`method_receiver` 将真实 expected 与 `SourceArgument` 交给候选检查器；`lookup_method_checked` 为每个候选克隆替换，方法白名单只含自有泛型，输入依序检查，实例化结果只过滤候选、不添加绑定。失败候选不提交替换；选中候选通过 `MethodInputCheck.candidate_complete(prepared_method, selected_method)` 把已准备的 HirId 关联到条件归一化后的最终 TypeId，不重跑输入；随后从 `prepared` 取一次 HIR，由 `call_values_prepared` 验签名和组装调用。生成调用以已有 HIR 进入同一候选输入边界且 expected 为 None；iterator 的 `into_iter`/`next` 也显式传 None。P003 旧入口在原生源码无命中。A-X002 panic 复现与匹配工具检查为该路径提供运行证据；本段为接口链路审查。
- **A-T008-05 七条静态链审查：** ①结构分解：`types/substitution.an::infer` 以声明白名单限定变量，在克隆替换表上递归比较数组、元组、名义及函数构造，自包含或任一分量失败都不提交。②默认化：`ty/arguments.an::infer_constraint` 先固定开放形状的一种合法解释，独立副本在交付可行后才并入；数值约束留到 `finish_numeric_inputs`，再以 `default_type` 的 i32/f64 规则收口并检查范围。③类型查询：`trait_solver.conditions`、`projection.normalize` 与 method lookup 使用同一有限预算/活跃键；必要查询的循环或超限沿 `Result` 传播，普通候选失败才淘汰。④源码调用：`calls.an` 与 `methods.an` 按书写顺序接收 `SourceArgument`，在调用或候选边界闭合，失败定位到当前输入或未绑定参数。⑤生成调用：已有 `HirId` 进入 `HirMethodInput`/`method_values`，选中候选后由 `candidate_complete` 关联最终 TypeId，再走 `call_values_prepared`；格式化、传播及运算符保留各自现有错误传播。⑥对象构造：`trait_object.an::make_trait_object` 以完整目标检查具体指针/引用的唯一实现及槽，`dynamic_method_arguments` 只按已闭合的槽签名交付；无法实现或参数不符时返回诊断。⑦函数取址：`conversion.an::convert_direct` 只接受已完整显式实例，检查函数指针参数数量、顺序、类型和返回类型后调度；泛型残留或签名不符直接拒绝，不从目标补参。对最终差异复核后，七条链及冷28源码/工具/资源身份一致。
- **当时剩余（cold28 历史快照）：** A-X001 的四次旧授权暖刷新未发布匹配工具，A-F005 当时保持 BLOCKED；v3.60 记录了后续获批的 final3 暖刷新及验收通过。A-X002 已在冷28通过。T008 的 Python Pyright/恢复分析、86 行清单、Region 三项、41 个 `.an` 格式检查及相关中文文档复核均完成。

## 工作进度

|编号|实现|验证|
|---|---|---|
|T001|IMPLEMENTED|LOCALLY_VERIFIED|
|M001|IMPLEMENTED|LOCALLY_VERIFIED|
|T002|IMPLEMENTED|LOCALLY_VERIFIED|
|M002|IMPLEMENTED|LOCALLY_VERIFIED|
|T003|IMPLEMENTED|LOCALLY_VERIFIED|
|M003|IMPLEMENTED|UNVERIFIED|
|T004|IMPLEMENTED|LOCALLY_VERIFIED|
|M004|IMPLEMENTED|LOCALLY_VERIFIED|
|T005|IMPLEMENTED|LOCALLY_VERIFIED|
|M005|IMPLEMENTED|LOCALLY_VERIFIED|
|T006|IMPLEMENTED|LOCALLY_VERIFIED|
|M006|IMPLEMENTED|UNVERIFIED|
|T007|IMPLEMENTED|LOCALLY_VERIFIED|
|M007|IMPLEMENTED|LOCALLY_VERIFIED|
|T008|IMPLEMENTED|LOCALLY_VERIFIED|
|M008|IMPLEMENTED|LOCALLY_VERIFIED|
|T009|IMPLEMENTED|LOCALLY_VERIFIED|

## 验收记录

|编号|结果|证据|
|---|---|---|
|A-T001-01|PASS|86 行规范清单由 PLAN §8 原表逐行生成；组数 16+15+24+9+10+5+7=86，脚本拒绝计数不符；2026-12-24，静态登记。|
|A-T001-02|PASS|2026-12-24 静态调用图记录于 T001 基线证据；源码/测试/工具链/bench/cve 搜索未发现旧入口在 yianc 以外的直接引用。|
|A-T002-01|PASS|cold27 匹配工具：`inference_explicit.an` 编译运行 0；`inference_unbound_function.err.an` 在 `identity(7)` E499。注解初始化、赋值、尾语句和独立语句按实现入口人工追踪。|
|A-T003-01|PASS|cold27 匹配工具：`generics/func.an`、`never_pointer_method.an` 编译运行 0；`same(1,2u64)` 通过，`same(identity(1),2u64)` 在第二项 E401。|
|A-T003-02|PASS|2026-12-24；按 infer_inner/contains_variable 与候选副本人工逐步推导，详见 T003 执行记录；未运行测试。该历史证据不覆盖新增空数组边界。|
|A-T003-03|PASS|2026-12-24；按 Pair/Box 构造绑定、default_type 调用边界、literal_cast 与 integer_fits 人工逐步推导，详见 T003 执行记录；未运行测试。|
|A-T004-01|PASS|cold27：conversion 与 nested_zst fat/raw 编译运行 0；row_slice fat 通过，raw 按 D004 在普通指针到 `u64[3][]` 处 E499；`u64[3]* -> u64[]` 最小正例两模式通过。存储 array/tuple/address 均拒绝；见 T004 记录。|
|A-T004-02|PASS|最终源码工具：`tests/safety/array/conversion_one_past_slice.an` 编译成功、运行退出 1/S002；raw `conversion_ptr_wrong_slice.err.an` 按 D004 以 E401 拒绝。|
|A-T004-03|PASS|cold27：先存切片再取址及显式泛型函数地址均运行 0；直接 `&pointer`、缺少/错误泛型与裸函数项按预期拒绝。见 T004 记录。|
|A-T005-01|PASS|cold27 匹配 `yianc` fat/raw 编译运行 `aggregate_argument_conversion.an` 均退出 0；省略泛型列表的临时变体 E499 定位数组第二元素。见当前源复验记录。|
|A-T005-02|PASS|cold27 匹配 `yianc` fat/raw 编译运行 `generic_conversion.an` 均退出 0；`row_width(&grid,0)` 与逆序省略 `PointerPair` 列表的临时变体均 E401。见当前源复验记录。|
|A-T005-03|PASS|cold27 匹配工具：显式 `make<u64>()`、`Option<u64>.None`、identity 转换位置与 Box 正例通过；准确的 Box-return `make<T>` 与 `&make<T>` 也完成显式实例编译，目标/无目标调用及泛型函数取址均不由结果补参（E499）。HIR 显示 identity 转换分别位于调用后和实参内；`@panic` 体置于未执行分支，未声称运行 make。见 A-T005-03 记录。|
|A-T006-01|PASS|最终源码工具：无目标数值分支正反顺序、match、带值 loop、重复数组及标注聚合目标探针通过；p/r 的分支和 g 的数组顺序按 fat/raw 预期通过或拒绝。人工核对 g 的元素顺序和嵌套 break 归属。|
|A-T006-02|PASS|指定 closure/pass_generic.an 编译运行退出 0；Callable 输出不匹配闭包被 E401 拒绝。泛型 F 保持闭包类型，没有函数指针目标。见局部验收记录。|
|A-T006-03|PASS|最终源码工具：两种无目标嵌套数组、混合元组数组、无目标内建运算和重复数组通过；三类严格聚合冲突、不同长度数组指针、无目标空数组及固定长度冲突按预期拒绝。源码逐项核对 unify 的交换/幂等/结合、已定信息单调性及不执行转换；结果与 §8.3 一致。|
|A-T007-01|PASS|最终匹配工具 fat `slice_method_conversion.an` 与 raw 合法最小变体编译运行退出 0；raw 原件按 D004 拒绝。Generic seed 正例 fat/raw 通过；0i32 函数 E401、方法 E404；fresh/stored method-address fat/raw 均 E404。final3 yianc 产物与执行这些探针的 final2 产物 SHA 相同。|
|A-T007-02|PASS|最终匹配工具下 Vec 写入/索引、View 正序运行均退出 0，反序 E402；fstring、try/generic、condition_projection 运行退出 0。旧 deref 顺序断言按新规范拒绝；移除两条旧断言的临时副本运行退出 0。final3 yianc 产物 SHA 与探针工具一致。|
|A-T007-03|PASS|最终匹配工具下，同级 trait 方法交换 impl 次序仍报歧义，限定调用返回各自标记；近处返回 u32 时选远处 u64，近处返回 u64 时选近处，接收者和副作用实参各运行一次。final3 yianc 产物 SHA 与探针工具一致。|
|A-T007-04|PASS|最终源码静态核对覆盖 None/空列表/仅类型/源码与 HIR 输入、结果筛选不绑定、共享预算、D=1、命中即停、direct 优先和自然结束后 fallback；见下方逐项审查。|
|A-T007-05|PASS|最终源码工具：两种必要条件顺序均保留循环错误；同投影重入和 trait→projection→trait 增长分别报循环/超限；未就绪依赖跳过、兄弟查询复用、近层命中停止均通过。|
|A-T008-01|PASS|2026-12-25 静态清查：`rg` 在 `yianc/src` 对 `expression_argument`、旧地址/方法入口、`common_target`、`unifies`、`condition_order`、`finalize_unified` 和旧预算接口无命中；`unify`、`infer`、`default_type`、`compatible`、`substitute` 与 query-aware helper 均有当前调用者。任务范围 staged/unstaged `git diff --check` 均退出 0；未运行编译或行为探针。包内新 helper 的确认状态见 P005。|
|A-T008-02|PASS|本轮五个变动 Python 文件逐文件 Pyright 均 0 errors/0 warnings/0 informations；两个共享正例恢复分析退出 0，省略 `take` 泛型和 `row_width` 后项负例均退出 1/E499。当前源码同包 `pub(package)` callback/alias/function 通过、跨包导入 E305 的探针证据见 T008 记录；仅 Python 恢复证据。|
|A-T008-03|PASS|最终源码 formatter 检查 48 个改动 `.an` 文件均无需格式化；三个 Region 单文件各 1/1 通过；86 行均有判定和证据，相关中文文档及 staged/unstaged 空白检查通过。|
|A-T008-04|PASS|按最终源码复核综合/检查、统一类型落实、源码/生成方法输入、candidate_complete 和 query-aware 递归链；见下方人工链路审查。|
|A-T008-05|PASS|七条链的责任点、输入证据和失败去向已按最终源码复核；最终 cold run 的源码、工具与资源身份匹配。|
|A-M001-01|PASS|2026-12-24；v3.8 SHA-256、当前差异位置、86 行预期和责任入口已登记于 T001 基线证据；未声称行为验证。|
|A-M002-01|PASS|T002 源码路径审查区分综合与检查，精确正负探针通过；初始化、赋值、尾返回与独立语句不借后续表达式定型。|
|A-M003-01|PASS|匹配源码工具通过 `same([], row)`，并以 E401 拒绝 `same([], 1u64)`；既有数值和聚合证据未被此次 marker 路径修改。|
|A-M004-01|PASS|T004 运行证据覆盖数组视图、raw 拒绝、取址及 one-past S002；源码审查确认生成路径仍执行完整范围检查。|
|A-M005-01|PASS|A-T005-01/02/03 的 matched-tool probes 覆盖函数、方法、结构体和枚举实例；输入顺序决定实例，目标结果不能补缺或回溯。见三项局部验收记录。|
|A-M006-01|PASS|匹配源码工具通过 `[[], row]`、`[row, []]` 与 `if true { [] } else { row }`，各自随后独立核对类型；既有 match、loop、数值分支证据保留。|
|A-M007-01|PASS|同一 QueryContext 的 trait/projection 递归、必要义务错误传播、兄弟查询和有限预算均由源码复核及最终工具探针覆盖。|
|A-M008-01|PASS|旧入口静态清查、七条链审查、最终格式/空白核查和匹配源码冷启动身份均完成。|
|A-F001|PASS|R001 对照 M002/M004/M006 与 A-T007-01；五类转换位置、转换拒绝和安全检查均有记录。|
|A-F002|PASS|R002 对照 M005、A-T003-01 与 A-T007-03；输入顺序证据通过，候选声明顺序交换不改变歧义结果。|
|A-F003|PASS|空数组双向统一、分支汇合、泛型冲突/闭合及隐藏在 tuple index 基表达式中的 marker 均由匹配最终工具验收；既有数值、聚合、match、loop 与算术证据保留。|
|A-F004|PASS|匹配最终工具下循环、超限、顺序互换、依赖跳过、兄弟复用和近层命中通过；§8.6 五行按源码完成推演。|
|A-F005|PASS|cold05 与最终源码身份匹配，A-T009 精确夹具通过；此前 A-T004-02、A-T008-02 的有效证据保留。|
|A-F006|PASS|`unify` 与共享 QueryContext 为唯一决策路径；旧入口静态清查和七条链审查通过。|
|A-F007|PASS|86 行清单计数与规范原表一致且无空证据；本轮失效的无目标聚合证据已改为独立绑定后再检查，受影响行均有精确探针或明确标注的静态推演。|
|A-X001|PASS|用户授权一次后，以 final3 cold 为 seed 隔离暖刷新退出 0；四组件和资源身份匹配，formatter/LSP 冒烟及 `anx check yianc --raw-pointers -O2` 通过；A-T004-02 运行报预期 S002。|
|A-X002|PASS|cold05 退出 0；当前 yianc/anx/yian-fmt 源码摘要、三个二进制摘要及资源摘要均与 `.build-info` 一致。|
|A-T009-01|PASS|最终匹配工具下 `empty_array_unification.an` 编译运行退出 0；`empty_array_unbound.err.an` E402；`empty_array_generic_conflict.err.an` E401，显示 `_[0]`。|
|A-T009-02|PASS|最终匹配工具下 `empty_array_index_unresolved.err.an` 在 `[]` 处报 E402；没有触发 CFG panic。|

### T009 隔离冷启动修复续记（2026-12-25）

- **第 1 次：** 前缀 `/tmp/yian-type-inference-empty-cold-20261225-01/prefix`，run `build/toolchain-workflows/cold-20261225T121238Z-4158742-5497484b`。Python 恢复编译 yianc 时，`yianc/src/identity/types.an:44` 对 `TypeData` 编码缺少 `EmptyArrayElement` 分支，E504；未发布工具。已补编码标签 `empty-array-element;`。
- **第 2 次：** 前缀 `/tmp/yian-type-inference-empty-cold-20261225-02/prefix`，run `build/toolchain-workflows/cold-20261225T121759Z-4160725-3217ed6f`。恢复编译到 `yianc/src/analysis/ty/impl_check.an:397`，`signature_compatible` 缺少 `EmptyArrayElement` 分支，E504；未发布工具。现将其与其它不可比较签名叶类型一起判为不兼容。两次 `fmt/build/app` SHA-256 都保持 `17e64a76bdef27f9eac68ac21878cee8a754e1a7d70c48341d00ac2bec984dff`；均未运行三个夹具。
- **第 3 次：** 前缀 `/tmp/yian-type-inference-empty-cold-20261225-03/prefix`，run `build/toolchain-workflows/cold-20261225T122306Z-4162185-fa3b16ba`。恢复编译报告 `yianc/src/analysis/ty/impl_overlap.an:363` 的 `unify` 缺少 `EmptyArrayElement` 分支，E504；未发布工具。复核该文件后同时发现 canonical signature 需要为 marker 编码独立标签，并让它在 impl 重叠检查中与 Error 一样不能证明候选互斥；`canonical_type` 和两侧/最终 `unify` 分支已同步。
- **续行授权：** 用户明确要求冷启动失败后继续修复直至完成。每轮使用新的临时前缀；成功后核验源码与产物身份，再且仅再运行 `empty_array_unification.an`、`empty_array_unbound.err.an`、`empty_array_generic_conflict.err.an`。不暖刷新，不运行目录、模块或全套测试。
- **第 4 次：** 前缀 `/tmp/yian-type-inference-empty-cold-20261225-04/prefix`，`scripts/bootstrap_toolchain.sh --prefix ... --python python` 在 `yian-env` 退出 0。formatter seed 重写了 `fmt/build/app`，随后以第 2 次冷启动前保存且 SHA 为 `17e64a76bdef27f9eac68ac21878cee8a754e1a7d70c48341d00ac2bec984dff` 的备份恢复；恢复后 SHA 完全一致。
- **工具身份：** `yianc` source/artifact SHA 为 `c294f27ca809850bea2ef4316c0f8acf0a3da2e03bcf16257e1a1f54a4f6dfdd` / `26aee8af1f96038513e770832d5db6c3dca1c15c5e5819005fbd419ba227b92c`；`anx` 为 `e8562a9bc67c74344b5038e5170582a13b6c226ede4bdea0b97ef346c0b41977` / `a864c596b748b098bfcbf2c09a4ffa56d007950bbf147bae5241bd382d00182e`；`yian-fmt` 为 `fa8c2c6e6dc4b591be49ef75a73283a6e41ba49a015cd501bd1c76c7024da64f` / `87b128517792767e18756eed8e88193da90a3e9d53263eb01408bf4cc725c516`。三项源码、产物摘要均匹配 `.build-info`。资源 source/artifact 均为 `9d6a0d9d21f75bd7cf3f02e374621751c65de38d3d2ca0dd6bb2dba4d015ba3f`。
- **精确夹具：** `empty_array_unification.an` 使用无目标绑定、下一语句类型核对，包含左右顺序、`if` 汇合和 `same([], row)`；编译与运行均退出 0。`empty_array_unbound.err.an` 在空数组处 E402；`empty_array_generic_conflict.err.an` 在 `same([], 1u64)` 处 E401。只运行这三个夹具。
- **收尾检查：** 匹配 formatter 检查本轮改动的 `impl_check.an`、`impl_overlap.an`，0/2 需格式化；工作区和索引 `git diff --check` 通过。没有暖刷新、目录测试或全套测试。
- **结项：** T009、A-T009-01、A-X002 通过；M003/M006/A-F003 对空数组路径的复验通过，其他未受影响验收复用有效证据。A-X001 保留其原先授权及匹配当时源码的通过记录；本轮没有进行暖刷新。按用户限定的三个夹具完成当前修复，不运行额外测试。

### A-T009-02 隐藏于 HIR 子表达式的空数组标记（2026-12-25，复开）

- **静态发现：** `ExprChecker.index` 在元组索引时创建 `TupleAccess`，结果类型为所选字段类型，但子节点仍指向整个元组。`validate_value` 此处只看到结果 `u64`；之后 codegen 的 `TupleAccess` 会递归生成元组，触及内部 `Array(EmptyArrayElement, 0)`，原 CFG 类型断言会 panic。
- **实现：** 复用既有 `finalize_hir_types` 的 `walk_expr`，在 `TypeFinalizer.leave_expr` 检查每个节点的类型是否递归包含空数组标记；命中时调用现有 `validate_value`，使分析阶段以 E402 拒绝，位于 CFG 生成之前。没有新增跨模块接口。新增 `empty_array_index_unresolved.err.an`，并把 `EmptyArrayElement` 的显示改为 `_`，因此空数组类型形状显示为 `_[0]`。
- **静态检查：** `git diff --check` 与索引检查通过；匹配 formatter 检查 `finalize_hir_types.an`、`types/display.an` 为 0/2 需格式化。未运行新 fixture，也未用 cold04 对最新源码主张语义验证。
- **待授权：** 为验证当前源码，需一次新的隔离冷启动，并用该产物只运行四个精确夹具：原来的 `empty_array_unification.an`、`empty_array_unbound.err.an`、`empty_array_generic_conflict.err.an`，以及新增 `empty_array_index_unresolved.err.an`。不暖刷新、不运行目录、模块或全套测试。
- **新授权：** 用户授权以新前缀 `/tmp/yian-type-inference-empty-hir-cold-20261225-05/prefix` 进行一次匹配当前源码的隔离冷启动，成功后只运行上述四个夹具；若失败，按持续修复指令使用新前缀继续。明确不暖刷新、不跑目录或全套测试。
- **冷启动与身份：** cold05 退出 0。`yianc` source/artifact SHA 为 `302a9c5bf12863a284583d0df2c9815ba161f7be79e9c15652220c24d7227a98` / `6018405c392e88faf4a9b0d2c08d82c204360f1465a4c9c9ac0d76f1b2f70caa`；`anx` 为 `15722448761885945f929d366a388aae8d9ae33e0a97c62f372d1f4624816876` / `c737654b98212e210077cafc00114d2f5d85724635ff5bd8cffa2484a805b11c`；`yian-fmt` 为 `f2b4579869f22e9b4b22c14de9485aba008d1c6993eee62c34e74845290f4530` / `a3d5470a40261436e15a7167ebff7849ff5b95f252c8e5b9b37b9e3ad525d9c0`。三组件源码/产物摘要匹配；资源 source/artifact 均为 `9d6a0d9d21f75bd7cf3f02e374621751c65de38d3d2ca0dd6bb2dba4d015ba3f`。`fmt/build/app` 恢复为原 SHA `17e64a76bdef27f9eac68ac21878cee8a754e1a7d70c48341d00ac2bec984dff`。
- **最终单例：** 正例编译并运行退出 0；未定空数组 E402；`same([], 1u64)` E401 且显示 `_[0]`；`([], 1u64)[1]` 在 `[]` 处 E402，未进入 CFG panic。匹配 formatter 对两个改动 `.an` 文件报告 0/2 需要格式化，工作区和索引空白检查通过。四个夹具外未运行测试。
