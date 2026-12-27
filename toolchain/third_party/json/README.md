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

## 枚举派生

`SerializeValue` 自带 enum 配方：变体写成 `{"variant":"变体名","fields":{...}}`，字段按声明顺序
写入 `fields` 对象；无载荷变体的 `fields` 为空对象。字段名本身为 `variant` 或 `fields` 时也
作为普通字段写入 `fields` 内，不需要特殊处理。

```yian
from json.write import JsonWriter, SerializeValue;

derive(SerializeValue)
enum Shape { Empty, Point { x: u64, y: u64 } }
```

枚举派生 `SerializeValue`。结构体派生 `SerializeObject` 后通过 blanket 实现获得
`SerializeValue`。

## 字段值

字段通过 `SerializeValue` 写入当前对象：`u64`、`i64`、`f64`、`bool`、`String`、`Value`，
实现了 `SerializeObject` 的类型，以及 `T&`、`T[]`、`Vec<T>`、`(A, B)` 和 `Option<T>`（元素或分量
实现 `SerializeValue` 时分别写入目标值、数组、按元素顺序的数组、二元素数组，以及值或 `null`）
都有实现。嵌套对象直接写入子对象；需要特殊格式或跳过字段时
手写 `write_json_fields`。字段类型缺少写入方法时，错误指向该字段。写入非有限浮点数会让
`finish` 返回 `NonFiniteNumber`。
