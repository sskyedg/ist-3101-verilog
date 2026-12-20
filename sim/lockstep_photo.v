// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/lockstep_photo.v
// 仅仿真。锁步使能同步、15 路完成汇总、窗口超时及旧复位依赖关系的局部模型。
// 窗口在 AXI 域计数，完成跨回 SYS 域。旧计数到 390 可同时置完成与错误。
// ==========================================================================
`timescale 1ns/1ps
`default_nettype none
// Shared synchronizers and window for T (synthetic) and K (photo) cases.
module tri_photo(input wire clk, rst_n, d, output wire q);
    reg [2:0] pipe;
    always @(posedge clk or negedge rst_n)
        if(!rst_n) pipe<=0;
        else pipe<={pipe[1:0],d};
    assign q=pipe[2];
endmodule

module lockstep_photo(
    input wire sys_clk, clc_rst_n, ist_mbist_done, axi_clk, axi_reset_n,
    input wire bus_rst_n, lockstep_done, lockstep_inside_en_int, lockstep_done_sys_mon,
    output wire clc_bist_en, clc_bist_en_axi, lockstep_done_sys, lockstep_bist_done_sys,
    output reg [15:0] lockstep_bist_wind
);
    wire mid;
    tri_photo en1(sys_clk,clc_rst_n,ist_mbist_done,mid);
    tri_photo en2(sys_clk,clc_rst_n,mid,clc_bist_en);
    tri_photo axi(axi_clk,axi_reset_n,clc_bist_en,clc_bist_en_axi);
    always @(posedge axi_clk or negedge axi_reset_n)
        if(!axi_reset_n) lockstep_bist_wind<=0;
        else if(lockstep_done) lockstep_bist_wind<=0;
        else if(clc_bist_en_axi) lockstep_bist_wind<=lockstep_bist_wind+1'b1;
        else lockstep_bist_wind<=0;
    tri_photo back(sys_clk,bus_rst_n,lockstep_done,lockstep_done_sys);
    assign lockstep_bist_done_sys=lockstep_inside_en_int ?
        (lockstep_done_sys && lockstep_done_sys_mon) : lockstep_done_sys;
endmodule

// single_include.v 476-481, 508-530. Window counter is in lockstep_photo.
// bits [0:14] in ascending order: gmac dma smc apbs3 apbs5 apbs6 pcie_m0
// pcie_m1 pcie_s0 pcie_s1 sram ddr a664 cpu qspi.
module lockstep_result_photo(
    input wire axi_clk, axi_reset_n,
    input wire [14:0] lockbit_done,
    input wire [15:0] lockstep_bist_wind,
    output reg lockstep_done, lockstep_done_error
);
    wire lockstep_done_int=&lockbit_done;
    // 窗口比较使用沿前计数。在边界上全部完成和超时可以同时成立。
    wire expire=(lockstep_bist_wind==16'd390) && !lockstep_done;
    always @(posedge axi_clk or negedge axi_reset_n)
        if (!axi_reset_n) lockstep_done<=0;
        else if (lockstep_done_int) lockstep_done<=1;
        else if (expire) lockstep_done<=1;
    always @(posedge axi_clk or negedge axi_reset_n)
        if (!axi_reset_n) lockstep_done_error<=0;
        else if (expire) lockstep_done_error<=1;
endmodule

// nopad_include.v 5-32. Deliberately retain the unreset first shift register.
module legacy_reset_photo(input wire sys_clk,power_rst_n_valid,ist_rst_n_x,ist_mbist_done,
                          output reg ist_modu_rst_n,ist_done);
    reg [1:0] sys_power_rst_n_valid;
    always @(posedge sys_clk)
        sys_power_rst_n_valid<={sys_power_rst_n_valid[0],power_rst_n_valid};
    always @(posedge sys_clk or negedge sys_power_rst_n_valid[1])
        if(!sys_power_rst_n_valid[1]) ist_done<=0;
        else if(ist_mbist_done) ist_done<=1;
    always @(posedge sys_clk or negedge sys_power_rst_n_valid[1])
        if(!sys_power_rst_n_valid[1]) ist_modu_rst_n<=0;
        else ist_modu_rst_n<=ist_rst_n_x || ist_done;
endmodule
`default_nettype wire
