# yian-fmt 命令行使用文档

`yian-fmt` 格式化 YIAN 源文件。默认模式将一个源文件的格式化结果写到 stdout；`--write` 原地写回，`--check` 只报告差异。

```text
Usage: yian-fmt [options] [PATH...]
```

| 用法 | 行为 |
| --- | --- |
| `yian-fmt FILE` | 格式化恰好一个 `.an` 文件并写到 stdout，不修改文件。 |
| `yian-fmt -w PATH...`、`yian-fmt --write PATH...` | 格式化选中的文件或目录并原地写回。 |
| `yian-fmt --check PATH...` | 列出需要格式化的路径并打印差异摘要，不写文件。 |
| `yian-fmt --stdin --stdin-filepath PATH` | 从 stdin 读取一个源文件并把结果写到 stdout；`PATH` 只作来源标签。 |
| `yian-fmt -h`、`yian-fmt --help` | 打印用法。 |
| `yian-fmt --version` | 打印版本。 |

`--write` 与 `--check` 互斥。`--stdin` 不可与路径、`--write` 或 `--check` 同用，且必须指定非空的 `--stdin-filepath PATH`。`--` 后的参数都按路径处理。stdout 模式必须只选中一个源文件；没有输入、空选择或选择多个文件时以状态 `2` 退出。

| 状态 | 含义 |
| --- | --- |
| `0` | 成功；`--check` 未发现差异。 |
| `1` | `--check` 发现差异，或发生 I/O/格式化器内部失败。 |
| `2` | 参数错误或源文件选择不符合当前模式。 |
| `3` | 至少一个文件无法进行词法或语法分析；批量模式会继续处理其他文件。 |

写回模式正常完成时打印检查与重写数量。检查模式逐行列出差异文件，再打印 `N of M file(s) need formatting`。文件模式的语法错误会打印 `skip <path>: cannot be formatted`；stdin 模式不会输出半成品。

安装完整工具链见[安装与环境指南](../anx/docs/guide/05.install.md)。格式化规则、token 保持和已知限制见 [yian-fmt 开发文档](docs/index.md)。项目内的 `anx fmt` 参数见 [anx 命令行手册](../anx/README.md)。
