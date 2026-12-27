# codec

跨包复用的二进制编解码库。`Encode` 与 `Decode` 自带 struct/enum 配方，字段类型实现这两个 trait 后即可用 `derive(Encode, Decode)` 声明类型。

## 接口

```yian
from codec.codec import Encode, Decode, Encoder, Decoder, DecodeError, to_bytes, from_bytes;

derive(Encode, Decode)
pub struct Point { x: u32, y: u32, label: String }
```

- `to_bytes<T>(value: T&) -> Vec<u8>`：分配编码缓冲区并返回；调用者负责释放。
- `from_bytes<T>(bytes: u8[]) -> Result<T, DecodeError>`：借用输入字节解码；成功时调用者须对完整值调用一次 `dispose()`。
- `Encoder` 提供 `write_byte`、`write_u32`、`write_varint`、`write_bytes`、`take`。
- `Decoder` 提供 `read_byte`、`read_u32`、`read_varint`、`read_slice`、`offset`、`remaining`。

## 格式

- struct 按字段声明顺序写入，不写字段名或字段数。
- enum 先写变体的有效标签，再按声明顺序写该变体的字段。标签取显式 `tag(N)`，缺省取声明序号；标签用无符号变长整数。
- `u32` 固定四字节小端。
- `String` 先写 UTF-8 字节长度（变长整数），再写字节内容。
- `Vec<T>` 先写元素数（变长整数），再依次写元素；元素类型须实现同一方向的 trait。
- 长度和标签使用无符号 LEB128：每字节七位数据、最高位表示后续；第十字节不得继续且数值不超过 1。

## 失败与清理

`DecodeError` 的变体：

| 变体 | 含义 |
| --- | --- |
| `Truncated { at }` | 读取越过输入末尾；`at` 为第一个缺失位置 |
| `InvalidUtf8 { at }` | 字符串内容不是合法 UTF-8；`at` 为内容起点 |
| `InvalidVarint { at }` | 变长整数溢出或过长；`at` 为出错字节 |
| `InvalidTag { tag }` | 枚举标签不在声明范围内 |
| `TrailingBytes { at }` | 成功解码后仍有未消费字节；值已清理 |

解码按字段和元素登记回卷：每读完一个字段就登记该字段的 `dispose()`，后续失败只逆序清理已读部分，成功后在同一块 `commit`。嵌套失败由内向外清理已绑定字段；向量中途失败清理已读元素和缓冲区。失败路径不会返回部分构造的值。

## 测试

`anx test bootstrap/codec` 运行 `bootstrap/codec/tests`，覆盖往返、精确字节、截断、尾随、非法 UTF-8、变长整数溢出和清理顺序；fat 与 raw 两种指针模式各跑一次。
