// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  rtl/ist_3101.v
// 可综合 RTL。SoC 上电自检封装。接收静态外测选择，区分首次 PLL 锁定与二次重启后的锁定。
// sys_clk_i 常开。硬复位异步置低，三级同步释放后再排空无复位的完成链。
// CHAINS 为并行链数，DEPTH 为两侧最长链深，PATTERNS 为测试图形数。
// LEN_X、LEN_Y 按每链 32 位打包，第 k 条链从第 32*k 位开始。SEED 须非零。
// GOLD_X、GOLD_Y 必须来自最终网表，GOLD_VALID 为 0 时禁止成功启动。
// WAIT_MAX、SCAN_MAX、LOCK_MAX、RESET_MAX 分别限制普通握手、单侧测试、
// 二次复位至重锁以及复位释放的拍数。LOCK_N 为要求的连续稳定拍数。
// ==========================================================================
// Proposed ASIC normal-boot wrapper for HKSR3101_nopad. No raw clock muxing.
// test_mode is a static strap, valid before power_rst_n_valid, held until next POR.
// DFT/clock/reset acknowledgements must already be qualified in sys_clk_i.
`timescale 1ns/1ps
`default_nettype none
module ist_3101 #(
    parameter integer CHAINS=2, DEPTH=5, PATTERNS=4,
    parameter [32*CHAINS-1:0] LEN_X={CHAINS{DEPTH[31:0]}},
    parameter [32*CHAINS-1:0] LEN_Y={CHAINS{DEPTH[31:0]}},
    parameter [31:0] SEED=1, GOLD_X=0, GOLD_Y=0,
    parameter GOLD_VALID=1'b0,
    parameter [31:0] WAIT_MAX=64, SCAN_MAX=256, LOCK_MAX=2048, LOCK_N=4,
    parameter [31:0] RESET_MAX=256
)(
    input wire sys_clk_i,                      // 常开40 MHz。PLL二次复位期间保持
    input wire power_rst_n_valid,              // 候选硬复位。内部异步置低同步撤销。先核对滤波宽度
    input wire test_mode,                      // 0片内上电LBIST。1外部测试接管另行仲裁。复位撤销前确定
    input wire pll_lked_Z,                     // 系统资格汇总。二次PD内须采低且之后重新为高
    // Four proposed read-only SYS_POR taps. PD is shared by the two macros.
    input wire ist_done_reset_n_mon,           // 内部ist_done_reset低有效原样回读。原移位链无复位
    input wire pll_pd_mon,                     // 取pll_rst。两路共用一根命令线
    input wire pll_guard_mon,                  // 取pll_lked_tmp。重新计时到期
    input wire [1:0] pll_lock_mon,             // [0]cpu_pll_lock与[1]ddr_pll_lock原始反馈。PD内须同时见低
    output wire ist_mbist_done,                // 复用旧名。双侧通过退出并恢复后触发一次。保持至硬复位
    input wire cfg_ok_i,                       // 全轮及运行期保持，独立检查版本与配置
    input wire iso_ok_i,                       // 启动至RESET完成前维持。首轮锁定不改变隔离
    input wire trip_i,                         // 故障保持，紧急动作另走独立路径
    input wire [1:0] test_ack_i,               // 仅被选侧确认资源就绪，全程保持，退出后归零
    input wire [CHAINS-1:0] so_x_i,            // 移位沿前值，链k连位k，同步时序数据
    input wire [CHAINS-1:0] so_y_i,            // 移位沿前值，链k连位k，同步时序数据
    input wire restored_i,                     // 收到restore_req后确认测试已退且功能复位已重建，锁存至POR。不能等待 test_mode 退出或锁步完成
    input wire clk_ok_i,                       // 本轮clk_req后确认切换完成且时钟可用
    input wire [1:0] rst_done_i,               // 各侧功能复位同步撤销完成，持续监视
    output wire isolate_o,                     // 业务隔离请求，RUN才低，独立紧急路径优先
    output wire [1:0] test_req_o,              // 仅一侧有权，01选X，10选Y
    output wire [1:0] shift_o,                 // 有效周期对选中侧施加一次40 MHz移位，不可直接作时钟
    output wire [1:0] capture_o,               // 有效周期对选中侧施加一次40 MHz捕获，切勿在GAP或RET加脉冲
    output wire [CHAINS-1:0] scan_in_o,        // 桥只向选中侧转发数据
    output wire restore_req_o,                 // 请求退出并重建复位，已发出则保持到POR，不能直接持续压住功能复位
    output wire clk_req_o,                     // 请求切换功能时钟，已发出则保持到POR
    output wire rst_release_req_o,             // 请求释放，两侧各自同步，失败撤销
    output wire run_o,                         // 具备启动条件，不是物理防护的唯一依据
    output wire fail_o,                        // 首次采样错误后保持至POR
    output wire [1:0] done_o,                  // 成功或签名不符置位，其他故障不补位
    output wire [1:0] pass_o,                  // 仅签名匹配且无优先故障置位
    output wire [31:0] sig_x_o,                // done位0有效时为X本轮最终值
    output wire [31:0] sig_y_o,                // done位1有效时为Y本轮最终值
    output wire [31:0] pattern_o,              // 从0数，DRAIN保持P减一
    output wire [31:0] bit_o,                  // 移位期间从0至D减一，非首错快照
    output wire [3:0] state_o,                 // 主状态，0 至 9 分别对应 ARM 至 FAIL
    output wire [3:0] first_state_o,           // fail_o有效时首错前状态
    output wire [3:0] cause_o,                 // 首错原因码，多个异常同拍出现时记录最高优先级原因
    output wire [2:0] restart_phase_o,         // PLL阶段子状态0至4。故障后保持
    output wire lane_o                         // 0为X，1为Y，退出后不能用于归咎PLL
);
    // IST holds completion low while the unreset 3+6 tap chain in SYS_POR
    // drains. ATE ownership must also be selected outside this block.
    (* ASYNC_REG="TRUE" *) reg [2:0] release_sync;
    always @(posedge sys_clk_i or negedge power_rst_n_valid)
        if (!power_rst_n_valid) release_sync<=0;
        else release_sync<={release_sync[1:0],1'b1};
    wire sync_n=release_sync[2];
    // 原完成链有 3+6 拍未复位延时。外测期间不推进，避免把旧完成事件当作本轮成功。
    reg [8:0] flush;
    always @(posedge sys_clk_i or negedge sync_n)
        if (!sync_n) flush<=0;
        else if (!test_mode) flush<={flush[7:0],1'b1};
    wire core_por_n=flush[8];

    // Level synchronizers. Check event width and CDC/RDC in the real design.
    // Wait for simultaneous levels in the core. Never synthesize lock from Z.
    (* ASYNC_REG="TRUE" *) reg [5:0] meta, mon;
    always @(posedge sys_clk_i or negedge sync_n)
        if (!sync_n) begin meta<=6'b110000; mon<=6'b110000; end
        else begin
            meta<={ist_done_reset_n_mon,pll_pd_mon,pll_guard_mon,pll_lock_mon,pll_lked_Z};
            mon<=meta;
        end
    // 六位监测量统一经两级采样。脉冲最小宽度和跨域约束仍需物理验证。
    wire pulse_n=mon[5], pd=mon[4], guard_ok=mon[3], z_ok=mon[0];
    wire [1:0] locks=mon[2:1];
    // Two copies represent one common command, NOT two physical acknowledgments.
    // Keep the unmodified guard visible to CHECK_CLEAR. Only in QUALIFY
    // and later require a new system qualification before requesting a switch.
    // Never use the first Z as proof of the second PLL startup.
    // 只在本轮完成之后确认 PD 有效且旧 Z 已清除，再允许新的 Z 参与资格判断。
    reg z_cleared;
    always @(posedge sys_clk_i or negedge core_por_n)
        if (!core_por_n) z_cleared<=1'b0;
        else if (ist_mbist_done && pd && !z_ok) z_cleared<=1'b1;
    localparam [2:0] QUALIFY=3'd4; // matches ist_lbist_top.restart_phase_o
    wire qualified_guard=guard_ok &&
        ((restart_phase_o!=QUALIFY) || (z_cleared && z_ok));
    ist_lbist_top #(.CHAINS(CHAINS),.DEPTH(DEPTH),.PATTERNS(PATTERNS),
        .LEN_X(LEN_X),.LEN_Y(LEN_Y),.SEED(SEED),.GOLD_X(GOLD_X),.GOLD_Y(GOLD_Y),
        .GOLD_VALID(GOLD_VALID),.WAIT_MAX(WAIT_MAX),.SCAN_MAX(SCAN_MAX),
        .LOCK_MAX(LOCK_MAX),.LOCK_N(LOCK_N),.RESET_MAX(RESET_MAX)) u_core (
        .clk40_i(sys_clk_i),.por_ni(core_por_n),.cfg_ok_i(cfg_ok_i),
        .iso_ok_i(iso_ok_i),.trip_i(trip_i || test_mode),.test_ack_i(test_ack_i),
        .so_x_i(so_x_i),.so_y_i(so_y_i),.restored_i(restored_i),
        .ist_done_reset_ni(pulse_n),.pll_reset_i({2{pd}}),.pll_guard_ok_i(qualified_guard),
        .pll_lock_i(locks),.clk_ok_i(clk_ok_i),.rst_done_i(rst_done_i),
        .ist_lbist_done_o(ist_mbist_done),.isolate_o(isolate_o),.test_req_o(test_req_o),
        .shift_o(shift_o),.capture_o(capture_o),.scan_in_o(scan_in_o),
        .restore_req_o(restore_req_o),.clk_req_o(clk_req_o),.rst_release_req_o(rst_release_req_o),
        .run_o(run_o),.fail_o(fail_o),.done_o(done_o),.pass_o(pass_o),
        .sig_x_o(sig_x_o),.sig_y_o(sig_y_o),.pattern_o(pattern_o),.bit_o(bit_o),
        .state_o(state_o),.first_state_o(first_state_o),.cause_o(cause_o),
        .restart_phase_o(restart_phase_o),.lane_o(lane_o)
    );
endmodule
`default_nettype wire
