# HKSR3101 ｜ 双 Lane 上电 LBIST SYS_POR 与内核参考 v0.4.9

> 工程补充笔记。文中照片编号用于内网对照，原图未随包分发。命令从工程根目录运行。

**适用范围**　ASIC，TOP 下单个自研 IST，X、Y 对称，使用常开系统 40 MHz，按 40 MHz 时基移位和捕获。只做逻辑自测。允许 CPU、DDR PLL 在 IST 完成前启动，保留原 SYS_POR 的 `ist_done_reset` 二次复位。旧版要求禁止首次启动的建议已失效。

请先看 [最新 TOP 接入结论](../README.md)。以下是 SYS_POR 局部模型 P 组和控制器参考，P00 的复位完成使用简化反馈，实际接入请对照 [动态模式 T00](TOP_MODE.md)。

## 1　第一次上手先做这三步

1. 在工程根目录运行 `python -B run.py`。准备 Python 3、Icarus Verilog 的 `iverilog` 和 `vvp`。看到 36/36、15/15、13/13、9/9、1/1、9/9、1/1、13/13、10/10、10/10、8/8、1/1、10/10 后打开 [照片模型日志](../reports/tb_photo.log)。反例的 PASS 表示观察到预期现象。K00 和 K03 特意复现超时仍启动的风险，详见 [K 组](LOCKSTEP.md)。
2. 打开 [P00 波形](../reports/photo.vcd)。在 tb_photo 先加 `z, ist_done, pulse_n, pd, guard_ok, locks, clk_req, rst_req, running`，再加 `u_ist.state_o, u_ist.restart_phase_o, u_ist.z_cleared`。先找到第一次 z 上升，检查后面约 1000 拍内 rst_req 一直为低。再找 done 上升后的二次复位和第二次 z。变量 z 是模型的 pll_lked_Z。
3. 打开 [39 个顶层端口](../ports.csv) 和 [命名例化模板](../hookup.v)。按下节核实五根已有信号，提四个观察端口，追到两个 Lane 的实际复位树。表中方向以 IST 为参照。[内部端口表](../core_ports.csv) 仅用于调试 v0.4 内核，不能拿它替代顶层接口。

自研范围包括产生测试数据、收集响应、比较签名、调度 X/Y 和启动联锁。外包 DFT 仍需实现或确认物理扫描链、隔离、测试复位覆盖、时钟控制和链路验证。没有链表和可信签名时，默认 `GOLD_VALID=0`，普通启动会进入配置错误，不能拿仿真参数在芯片上开通。

## 2　先改哪里

```text
HKSR3101_nopad
├── U_sys_por                       保留原脉冲发生器、PLL、计时及 Z
│   ↑ ist_mbist_done                仅一个正常模式驱动源
│   ↓ sys_clk_i / power_rst_n_valid / pll_lked_Z / 4 个拟增观察口
├── u_ist 移植为 ist_3101            先 X 后 Y，发切钟与放复位请求
├── U_HKSR3101_single_pad_x          X 用 bit 0
└── U_HKSR3101_single_pad_y          Y 用 bit 1
```

### 2.1　替换旧实例，保留原沿检测

- 在 `HKSR3101_nopad.v` 的 ASIC 分支原位替换第 4239 行 `IST u_ist`。上述声明与例化已从 134655–134813 照片核对。顶层有自动生成痕迹，核对 `interconnect_SoC.py` 和 `nopad_include.v`，正式变更要落到实际生成源。检查所有宏组合和重复驱动。
- 旧 `IST.v` 运行四组 MBIST 程序。照片中 SYN_RTL 分支按完成计数或超时发 done，未看到通过条件约束。1600000 个 40 MHz 周期约 40 ms，和 2 ms 注释不符。另一分支按计数 1000 结束。不能沿用旧超时放行逻辑。检查 `test_result`、`done_cnt`、`test_program_index`、ROM 和 `ist_mbist_done_dly_eco2` 的所有消费者，再决定删除或适配旧接口。FPGA 分支第 4274 行常高赋值要与 ASIC 互斥。
- 以下五个名字按照片中的模块端口或模式信号列出。IST 侧静态模式接 nopad.test_mode_pad。SYS_POR 使用另一根动态模式线。不要在原有连接外重复接同一个端口。

