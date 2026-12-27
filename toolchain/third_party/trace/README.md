# trace

普通 YIAN 程序可以用 `Tracer` 记录一个执行流上的嵌套操作和单点事件。清单中添加 `trace` 路径依赖。示例直接构造 JSON 对象，因此还需要声明 `json` 依赖。

```yian
from trace.tracer import Tracer;
from json.value import Object, Value;
from std.core.path import Path;

fn run() {
    let fields = Object.new();
    defer fields.drop();
    fields.insert("tool", Value.string("example"));

    let trace = Tracer.to_file(Path.new("trace.jsonl")).unwrap();
    defer trace.drop();
    trace.meta(&fields);
    let total = trace.begin("compile");
    {
        let parse = trace.begin("parse");
        defer trace.end(parse);
        trace.event("parsed");
    }
    let measured = trace.end(total);
    if measured.valid { @println(measured.duration_ns); }
    trace.finish().unwrap();
    trace.write_summary(Path.new("trace.txt")).unwrap();
}

fn main() { run(); }
```

`Tracer.new()` 只维护内存中的汇总。`Tracer.to_file(path)` 打开追加文件，逐条写 JSONL，并维护同样的汇总。每条记录的 `kind` 表示其类型。

| `kind` | 字段和含义 |
| --- | --- |
| `meta` | `fields` 是调用者提供的对象。每个 Tracer 接受一次，内部保存副本。 |
| `span` | `id`、`parent`、`name`、`t`、`duration_ns`、`self_ns` 和 `valid`。根操作的 `parent` 为 `null`。`t` 是开始时刻，缺失时为 `null`。 |
| `event` | `name`、`t` 和 `fields`。`event(name)` 使用空对象，`event_with` 和 `event_at` 可提供字段。内存模式忽略事件。 |
| `end` | `t`、`state` 和 `problems`。显式 `finish()` 收尾未结束的操作、写此记录并关闭文件。 |

时刻使用单调钟，单位为纳秒。`begin_at`、`end_at` 和 `event_at` 可使用调用者读取的时刻。`measure_ns(start, end)` 遇到倒序返回 `None`。

`end` 按栈顺序结束操作。有效结果给出总耗时和扣除直接子项后的自身耗时，零时长也是有效结果。空栈、重复或错序结束会记录问题，栈保持原样。无效测量的两个时长字段为零，`valid` 为 `false`。并发工作各用自己的 Tracer。

`finish()` 把仍在栈中的操作记录为无效。`state` 在已有无效计量或收尾时刻缺失时为 `unavailable`，仅有未结束操作时为 `partial`，其余情况下为 `complete`。`finish()` 返回编码或写入错误。`problems()` 返回消息的独立副本，调用者负责释放消息和容器。`drop()` 释放内存并关闭文件，但不写 end；正常收尾由 `finish()` 完成。

每条记录完整编码后才写入。编码失败时没有记录字节写入。操作系统在写入部分字节后报错时，文件中可能留下截断行。

`write_summary(path)` 创建父目录并写出状态、收尾时刻、meta 的标量字段、按父操作缩进的汇总和问题列表。它可在 `finish()` 后调用，也可在收尾前查看当前汇总。
