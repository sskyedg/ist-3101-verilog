# HKSR3101 双 Lane 上电自检 · v0.4.9

[内网快速开始](START_HERE.txt) · [用例索引](docs/TESTS.csv) · [迁移核对](docs/MIGRATION.txt) · [参考波形](evidence/leaf.vcd)

## 先复核，再改代码

在克隆或解压后的工程根目录运行 `python3 -B check.py`。Python 3.6 及以上标准库即可。该脚本核对 SHA256SUMS 中的文件、归档日志、链端事件和签名。修改代码后请在原始交付副本上做归档复核。开发副本需要 HDL 仿真器验证变更。

| 评审资料 · Markdown | PDF | 纯文本 |
|---|---|---|
| [01 需求规格说明书](docs/01_requirements.md) | [PDF](pdf/01_requirements.pdf) | [TXT](txt/01_requirements.txt) |
| [02 详细设计说明书](docs/02_design.md) | [PDF](pdf/02_design.pdf) | [TXT](txt/02_design.txt) |
| [03 与外包 DFT 接口规范](docs/03_dft_interface.md) | [PDF](pdf/03_dft_interface.pdf) | [TXT](txt/03_dft_interface.txt) |
| [04 仿真验证报告](docs/04_verification.md) | [PDF](pdf/04_verification.pdf) | [TXT](txt/04_verification.txt) |

## 选编译文件

所有命令均从包含本文件的目录执行。源文件采用 UTF-8 无 BOM。所有硬件描述和测试激励都用 Verilog-2001，扩展名统一为 `.v`。Python、文件清单和 Yosys 脚本分别保留工具所需格式。

| 文件或目录 | 用法 |
|---|---|
| [rtl.f](rtl.f) | 基本实现的 5 个文件。上电控制封装 ist_3101 内含控制器及引擎。扫描桥和每侧启动许可由外层例化。 |
| [rtl_all.f](rtl_all.f) | 全部 8 个 RTL 文件，共 9 个模块。增加 CPU 测试控制、锁步保护和快照收发。按需要例化。 |
| [hookup.v](hookup.v) | 受宏保护的例化片段。照 [端口探针](sim/hookup_probe.v) 定义参数和宏并包含文件。片段本身没有独立顶层。 |
| [sim.f](sim.f) | 汇总所有独立编译单元。用来检查语法，运行时指定唯一测试顶层。 |
| [files](files) | 每个测试入口都有独立清单，另附 hookup_probe.f。清单已包含依赖，无需再追加 rtl.f。 |
| [sim/inc](sim/inc) | B、C、D、K 四组测试片段，由 sim/tb_top.v 按宏包含。不要单独选作顶层。 |
| [ports.csv](ports.csv) · [core_ports.csv](core_ports.csv) · [scan_map.csv](scan_map.csv) | 封装端口、内核端口及外部扫描信号对照。 |
| [evidence](evidence) | 原始交付记录。check.py 从此处读取，随源文件和说明一起校验。 |
| [reports](reports) | 提供本次运行生成的日志、波形与 CSV。run.py 会更新仿真结果，目录不参加归档摘要校验。regression.log 和综合日志为交付时的记录。 |

## 有仿真器时复跑

本版使用 Icarus Verilog 12.0 和 vvp 验证。运行 `python3 -B run.py` 会检查例化模板、逐组执行自检测试、核对 C00 的 1546 个沿及 APB 读回映射。脚本遇到异常会返回非零。单跑 C 组可执行

```sh
iverilog -g2001 -gno-xtypes -gno-icarus-misc -Wall -s tb_leaf -o reports/leaf.vvp -f files/tb_leaf.f
vvp reports/leaf.vvp
```

单跑会把 leaf.vcd 和 leaf_edges.csv 写到当前目录。检查 C00～C09 共 10 条 PASS 且无 FAIL。仅看进程退出码可能漏掉由 $finish 结束的异常。换用其他 HDL 仿真器时，选择 Verilog-2001，指定文件清单和同名顶层，将工程根目录加入包含路径。仅打开已有波形时使用 [归档 VCD](evidence/leaf.vcd)。本版没有在现场 Cadence 环境实测。

| 顶层 | 组别 | 项数 | 重点 |
|---|---|---:|---|
| tb | L | 36 | 内核签名、握手、保护。L32 是 L31 内部标记 |
| tb_restart | R | 15 | 二次复位和重锁 |
| tb_photo | P | 13 | SYS_POR 参考模型 |
| tb_lane、tb_short | S | 9 + 1 | 两侧启动与短时限反例 |
| tb_top、tb_fast_top | T | 9 + 1 | 模式切换与单图形启动 |
| tb_lock | K | 13 | 锁步反馈 |
| tb_apb | A | 10 | 读回与位映射 |
| tb_status | B | 10 | 状态快照 |
| tb_cpu | D | 8 | CPU 模式和授权 |
| tb_old_timeout | O | 1 | 旧控制器超时 |
| tb_leaf | C | 10 | 门控、模拟链、漏捕获、停稳和交还 |

[测试结果](reports/regression.log)中负向用例通过表示测试台观察到了预期故障。四份可选结构检查脚本分别是 [基础控制](sim/check.ys)、[CPU 控制](sim/cpu_ctrl.ys)、[锁步](sim/guard.ys)、[结果快照](sim/status40.ys)。如具备 Yosys，可从工程根目录执行 `yosys -s sim/check.ys`，其余脚本同理。结构检查使用示例参数，未做工艺映射或时序签核。

## CPU 接入时先看什么

1. 对照 [模式和二次复位](docs/TOP_MODE.md) 与 [SYS_POR](docs/SYS_POR.md)。外测选择取稳定的 test_mode_pad，原系统的动态 test_mode 另有用途。
2. 对照 [CPU 扫描接管](docs/CPU_DFT.md) 和 [链端时钟](docs/CPU_CLOCK.md)。图中的 cpu_clk 经 PLL 旁路选择送到 CPU 的 pll_cpu_clk 端口。片内测试所需的逐侧脉冲、停钟反馈和交还仍须由 DFT 包装层确认。共享 test_mode、scan_enable 和 ICG 控制的影响范围不同。
3. [ist_cpu_dft_ctrl.v](rtl/ist_cpu_dft_ctrl.v) 产生请求。实际脉冲由工艺时钟单元实现。切勿把 [测试台](sim/inc/leaf_cases.v) 中的理想门控模型综合进芯片。
4. 接入前按最终网表确定链长、链序、反馈时序、掩码策略、签名和超时。缺省 GOLD_VALID 为 0，防止未配置时误放行。例化探针使用模拟链参数。
5. 对照 [锁步复位](docs/LOCKSTEP.md)、[APB 读回](docs/APB_STATUS.md) 和 [旧结果格式](docs/IST_RESULT.md)。可选状态快照的编码须由软件与硬件共同确认。