| 信号 | 接法与约束 |
|---|---|
| sys_clk_i | 从 SYS_POR 引出，照片上由 sys_clk_t 经 BUF 得到。确认系统 40 MHz 始终运行。sys_clk_t 输出声明已注释。 |
| power_rst_n_valid | 用作 IST 硬复位来源。内部三级同步释放，再留 9 拍让旧完成链移入零。禁止用 ist_done_reset、pll_lked_Z 或 Lane 功能复位清掉 IST。 |
| test_mode | 外部测试静态选择，硬复位撤销前确定。片内 LBIST 时为 0。外测为 1 时本模块保持空闲、隔离仍有效，需外部仲裁。禁止运行中切模式。 |
| pll_lked_Z | 区分大小写。SYS_POR 的系统资格信号。首次有效不构成启动许可。 |
| ist_mbist_done | 复用旧输入名。仅双侧签名通过、两侧测试退出、功能复位重建确认后升高一次，保持到硬复位。触发后即使后续失败也不反复触发。 |

本版选择先 X 后 Y、失败即锁存、仅成功才触发二次复位。若系统另要求失败也复位 PLL，须单独设计失败动作并保持启动禁止。不要将 `&done_o`、旧超时位或 `run_o` 接到完成检测入口，前两者可能误放行，后者会形成循环等待。

### 2.2　SYS_POR 增加四个只读端口，共五位

仅为 ASIC 接口提案。保留第 82 行已有输出，按下面的形式替换端口表末尾第 83 行及其结束符。另一段赋值放到 ASIC 内部，确保所引用信号都已声明。若接口共用，FPGA 分支需同步处理条件编译及所有例化点。

```verilog
    input  wire       ist_mbist_done
`ifndef USE_XILINX_FPGA
  , output wire       ist_done_reset_n_mon
  , output wire       pll_pd_mon
  , output wire       pll_guard_mon
  , output wire [1:0] pll_lock_mon
`endif
);
```

```verilog
`ifndef USE_XILINX_FPGA
assign ist_done_reset_n_mon = ist_done_reset;
assign pll_pd_mon           = pll_rst;
assign pll_guard_mon        = pll_lked_tmp;
assign pll_lock_mon         = {ddr_pll_lock, cpu_pll_lock};
`endif
```

原 `ist_done_reset` 已经低有效，直接接。CPU、DDR 两个宏的 .pd 共用 pll_rst。内部复制为两位只是为了复用旧控制器，无法证明两个宏引脚分别收到命令。锁定位序为 CPU 在 0、DDR 在 1，与 X/Y 位序无关。确认宏在 PD 有效时确实会清 lock、两路低电平能同时被采到，并取得最小 PD 脉宽和最坏重锁时间。若 lock 保持或为不确定值，要先与 IP 方确定新的有效反馈机制。

### 2.3　双 Lane 的物理联锁

