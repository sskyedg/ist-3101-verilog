// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  rtl/ist_lane_start.v
// 可综合 RTL。单侧功能启动许可。每个 Lane 单独例化，防止首次锁定过早放开功能域。
// 任一资格撤销即异步清零，lane_sys_clk 连续三个上升沿后同步放行。
// ==========================================================================
// Normal boot only. One per lane, upstream of functional reset consumers.
// Keep the original raw Z path to SYS_POR monitors, IST and clock managers.
// The reset source merge needs technology reset cells + RDC/STA sign-off.
// Do not use this on the local test reset path or to start lane_sys_clk.
`timescale 1ns/1ps
`default_nettype none
module ist_lane_start (
    input wire lane_sys_clk,                   // 目标侧常开系统时钟
    input wire power_rst_n_valid,              // 低有效硬复位
    input wire pll_lked_Z,                     // 系统锁定资格，撤销时立即复位
    input wire rst_release_req_i,              // 主控完成二次资格确认后发出的释放许可
    output wire func_start_n_o                 // 本侧功能启动序列的低有效复位
);
    // Sources must be clean levels. Only this synchronizer sees the merge.
    // 异步撤销保证资格消失时不等下一个上升沿。复位合并单元和约束应由物理实现确认。
    wire start_arst_n = power_rst_n_valid && pll_lked_Z && rst_release_req_i;
    (* ASYNC_REG="TRUE" *) reg [2:0] release_pipe;
    always @(posedge lane_sys_clk or negedge start_arst_n)
        if (!start_arst_n) release_pipe <= 3'b000;
        else release_pipe <= {release_pipe[1:0],1'b1};
    assign func_start_n_o = release_pipe[2];
endmodule
`default_nettype wire
