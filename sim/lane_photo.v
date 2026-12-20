// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/lane_photo.v
// 仅仿真。单侧启动复位行为模型。复现模块、总线、旧 IST 与 CPU 的两段移位抽头。
// start_n 控制第一段，完成与锁步共同允许第二段移位。仅用于估算启动时序。
// ==========================================================================
// Selected clk_rst.v L723-799 photo equations only. No library cells.
`timescale 1ns/1ps
`default_nettype none
module lane_photo(
    input wire sys_clk, start_n, ist_mbist_done, lockstep_bist_done_sys,
    output wire modu_rst_n,bus_rst_n,ist_rst_n,cpu_rst_n,core_rst_n
);
    reg [69:0] startup_syn_1;
    reg [31:0] startup_syn_2;
    reg lockstep_bist_done_syn1,lockstep_bist_done_syn2,bist_done;
    always @(posedge sys_clk or negedge start_n)
        if (!start_n) begin
            startup_syn_1<=0;
            lockstep_bist_done_syn1<=0; lockstep_bist_done_syn2<=0;
            bist_done<=0; startup_syn_2<=0;
        end else begin
            startup_syn_1<={startup_syn_1[68:0],1'b1};
            lockstep_bist_done_syn1<=lockstep_bist_done_sys;
            lockstep_bist_done_syn2<=lockstep_bist_done_syn1;
            bist_done<=ist_mbist_done && lockstep_bist_done_syn2;
            if (bist_done) startup_syn_2<={startup_syn_2[30:0],ist_rst_n};
        end
    // 第一段第 32、64、70 级分别释放模块、总线和旧 IST。第二段等锁步完成后才推进。
    assign modu_rst_n=startup_syn_1[31];
    assign bus_rst_n=startup_syn_1[63];
    assign ist_rst_n=startup_syn_1[69];
    assign cpu_rst_n=startup_syn_2[15];
    assign core_rst_n=startup_syn_2[31];
endmodule
`default_nettype wire