| 对端 | 对接动作 | 放行前必须检查 |
|---|---|---|
| 配置和隔离 | cfg_ok_i 核对链表和版本，isolate_o 请求隔离，iso_ok_i 实际确认，trip_i 接独立保护 | 从 ARM 到复位释放完成保持隔离。保护路径必须能在 40 MHz 停钟时独立动作。 |
| DFT | test_req_o 按 01、10 申请，test_ack_i 只确认选中侧。scan_in_o 由桥送到选中侧，so_x_i、so_y_i 独立 | 选中侧独占测试时钟，未选侧保持隔离。退出先撤请求，等 ack 归零。不要拿全局 test_mode 代替 test_req。 |
| 复位管理 | restore_req_o 发出后，退出测试控制并重新建立功能复位，返回 restored_i 保持至硬复位 | restored_i 不能等动态模式退出、锁步完成或第二次锁定。受测寄存器在测试期间需局部解除复位钳制，其余功能路径维持安全状态。 |
| 时钟管理 | clk_req_o 后才允许切入功能时钟。完成切换且实际时钟有效后返回 clk_ok_i | 不能直接用 pll_lked_Z、请求回环或 clk_monitor 告警代替确认。检查无毛刺切换与停钟处理。 |
| X/Y 复位树 | rst_release_req_o 与系统本身有效条件共同授权，各目标时钟域独立同步撤销，rst_done_i 返回实际完成位 | 首次 Z 上升时不准任何 Lane 提前运行。只有两个完成位都到达才置 run_o 并撤销隔离。 |

把授权接到**功能复位释放路径**和相应时钟管理逻辑，不能把它反接到生成 Z 所依赖的上游 rst_n，否则会等待自身。不要用组合逻辑拼接时钟或直接与门驱动异步复位。握手回读需在 sys_clk_i 域有效，扫描输出按移位边沿时序采样。确认丢失时应由系统直接采取保护，本控制器在采样后记录故障。restore_req_o、clk_req_o 一经发出可保持到硬复位，故障时撤销 rst_release_req_o 和 run_o。

## 3　用 P00 看懂一次启动

[局部 SYS_POR 模型](../sim/sys_por_photo.v) 只转写照片中相关逻辑。[测试台](../sim/tb_photo.v) 中 sys_clk_i 和 sys_clk_t 同相零偏斜，每拍 25 ns。硬复位输入已视作滤波后信号。PLL 在 PD 撤销后用 6、9 拍模拟 lock。两条 5 级示例链，每侧 128 个图形。下表从测试台撤销硬复位后的首个上升沿记第 1 拍，下降沿读数。d 表示 ist_mbist_done 拉高的拍号。

| 拍号 | 相对 d | 波形事件 |
|---:|---:|---|
| 1070 | −1013 | 首次 Z 有效，LBIST 仍忙，保持隔离和功能复位 |
| 2083 | 0 | X、Y 均通过，已退出测试并恢复功能复位，done 升高 |
| 2086 | +3 | 三拍延时得到 ist_mbist_done_dly_eco2 |
| 2087–2091 | +4 至 +8 | 六级延时的 [0] 已高、[5] 仍低，ist_done_reset 低 5 拍，即 125 ns |
| 2089 | +6 | 两拍采样后，pll_rst 变高，两个 .pd 收到同一命令 |
| 2158 | +75 | PD 撤销。含 64 级释放延时，PD 共高 69 拍，即 1.725 μs |
| 3159 | +1076 | pll_lked_tmp 置位。计数装 1000，减到零后下一拍才置位，共 1001 拍，即 25.025 μs |
| 3162 | +1079 | 两个 lock、计时及系统 rst_n 满足，tri_syn 三级后 Z 再次有效 |
| 3168 | +1085 | 两级回读及连续四拍确认后请求切换功能时钟 |
| 3170 | +1087 | 收到切换确认，发功能复位释放请求 |
| 3173 | +1090 | 双侧复位完成，进入 RUN |

这里的数字是模型观测值。请用真实 PLL 模型、时钟树和门级时序重新校核。首轮即使未锁定，也可在完成自测后启动二次流程，见 P12。早启动不能省掉第二轮等待。若提前锁定带来额外翻转，要检查隔离、功耗和电源压降。

### 3.1　定位卡在哪一步

主状态 `state_o` 的顺序为 0 ARM → 1 ENTER → 2 TEST → 3 LEAVE，换到 Y 重复 1–3，然后 4 RESTORE → 5 PLL → 6 CLOCK → 7 RESET → 8 RUN。9 FAIL 保持到硬复位。失败时先看 `first_state_o`，再看 `cause_o`。若卡在 PLL，读 `restart_phase_o`。

