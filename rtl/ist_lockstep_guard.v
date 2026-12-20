// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  rtl/ist_lockstep_guard.v
// 可综合 RTL。可选锁步完成联锁。每侧只接受使能窗口内的新完成，并把超时保留到系统硬复位。
// AXI 域寄存完成判据，SYS 域三级同步。每轮测试前 AXI 域必须先复位。
// ==========================================================================
`timescale 1ns/1ps
`default_nettype none
// Optional strict boot policy. One instance per Lane, one attempt per POR.
// Requires a fresh AXI reset before each attempt and sticky AXI done/error.
// SYS clock is assumed common to both Lane sequencers and the IST trip input.
module ist_lockstep_guard(
    input wire axi_clk,                        // 锁步结果源时钟
    input wire axi_reset_n,                    // AXI 域低有效复位
    input wire clc_bist_en_axi,                // 源域自检窗口使能
    input wire lockstep_done,                  // 源域已完成标志，可能由超时产生
    input wire lockstep_done_error,            // 源域锁步超时，保持至被采样
    input wire sys_clk,                        // 目标系统时钟
    input wire bus_rst_n,                      // 总线复位，仅清除成功同步通路
    input wire sys_por_n,                      // 系统硬复位，低有效，清除超时记录
    output wire clean_sys,                     // 在有效窗口内完成且无超时，同步后输出
    output reg timeout_sys                     // 超时记录，跨总线复位保留至硬复位
);
    // 在窗口内观察到未完成后才允许新的成功结果，滤掉使能前残留的完成位。
    reg armed, clean_axi;
    always @(posedge axi_clk or negedge axi_reset_n)
        if (!axi_reset_n) begin
            armed <= 1'b0;
            clean_axi <= 1'b0;
        end else begin
            // Do not accept completion latched before the window opened.
            if (!lockstep_done) armed <= clc_bist_en_axi;
            // Sample the settled pair before crossing. Never cross a decode
            // of two simultaneously changing flops as an asynchronous level.
            clean_axi <= armed && lockstep_done && !lockstep_done_error;
        end

    // 成功与错误分别同步，成功路径受总线复位控制，错误路径只受硬复位控制。
    (* ASYNC_REG="TRUE" *) reg [2:0] clean_sync, error_sync;
    always @(posedge sys_clk or negedge bus_rst_n)
        if (!bus_rst_n) clean_sync <= 3'b000;
        else clean_sync <= {clean_sync[1:0],clean_axi};
    assign clean_sys = clean_sync[2];

    // Error must stay asserted until sampled. This branch survives bus reset.
    always @(posedge sys_clk or negedge sys_por_n)
        if (!sys_por_n) error_sync <= 3'b000;
        else error_sync <= {error_sync[1:0],lockstep_done_error};
    always @(posedge sys_clk or negedge sys_por_n)
        if (!sys_por_n) timeout_sys <= 1'b0;
        else if (error_sync[2]) timeout_sys <= 1'b1;
endmodule
`default_nettype wire
