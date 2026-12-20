// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/legacy40_photo.v
// 仅仿真。旧结果寄存器与模式方程模型。比较四次结果位图、超时完成和新双侧签名语义。
// 覆盖 SYN_RTL 和另一计时分支。旧 MBIST TRST 不能当作 CPU 的扫描复位。
// ==========================================================================
`timescale 1ns/1ps
`default_nettype none
// Simulation-only reconstruction from IMG_20261219_112203..112215.
// Active equations of top/IST.v, excluding commented stimulus lines 48-82.
// Parameter selects the original SYN_RTL branch for side-by-side comparison.
module legacy40_photo #(
    parameter SYN_BRANCH=1,
    parameter [31:0] RG_CNT_NUM=1600000
)(
    input wire sys_clk,rst_n,test_program_done,test_fail_flag,test_mode,
    output wire clock,reset,
    output reg [1:0] test_program_index,
    output wire enable,
    output reg [2:0] done_cnt,
    output reg [3:0] test_result,
    output reg ist_mbist_done
);
    reg done_d1,done_d2,done_d3,enable_t,test_fail_flag_reg;
    reg [1:0] start_cnt;
    reg [31:0] rg_cnt;
    wire done_pedge=done_d1 && !done_d2;
    wire done_pedge_d1=done_d2 && !done_d3;
    assign clock=sys_clk;
    assign reset=rst_n;
    assign enable=(~test_mode) & enable_t;
    always @(posedge sys_clk or negedge rst_n)
        if(!rst_n) rg_cnt<=0;
        else if(rg_cnt!=RG_CNT_NUM) rg_cnt<=rg_cnt+1'b1;
    always @(posedge sys_clk or negedge rst_n)
        if(!rst_n) start_cnt<=0;
        else if(enable) start_cnt<=0;
        else if((start_cnt!=2'd3) & (~enable)) start_cnt<=start_cnt+1'b1;
    always @(posedge sys_clk or negedge rst_n)
        if(!rst_n) enable_t<=0;
        else if((start_cnt==2'd2) & (~ist_mbist_done)) enable_t<=1;
        else if(done_pedge) enable_t<=0;
    always @(posedge sys_clk or negedge rst_n)
        if(!rst_n) begin test_program_index<=0; done_cnt<=0; end
        else if(done_pedge_d1) begin
            test_program_index<=test_program_index+1'b1;
            done_cnt<=done_cnt+1'b1;
        end
    always @(posedge sys_clk or negedge rst_n)
        if(!rst_n) ist_mbist_done<=0;
        else if(SYN_BRANCH ? ((done_cnt==3'd4)||(rg_cnt==RG_CNT_NUM)) :
                              (rg_cnt==32'd1000)) ist_mbist_done<=1;
    always @(posedge sys_clk or negedge rst_n)
        if(!rst_n) test_fail_flag_reg<=0;
        else test_fail_flag_reg<=test_fail_flag;
    // Lines 160-194 are four separate writes with identical timing.
    always @(posedge sys_clk or negedge rst_n)
        if(!rst_n) test_result<=0;
        else if(done_pedge && done_cnt<4) test_result[done_cnt[1:0]]<=test_fail_flag_reg;
    always @(posedge sys_clk or negedge rst_n)
        if(!rst_n) begin done_d1<=1; done_d2<=1; done_d3<=1; end
        else begin
            done_d1<=test_program_done;
            done_d2<=done_d1;
            done_d3<=done_d2;
        end
endmodule

// single_include.v 872-874, pad_bist.v 514-540 and 732-751.
// Assume the TOP dynamic mode reaches single_include unmodified.
// 本段仅复现测试模式方程。门控允许、扫描模式以及 SE 是三种不同的控制量。
module cpu_mode_photo(
    input wire sys_clk_i,power_rst_n_valid,test_mode_i,test_mode,
    input wire gpio_model,gpio_scan,gpio_trst_n,ist_mbist_done,
    output wire cpu_mbist_mode,cpu_scan_mode,cpu_icg_scan_enable,mbist_trst_n
);
    wire model_sel=test_mode_i ? gpio_model : 1'b0;
    wire scan_enable=test_mode_i ? gpio_scan : 1'b0;
    assign cpu_mbist_mode=test_mode & ~model_sel;
    assign cpu_scan_mode=test_mode & model_sel;
    assign cpu_icg_scan_enable=cpu_mbist_mode | scan_enable | ~ist_mbist_done;
    reg [7:0] dly_trst_eco;
    always @(posedge sys_clk_i or negedge power_rst_n_valid)
        if(!power_rst_n_valid) dly_trst_eco<=0;
        else if(ist_mbist_done) dly_trst_eco<=0;
        else dly_trst_eco<={dly_trst_eco[6:0],1'b1};
    assign mbist_trst_n=test_mode_i ? gpio_trst_n : dly_trst_eco[7];
endmodule
`default_nettype wire
