# YIAN 安全性证明

`YianSafety` 是用于建模 YIAN [内存安全机制](../docs/security.md)的 Lean 4 库。
`lean-toolchain` 固定 Lean 版本，`YianSafety.lean` 是库的入口。

安装 [elan](https://lean-lang.org/install/manual/) 后，从 YIAN 仓库根目录构建此库。

```bash
lake -d proof build YianSafety
```