| 阶段 | 期望证据 | 不满足先查 |
|---|---|---|
| 0 WAIT_PULSE | 见到低有效回读 | done 接线、沿检测、观察口极性 |
| 1 IN_PULSE | 回读恢复高 | 延迟链是否停钟 |
| 2 CHECK_CLEAR | 脉冲结束后，同一采样拍 PD 为高、两个原始 lock 为低、guard 为低 | 全局 test_mode 是否绕过 PD，PLL 是否真正掉锁 |
| 3 WAIT_RELEASE | 公共 PD 命令撤销 | 64 级移位和 sys_clk_t |
| 4 QUALIFY | 已在 done 后 PD 期间采到 Z 低。再见 PD 低、双锁高、guard 高和 Z 高连续 LOCK_N 拍 | 旧 Z 常高、系统 rst_n、两路重锁、计时器 |

控制器检查事件顺序，5 拍和 69 拍由测试台核对，RTL 没有独立脉宽测量。进入 CLOCK 后若上述资格丢失会报错。软复位或看门狗若拉低 Z，当前策略可能锁存失败至硬复位，正式热复位策略仍待确认。

| cause_o | 首错含义 |
|---|---|
| 1 / 2 / 3 / 4 | 保护触发 / 配置无效 / 隔离或恢复异常 / 测试握手异常 |
| 5 / 6 / 7 / 8 | 超时 / X 签名错 / Y 签名错 / 二次复位顺序错误 |
| 9 / 10 / 11 / 12 | 锁定或系统资格丢失 / 时钟确认异常 / 功能复位异常 / 内部状态不一致 |

## 4　自研引擎交给 DFT 的约束

- 每侧进入测试重新装入同一个非零 SEED，MISR 清零。每个图形按 LOAD 移位 D 拍 → GAP 空拍 → CAP 一次捕获 → RET 空拍。最后 DRAIN 再移 D 拍排出末次响应，FIN 结算。GAP、RET 和 FIN 不给被测链发脉冲。`shift_o` 与 `capture_o` 是逐拍使能，不能接作时钟。40 MHz 是捕获时基，不能据此宣称功能频率下的延迟故障覆盖。
- CHAINS 为 1–32，D 即 DEPTH，取两侧最长链。第 k 条实际长度放入 LEN_X 或 LEN_Y 的 `[32*k +: 32]`，有效范围 1 至 D。共用移位窗口，第一次装载忽略链尾旧值，以后按沿前值压缩。短链仅屏蔽有效响应之后的填充位。SRAM、模拟宏、未初始化逻辑和跨域来源的不确定值需由 DFT 给出隔离或可复核的处理方案。
- 设图形数为 P。单侧 TEST 拍数为 `(P+1)*D + 3*P + 1`，P00 是 1030 拍。SCAN_MAX 必须严格大于此数。RESET_MAX 为独立复位时限（外层默认 256），WAIT_MAX 用于其他普通握手，LOCK_MAX 覆盖整个二次流程，均按截止拍优先报错。默认值 SCAN_MAX=256、WAIT_MAX=64、LOCK_MAX=2048 和 LOCK_N=4 只供示例，P00 用 SCAN_MAX=1100。真实值须覆盖最慢 IP、时钟偏差、同步延时和系统启动预算。
- 由 DFT 回传链顺序、方向、长度、压缩或直连方式、锁存器与额外延迟、测试时钟选择及复位覆盖、哪些实例被排除。若只有压缩通道或需要额外空拍，先改适配协议和签名模型。确保控制器、常开时钟复位、隔离与签名保存逻辑不会被自己扫描破坏。
- 外包方需给出无外测仪时从 SYS40 到真实扫描触发器的时钟路径和捕获脉冲波形，核实 X/Y 互不扰动。按最终网表分别生成 GOLD_X 和 GOLD_Y，绑定配置版本，做故障模拟、覆盖率和功耗检查。两侧对称不能保证签名相同。[Python 参考计算](../sim/reference128.py) 的 2c3964e7 只对应 P00 的 mock_lane。

