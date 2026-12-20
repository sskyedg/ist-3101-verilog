// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  rtl/ist_lbist_top.v
// 可综合 RTL。双侧自检调度器。顺序测试 X、Y，保存签名和首错，监视交还、PLL、切钟与复位。
// clk40_i 上升沿采样。por_ni 为独立硬复位，不可由被监控的二次复位驱动。
// CHAINS 为并行链数，DEPTH 为两侧最长链深，PATTERNS 为测试图形数。
// LEN_X、LEN_Y 按每链 32 位打包，第 k 条链从第 32*k 位开始。SEED 须非零。
// GOLD_X、GOLD_Y 必须来自最终网表，GOLD_VALID 为 0 时禁止成功启动。
// WAIT_MAX、SCAN_MAX、LOCK_MAX、RESET_MAX 分别限制普通握手、单侧测试、
// 二次复位至重锁以及复位释放的拍数。LOCK_N 为要求的连续稳定拍数。
// ==========================================================================
// L01. Dual symmetrical lanes, serial use of one common 40 MHz engine.
// ALL status inputs are already qualified in clk40_i domain. No raw clock/reset pins driven.
// Intentionally closed until parameters and external config identity are both authorized.
`timescale 1ns/1ps
`default_nettype none
module ist_lbist_top #(
    parameter integer CHAINS=2, DEPTH=5, PATTERNS=4,
    // Chain k uses LEN_[XY][32*k +: 32]. Short chains shift through the same window.
    parameter [32*CHAINS-1:0] LEN_X={CHAINS{DEPTH[31:0]}},
    parameter [32*CHAINS-1:0] LEN_Y={CHAINS{DEPTH[31:0]}},
    parameter [31:0] SEED=32'h1, GOLD_X=0, GOLD_Y=0,
    parameter GOLD_VALID=1'b0,
    parameter [31:0] WAIT_MAX=64, SCAN_MAX=256, LOCK_MAX=2048, LOCK_N=4,
    parameter [31:0] RESET_MAX=WAIT_MAX
)(
    input wire clk40_i,                        // 40 MHz。PLL二次复位时不能停钟
    input wire por_ni,                         // 异步置低，40 MHz 同步撤销，不接后续功能复位
    input wire cfg_ok_i,                       // 全轮及运行期保持，独立检查版本与配置
    input wire iso_ok_i,                       // 启动至RESET完成前维持。首轮锁定不改变隔离
    input wire trip_i,                         // 故障保持，紧急动作另走独立路径
    input wire [1:0] test_ack_i,               // 仅被选侧确认资源就绪，全程保持，退出后归零
    input wire [CHAINS-1:0] so_x_i,            // 移位沿前值，链k连位k，同步时序数据
    input wire [CHAINS-1:0] so_y_i,            // 移位沿前值，链k连位k，同步时序数据
    input wire restored_i,                     // 收到restore_req后确认测试已退且功能复位已重建，锁存至POR
    // SYS_POR observations, synchronized in the always-on 40 MHz domain.
    // ist_done_reset_ni is the active-low pulse readback, not the IST reset.
    input wire ist_done_reset_ni,              // 原图低有效脉冲的同步回读。禁止接IST自身复位
    input wire pll_guard_ok_i,                 // 本轮稳定计时到期。二次复位清零并重新计时
    input wire [1:0] pll_reset_i, pll_lock_i, // active high, [0] CPU, [1] DDR
    output reg [2:0] restart_phase_o,          // PLL阶段子状态0至4。故障后保持
    input wire clk_ok_i,                       // 本轮clk_req后确认切换完成且时钟可用
    input wire [1:0] rst_done_i,               // 各侧功能复位同步撤销完成，持续监视
    output wire isolate_o,                     // 业务隔离请求，RUN才低，独立紧急路径优先
    output reg [1:0] test_req_o,               // 仅一侧有权，01选X，10选Y
    output wire [CHAINS-1:0] scan_in_o,        // 两侧共用，仅有shift的一侧接受
    output wire [1:0] shift_o,                 // 有效周期对选中侧施加一次40 MHz移位，不可直接作时钟
    output wire [1:0] capture_o,               // 有效周期对选中侧施加一次40 MHz捕获，切勿在GAP或RET加脉冲
    // Sticky success event to the original edge detector. SYS_POR owns PLL startup.
    output reg restore_req_o,                  // 请求退出并重建复位，已发出则保持到POR，不能直接持续压住功能复位
    output reg ist_lbist_done_o,               // 两侧通过且退出恢复完成后升高。保持到硬复位。仅驱动原检测链
    output reg clk_req_o,                      // 请求切换功能时钟，已发出则保持到POR
    output reg rst_release_req_o,              // 请求释放，两侧各自同步，失败撤销
    output reg run_o,                          // 具备启动条件，不是物理防护的唯一依据
    output reg fail_o,                         // 首次采样错误后保持至POR
    output reg [1:0] done_o,                   // 成功或签名不符置位，其他故障不补位
    output reg [1:0] pass_o,                   // 仅签名匹配且无优先故障置位
    output reg [31:0] sig_x_o,                 // done位0有效时为X本轮最终值
    output reg [31:0] sig_y_o,                 // done位1有效时为Y本轮最终值
    output reg [3:0] state_o,                  // 主状态，0 至 9 分别对应 ARM 至 FAIL
    output reg [3:0] first_state_o,            // fail_o有效时首错前状态
    output reg [3:0] cause_o,                  // 首错原因码，多个异常同拍出现时记录最高优先级原因
    output reg lane_o,                         // 0为X，1为Y，退出后不能用于归咎PLL
    output wire [31:0] pattern_o,              // 从0数，DRAIN保持P减一
    output wire [31:0] bit_o                   // 移位期间从0至D减一，非首错快照
);
    localparam [3:0] ARM=0, ENTER=1, TEST=2, LEAVE=3, RESTORE=4,
                     PLL=5, CLOCK=6, RESET=7, RUN=8, FAIL=9;
    localparam [3:0] TRIP=1, CONFIG_ERR=2, INTERLOCK=3, HANDSHAKE=4,
                     TIMEOUT=5, SIG_X=6, SIG_Y=7, RESTART_ERR=8,
                     LOST_LOCK=9, BAD_CLOCK=10, BAD_RESET=11, BAD_STATE=12;
    // L07. The common shift window must equal the longest of both lane maps.
    // 所有链均应非空且不超过公共窗口。至少一条链达到最大深度，避免多移无效位。
    function automatic valid_map(input [32*CHAINS-1:0] x,y);
        integer j;
        reg reached;
        begin
            valid_map=1; reached=0;
            for(j=0;j<CHAINS;j=j+1) begin
                if(x[32*j+:32]==0 || y[32*j+:32]==0 ||
                   x[32*j+:32]>DEPTH || y[32*j+:32]>DEPTH) valid_map=0;
                if(x[32*j+:32]==DEPTH || y[32*j+:32]==DEPTH) reached=1;
            end
            valid_map=valid_map && reached;
        end
    endfunction
    // 最后排空还需要一整个窗口。计入每组 3 拍转换与捕获，另加 1 拍结算。
    localparam [63:0] SHIFTS=(64'd1+PATTERNS)*DEPTH;
    localparam [63:0] TEST_TICKS=SHIFTS+64'd3*PATTERNS+64'd1;
    localparam PARAM_OK=valid_map(LEN_X,LEN_Y) && TEST_TICKS<SCAN_MAX && (CHAINS>=1 && CHAINS<=32 && DEPTH>0 && PATTERNS>0 &&
                         SEED!=0 && WAIT_MAX>=2 && RESET_MAX>=2 && SCAN_MAX>=2 &&
                         LOCK_N>=1 && LOCK_MAX>LOCK_N && GOLD_VALID==1'b1);
    reg [31:0] age, stable;
    // One timeout covers the whole second reset, guard interval and re-lock.
    localparam [2:0] WAIT_PULSE=0, IN_PULSE=1, CHECK_CLEAR=2,
                     WAIT_RELEASE=3, QUALIFY=4;
    wire reset_seen = (pll_reset_i==2'b11 && pll_lock_i==0 && !pll_guard_ok_i);
    wire lock_ready = (pll_reset_i==0 && pll_guard_ok_i && pll_lock_i==2'b11);
    // 不同阶段使用独立截止值。重启各子阶段共享 LOCK_MAX，不能重置截止计数。
    wire [31:0] limit=(state_o==TEST) ? SCAN_MAX : (state_o==PLL) ? LOCK_MAX :
                      (state_o==RESET) ? RESET_MAX : WAIT_MAX;
    wire [1:0] side=lane_o ? 2'b10 : 2'b01;
    wire [31:0] expected=lane_o ? GOLD_Y : GOLD_X;
    wire [31:0] sig;
    wire shift, capture, finish;
    wire complete=(&done_o) && (&pass_o);
    wire start=(state_o==ENTER && test_ack_i==side);
    reg [3:0] fault;
    assign isolate_o=~run_o;
    // Registered state determines requests. Emergency clock suppression belongs in DFT cells.
    assign shift_o=test_req_o & {2{shift && state_o==TEST}};
    assign capture_o=test_req_o & {2{capture && state_o==TEST}};
    lbist_engine #(.CHAINS(CHAINS),.DEPTH(DEPTH),.PATTERNS(PATTERNS),.SEED(SEED),
      .LEN_X(LEN_X),.LEN_Y(LEN_Y)) engine(
      .clk40_i(clk40_i),.por_ni(por_ni),.lane_i(lane_o),.start_i(start),.abort_i(fault!=0 || fail_o),
      .scan_out_i(lane_o ? so_y_i : so_x_i),.scan_in_o(scan_in_o),
      .shift_o(shift),.capture_o(capture),.done_o(finish),.sig_o(sig),
      .pattern_o(pattern_o),.bit_o(bit_o));

    // L08. Count issued shift/capture commands, independent of the engine phase.
    // This cannot observe physical clock pulses downstream of the DFT wrapper.
    reg [31:0] n_shift,n_capture;
    always @(posedge clk40_i or negedge por_ni) begin
        if(!por_ni) begin n_shift<=0; n_capture<=0; end
        else if(start && fault==0) begin n_shift<=0; n_capture<=0; end
        else if(state_o==TEST && !fail_o && fault==0) begin
            if(|shift_o) n_shift<=n_shift+1'b1;
            if(|capture_o) n_capture<=n_capture+1'b1;
        end
    end
    // 同时检查执行拍数、动作计数和末尾下标，避免错误跳转到 FIN 后仅凭签名通过。
    wire finish_valid=(age==TEST_TICKS-1 && n_shift==SHIFTS && n_capture==PATTERNS &&
                       pattern_o==PATTERNS-1 && bit_o==0 && !shift && !capture);
    // L03. A deadline edge cannot double as a successful response.
    // 组合首错优先级由上到下。超时与应答同拍时先超时。输出只在时钟沿被锁存。
    always @* begin
        fault=0;
        if(trip_i) fault=TRIP;
        else if(!PARAM_OK || (state_o!=ARM && !cfg_ok_i)) fault=CONFIG_ERR;
        else if(state_o>RUN || (state_o>=RESTORE && !complete) ||
                (state_o<=LEAVE && (lane_o ? (pass_o!=1 && state_o!=LEAVE) :
                                            (pass_o!=0 && state_o!=LEAVE))) ||
                (state_o==LEAVE && pass_o!=(lane_o ? 2'b11 : 2'b01)) ||
                (done_o!=pass_o) || (run_o!=(state_o==RUN)) ||
                (ist_lbist_done_o!=(state_o>=PLL)) || (clk_req_o!=(state_o>=CLOCK)) ||
                (rst_release_req_o!=(state_o>=RESET)) ||
                (restore_req_o!=(state_o>=RESTORE)) ||
                (test_req_o!=((state_o==ENTER || state_o==TEST) ? side : 0))) fault=BAD_STATE;
        else if(state_o!=RUN && age>=limit-1'b1) fault=TIMEOUT;
        else if(state_o!=ARM && state_o!=RUN && !iso_ok_i) fault=INTERLOCK;
        // First locks are legal. Only the second reset and re-lock can qualify startup.
        else if((!ist_lbist_done_o && !ist_done_reset_ni) ||
                (restart_phase_o>=CHECK_CLEAR && !ist_done_reset_ni) ||
                (restart_phase_o>QUALIFY) ||
                (state_o<PLL && restart_phase_o!=WAIT_PULSE) ||
                (state_o>=CLOCK && restart_phase_o!=QUALIFY) ||
                (restart_phase_o==QUALIFY && pll_reset_i!=0)) fault=RESTART_ERR;
        else if(state_o>=CLOCK && !lock_ready) fault=LOST_LOCK;
        else if((!clk_req_o && clk_ok_i) || (state_o>=RESET && !clk_ok_i)) fault=BAD_CLOCK;
        else if((!rst_release_req_o && rst_done_i!=0) ||
                (state_o==RUN && rst_done_i!=3)) fault=BAD_RESET;
        else if((!restore_req_o && restored_i) || (state_o>=PLL && !restored_i)) fault=INTERLOCK;
        else if(state_o==ENTER || state_o==LEAVE) begin
            if(test_ack_i!=0 && test_ack_i!=side) fault=HANDSHAKE;
        end else if(state_o==TEST) begin
            if(test_ack_i!=side) fault=HANDSHAKE;
            else if(finish && !finish_valid) fault=BAD_STATE;
            else if(finish && sig!=expected) fault=lane_o ? SIG_Y : SIG_X;
        end else if(test_ack_i!=0) fault=HANDSHAKE;
    end

    // L04. Only POR clears a failure. Keep previously requested clocks alive for reset.
    always @(posedge clk40_i or negedge por_ni) begin
        if(!por_ni) begin
            state_o<=ARM; lane_o<=0; first_state_o<=0; cause_o<=0; fail_o<=0;
            done_o<=0; pass_o<=0; sig_x_o<=0; sig_y_o<=0; test_req_o<=0;
            restore_req_o<=0; ist_lbist_done_o<=0; clk_req_o<=0; rst_release_req_o<=0;
            run_o<=0; age<=0; stable<=0; restart_phase_o<=WAIT_PULSE;
        end else if(fail_o) begin
            state_o<=FAIL; run_o<=0; rst_release_req_o<=0; test_req_o<=0;
        end else if(fault!=0) begin
            state_o<=FAIL; first_state_o<=state_o; cause_o<=fault; fail_o<=1;
            run_o<=0; rst_release_req_o<=0; test_req_o<=0;
            // 签名错误表示该侧已经比较。保留实测值并置 done，该侧 pass 保持为零。
            if(fault==SIG_X || fault==SIG_Y) begin
                done_o<=done_o | side;
                if(lane_o) sig_y_o<=sig; else sig_x_o<=sig;
            end
        end else begin
            if(state_o!=RUN) age<=age+1'b1;
            case(state_o)
                // 启动时等待配置和隔离。ENTER 只允许当前侧应答，随后由引擎处理整侧图形。
                ARM: if(cfg_ok_i && iso_ok_i) begin
                    state_o<=ENTER; test_req_o<=1; age<=0;
                end
                ENTER: if(start) begin state_o<=TEST; age<=0; end
                TEST: if(finish && sig==expected) begin
                    if(lane_o) sig_y_o<=sig; else sig_x_o<=sig;
                    done_o<=done_o | side; pass_o<=pass_o | side;
                    test_req_o<=0; state_o<=LEAVE; age<=0;
                end
                // 撤销选择后等待应答全部消失，再换侧或发起恢复。
                LEAVE: if(test_ack_i==0) begin
                    age<=0;
                    if(!lane_o) begin lane_o<=1; test_req_o<=2; state_o<=ENTER; end
                    else begin restore_req_o<=1; state_o<=RESTORE; end
                end
                // 先恢复再触发原 SYS_POR 检测链。恢复应答不能等待二次锁定。
                RESTORE: if(restored_i && complete) begin
                    ist_lbist_done_o<=1; state_o<=PLL; stable<=0; age<=0;
                end
                PLL: case(restart_phase_o)
                    // 按顺序检查低脉冲、复位清除旧资格、释放 PD、连续锁定，避免使用上一轮锁定。
                    WAIT_PULSE: if(!ist_done_reset_ni) restart_phase_o<=IN_PULSE;
                    IN_PULSE: if(ist_done_reset_ni) restart_phase_o<=CHECK_CLEAR;
                    // The original release delay holds both PLLs reset after the pulse.
                    // Require real reset feedback AND invalidation of both old locks.
                    CHECK_CLEAR: if(reset_seen) restart_phase_o<=WAIT_RELEASE;
                    WAIT_RELEASE: if(pll_reset_i==2'b00) restart_phase_o<=QUALIFY;
                    QUALIFY: if(lock_ready) begin
                        if(stable==LOCK_N-1'b1) begin
                            clk_req_o<=1; state_o<=CLOCK; age<=0;
                        end else stable<=stable+1'b1;
                    end else stable<=0;
                    default: restart_phase_o<=WAIT_PULSE; // illegal phase caught above
                endcase
                // 功能时钟可用后才放复位，双侧回读同时有效才能进入运行。
                CLOCK: if(clk_ok_i) begin rst_release_req_o<=1; state_o<=RESET; age<=0; end
                RESET: if(rst_done_i==3) begin run_o<=1; state_o<=RUN; age<=0; end
                RUN: state_o<=RUN;
                default: begin state_o<=FAIL; fail_o<=1; cause_o<=BAD_STATE;
                    first_state_o<=state_o; run_o<=0; rst_release_req_o<=0; test_req_o<=0; end
            endcase
        end
    end
endmodule
`default_nettype wire
