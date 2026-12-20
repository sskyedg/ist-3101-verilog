// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/sys_por_photo.v
// 仅仿真。SYS_POR 相关方程模型。保留完成延迟、二次低脉冲、共同 PD 和稳定计数。
// 系统参考两路时钟有固定关系，PLL 锁定由上层驱动。未建模模拟电路或工艺延时。
// ==========================================================================
// Selected ASIC equations transcribed from photos, NOT the original sys_por.v.
// Inputs: already filtered hard POR, related 40 MHz clocks, abstract PLL lock pins.
// Cell muxes are ideal. Soft/watchdog reset, frequency straps and ATE are out of scope.
`timescale 1ns/1ps
`default_nettype none
module sys_por_photo (
    input wire sys_clk_t, sys_clk_i, power_rst_n_valid, test_mode,
    input wire ist_mbist_done, cpu_pll_lock, ddr_pll_lock, rst_n,
    output wire ist_mbist_done_dly_eco2, ist_done_reset, pll_rst,
    output reg pll_lked_tmp,
    output wire pll_lked_Z
);
    // L963-979: both pipelines have no reset in the photographs.
    // 按原方程保留无复位延迟线，前几拍可能为未知值。
    reg [2:0] eco;
    reg [5:0] delay6;
    always @(posedge sys_clk_i) begin
        eco <= {eco[1:0],ist_mbist_done};
        delay6 <= {delay6[4:0],ist_mbist_done_dly_eco2};
    end
    assign ist_mbist_done_dly_eco2=eco[2];
    assign ist_done_reset=~((~delay6[5]) && delay6[0]);

    // L254-274 and L327-345: both edges go through two flops, then async
    // assertion and 64 cycles of synchronous release. PLL macros share .pd.
    // 模拟两级同步和 64 级释放延迟。动态测试模式影响公共 PD。
    reg [1:0] valid_pipe;
    reg [63:0] rst_pipe;
    wire pll_rst_n_valid=power_rst_n_valid && ist_done_reset;
    always @(posedge sys_clk_t) valid_pipe<={valid_pipe[0],pll_rst_n_valid};
    wire pll_rst_n_valid_syn_Z=test_mode ? power_rst_n_valid : valid_pipe[1];
    always @(posedge sys_clk_t or negedge pll_rst_n_valid_syn_Z)
        if (!pll_rst_n_valid_syn_Z) rst_pipe<=0;
        else rst_pipe<={rst_pipe[62:0],1'b1};
    wire pll_rst_n=rst_pipe[63];
    assign pll_rst=test_mode ? ~power_rst_n_valid : ~pll_rst_n;

    // L720-756: count down 1000, register OLD count==0 on the next edge.
    reg [15:0] cnt;
    always @(posedge sys_clk_t or negedge pll_rst_n)
        if (!pll_rst_n) begin cnt<=16'd1000; pll_lked_tmp<=0; end
        else begin
            if (cnt!=0) cnt<=cnt-1'b1;
            if (cnt==0) pll_lked_tmp<=1;
        end
    wire pll_lked=cpu_pll_lock & ddr_pll_lock & pll_lked_tmp;
    wire z_int=test_mode ? pll_lked : (pll_lked && rst_n);
    reg [2:0] z_pipe;
    always @(posedge sys_clk_t or negedge z_int)
        if (!z_int) z_pipe<=0;
        else z_pipe<={z_pipe[1:0],1'b1};
    assign pll_lked_Z=z_pipe[2];
endmodule
`default_nettype wire
