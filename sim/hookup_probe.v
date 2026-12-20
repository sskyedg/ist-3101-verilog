// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/hookup_probe.v
// 仅仿真。端口展开检查。以两条五级链和 128 个图形验证例化模板的参数与连线。
// 仅用于编译和位宽检查，无测试激励。实际链表和参考签名需另行确认。
// ==========================================================================
`timescale 1ns/1ps
`default_nettype none
// Syntax/width probe only. No actual SoC top is compiled.
module hookup_probe;
    wire test_mode_pad,sys_clk_i,power_rst_n_valid,pll_lked_Z,ist_mbist_done;
    localparam IST_CHAINS=2,IST_DEPTH=5,IST_PATTERNS=128,IST_LEN_X={2{32'd5}},IST_LEN_Y=IST_LEN_X,
        IST_SEED=32'h1aceb00c,IST_GOLD_X=32'h2c3964e7,IST_GOLD_Y=IST_GOLD_X,IST_GOLD_VALID=1'b1,
        IST_WAIT_MAX=64,IST_SCAN_MAX=1100,IST_LOCK_MAX=2048,IST_LOCK_N=4,IST_RESET_MAX=256;
    `define IST_INCLUDE_HOOKUP
    `include "hookup.v"
    `undef IST_INCLUDE_HOOKUP
endmodule
`default_nettype wire
