# json

YIAN 的 JSON 值、解析与写入包。

- `json.value`：`Value`、`Object`、`Array`、`Number` 与读取接口。
- `json.parse`：从文本解析 `Value`，错误带行列位置。
- `json.write`：`JsonWriter` 逐段写入 JSON，首个错误保持粘滞，`finish` 取得结果。

## 对象派生

`SerializeObject` 自带 struct 配方：按字段声明顺序写出 `"字段名": 值`。

```yian
from json.write import JsonWriter, SerializeObject;

derive(SerializeObject)
struct Status { count: u64, ready: bool, name: String }
```

调用 `writer.write_object(&status)`，再用 `writer.finish()` 取得文本；示例输出为
`{"count":2,"ready":true,"name":"Ada"}`。

字段通过 `SerializeValue` 写入当前对象：`u64`、`i64`、`f64`、`bool`、`String`、`Value`
与实现了 `SerializeObject` 的类型都有实现。嵌套对象直接写入子对象；需要特殊格式或跳过字段时
手写 `write_json_fields`。字段类型缺少写入方法时，错误指向该字段。写入非有限浮点数会让
`finish` 返回 `NonFiniteNumber`。
