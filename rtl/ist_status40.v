// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  rtl/ist_status40.v
// 可综合 RTL。可选结果快照。源端冻结本次完成或失败时的字段，每个 APB 域独立接收一次。
// 跨域只同步有效电平，数据须保持至硬复位。该编码须与软件确认后启用。
// ==========================================================================
`timescale 1ns/1ps
`default_nettype none
// OPTIONAL new LBIST encoding, NOT legacy MBIST semantics. One boot per POR.
// Send only held data and the sticky valid level. No path to SYS_POR or DFT.
module ist_status40_src(
    input wire sys_clk_i,                      // 系统时钟，在首次完成或失败时记录
    input wire sys_rst_ni,                     // 系统低有效硬复位
    input wire ist_mbist_done,                 // 控制完成事件，不能推断系统已运行
    input wire fail_i,                         // 主控首错锁存
    input wire [1:0] done_i,                   // 已进行签名比较的侧别位图
    input wire [3:0] cause_i,                  // 快照采样时的故障码
    output reg [7:0] payload_o,                // 完成位、三位已比较侧数、四位原因码
    output reg valid_o                         // 快照已冻结，保持至硬复位
);
    // 按位加总已比较的侧数。首次记录后不追写后续故障，运行诊断需另查主控。
    wire [2:0] n_finished={2'b0,done_i[0]}+{2'b0,done_i[1]};
    always @(posedge sys_clk_i or negedge sys_rst_ni)
        if (!sys_rst_ni) begin
            payload_o<=0;
            valid_o<=0;
        end else if (!valid_o && (ist_mbist_done || fail_i)) begin
            // Preserve the actual completion event, never synthesize one on error.
            // A fault observed AFTER the completion snapshot is separate telemetry.
            payload_o<={ist_mbist_done,n_finished,fail_i ? cause_i : 4'd0};
            valid_o<=1;
        end
endmodule

// One receiver per APB clock/reset domain. Source data must stay constant
// until shared POR. Constrain the bundled data path and review CDC/RDC.
// apb_rst_ni must also assert on system POR, with local synchronous release.
module ist_status40_rx(
    input wire apb_clk,                        // 本侧 APB 时钟
    input wire apb_rst_ni,                     // APB 域低有效复位，应覆盖系统硬复位
    input wire [7:0] payload_i,                // 跨域保持数据，在有效同步后一次性采样
    input wire valid_i,                        // 源域有效电平
    output reg [7:0] status_o,                 // APB 侧结果副本
    output reg ready_o                         // 本侧采样完成，局部复位后可以重取
);
    // 同步有效电平后才取整组数据。目的域独立复位后可重新采样仍然有效的快照。
    (* ASYNC_REG="TRUE" *) reg [2:0] valid_sync;
    always @(posedge apb_clk or negedge apb_rst_ni)
        if (!apb_rst_ni) valid_sync<=0;
        else valid_sync<={valid_sync[1:0],valid_i};
    always @(posedge apb_clk or negedge apb_rst_ni)
        if (!apb_rst_ni) begin
            status_o<=0;
            ready_o<=0;
        end else if (valid_sync[2] && !ready_o) begin
            status_o<=payload_i;
            ready_o<=1;
        end
endmodule
`default_nettype wire