## 5　回归和资料索引

```powershell
# 先进入解压后的 IST_3101_v049 工程根目录
python -B run.py
# 可选，用已安装的 Yosys 或 yowasp-yosys
yosys -s sim/check.ys
yosys -s sim/guard.ys
yosys -s sim/status40.ys
yosys -s sim/cpu_ctrl.ys
```

工程文件表 [rtl.f](../rtl.f) 只含五份 RTL，路径相对工程根目录。不要再同时编入旧版同名模块或 sim 下模型。模板 `IST_*` 为项目参数占位名，需由 TOP 配置区定义，新增输入网须由相应模块实际驱动。独立例化已用示例参数做语法和端口展开检查。

- [内核 36 项](../reports/tb.log) 与 [重启 15 项](../reports/tb_restart.log) 继承 v0.4。重启测试台的计时采用旧抽象模型。局部复位方程看 P 组，含动态模式交接看 T 组。
- [新增 13 项](../reports/tb_photo.log) 中 P00 正常，P01 外测静态选择，P02 错误旁路，P03 CPU 锁定常高，P04 DDR 不重锁，P05 系统复位否决，P06 首次 Z 误接复位反馈，P07 无切换确认，P08 缺脉冲回读，P09 扫描中硬复位，P10 Z 回读卡高，P11 RUN 丢 Z，P12 首轮未锁。日志中 −1 表示结束前未观察到该事件。P06 验证能检出提前释放，真实硬件仍需在复位树上阻止提前释放。
- [综合检查](../reports/check.log) 用 Yosys 0.71 执行 [脚本](../sim/check.ys)，开启示例配置做通用综合和结构检查。没有真实顶层编译、工艺映射、STA、CDC/RDC、门级仿真或芯片故障覆盖率签核。

### 5.1　照片证据和仍需核查的风险

照片在原工程资料目录，未打包，按 `IMG_20261219_时分秒.jpg` 定位。以下行号以照片版本为准。

| 文件及照片后缀 | 定位 | 结论与待查项 |
|---|---|---|
| sys_por.v 111124–111420 | 58、69–83、187–217 | sys_clk_i 和 power_rst_n_valid 有输出。ASIC 硬复位用原输入与延时抽头相或，短低脉冲可能被滤掉，需核对最小上电复位宽度。 |
| 同上 | 220–274、327–345 | rst_n 另受系统复位影响。test_mode=1 会旁路二次复位。片内 LBIST 和 ATE 必须分开。 |
| 同上 | 504–548、720–756 | 检查二次复位期间 mux_sel_reg_eco 和 CPU、DDR 频率配置恢复。Z 形成路径未见 LBIST 通过门控。 |
| 同上 | 794–862 | pll_bypass 选择涉及 dft_clk[1]、[2]，端口是 [2:1]。不能由该 MUX 推断已具备片内 SYS40 捕获或无毛刺切换。 |
| 同上 | 867–886、963–979 | 分频器复位不等于 Lane 复位。3+6 级完成移位链未见复位，前端两拍采样也无复位。本版等待清空只能延迟自身启动，不能消除上电初期 SYS_POR 内部未知值或旧脉冲。真实 POR 需做短复位和 X 传播验证。 |
| tri_syn.v 111456、clk_monitor.v 111547–111606 | 1–25、178–263 | 三级同步按照片建模。不能仅靠被监测时钟自身更新的告警证明完全停钟或切换成功。 |
| HKSR3101_nopad.v 112123–112151 | 495、1562、1566、2860、4153、4238–4275 | 已见两个 Lane、U_sys_por、旧 IST 和 ROM。后续展开图见新版接入结论。 |
| IST.v 112203–112215 | 1–217 | [完整旧 IST 位图及超时复核](IST_RESULT.md)，仅作迁移参考。 |

