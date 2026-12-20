// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  rtl/lbist_engine.v
// 可综合 RTL。并行直接扫描引擎。逐拍生成激励并压缩上一组的响应，两侧复用一份状态。
// clk40_i 上升沿采样沿前 SO。每次启动重装种子并清空 MISR。脉冲由 DFT 包装层产生。
// CHAINS 为并行链数，DEPTH 为两侧最长链深，PATTERNS 为测试图形数。
// LEN_X、LEN_Y 按每链 32 位打包，第 k 条链从第 32*k 位开始。SEED 须非零。
// ==========================================================================
// L02. Common-clock, direct-access parallel chains. No combinational clock gating.
// The DFT wrapper applies ONE 40 MHz edge on each qualified shift/capture.
`timescale 1ns/1ps
`default_nettype none
module lbist_engine #(
    parameter integer CHAINS=2, DEPTH=5, PATTERNS=4,
    // Chain k uses LEN_[XY][32*k +: 32]. Short chains shift through the same window.
    parameter [32*CHAINS-1:0] LEN_X={CHAINS{DEPTH[31:0]}},
    parameter [32*CHAINS-1:0] LEN_Y={CHAINS{DEPTH[31:0]}},
    parameter [31:0] SEED=32'h1
)(
    input wire clk40_i,                        // 常开系统时钟，使用上升沿
    input wire por_ni,                         // 硬复位，低有效
    input wire start_i,                        // 空闲状态接受启动并重装种子
    input wire abort_i,                        // 同步中止本轮，状态返回空闲
    input wire lane_i,                         // 本次选择的链表，0 为 X，1 为 Y
    input wire [CHAINS-1:0] scan_out_i,        // 移位沿之前的并行链尾响应
    output wire [CHAINS-1:0] scan_in_o,        // 按链号选择伪随机寄存器的两个抽头异或
    output wire shift_o,                       // 本拍应移位，含装载和末次排空
    output wire capture_o,                     // 本拍应捕获，前后各留一拍间隔
    output wire done_o,                        // 结算状态单拍有效，主控在此时比较签名
    output reg [31:0] sig_o,                   // 本轮累计签名，从第二个移位窗口开始更新
    output reg [31:0] pattern_o,               // 图形下标，从零开始，排空时保持最后下标
    output reg [31:0] bit_o                    // 当前窗口的移位下标，从零开始
);
    localparam [2:0] IDLE=0, LOAD=1, CAP=2, DRAIN=3, FIN=4, GAP=5, RET=6;
    reg [2:0] phase;
    reg [31:0] prpg;
    // 32 位左移并截断，原最高位为 1 时按反馈多项式异或。每个移位沿推进一次。
    function automatic [31:0] advance(input [31:0] q);
        advance = {q[30:0],1'b0} ^ (32'h04c11db7 & {32{q[31]}});
    endfunction
    // Each lane uses identical bit ordering. Drive chain k from a different tap.
    genvar k;
    generate for(k=0;k<CHAINS;k=k+1) begin: drive
        assign scan_in_o[k]=prpg[(k*7)%32] ^ prpg[(k*7+11)%32];
    end endgenerate
    // L05. Parallel GF(2) transition: 32 polynomial steps in ONE clock.
    // Constant matrix rows are elaborated once, data path is parity logic.
    // 展开常量矩阵。第 i 个基向量连做 32 步后取第 r 位，得到结果位 r 的输入掩码。
    function automatic [31:0] row_mask(input integer r);
        integer i,j;
        reg [31:0] basis;
        begin
            for(i=0;i<32;i=i+1) begin
                basis=32'b1<<i;
                for(j=0;j<32;j=j+1) basis=advance(basis);
                row_mask[i]=basis[r];
            end
        end
    endfunction
    wire [31:0] mixed;
    genvar r;
    generate for(r=0;r<32;r=r+1) begin: polynomial
        localparam [31:0] ROW=row_mask(r);
        assign mixed[r]=^(sig_o & ROW);
    end endgenerate
    // L06. Only post-response filler is excluded, never arbitrary unknown bits.
    wire [CHAINS-1:0] observed;
    generate for(k=0;k<CHAINS;k=k+1) begin: tail
        // 短链先移完有效位，后续填充不参与压缩。不屏蔽有效窗口内的未知值。
        wire active=lane_i ? bit_o<LEN_Y[32*k+:32] : bit_o<LEN_X[32*k+:32];
        assign observed[k]=active ? scan_out_i[k] : 1'b0;
    end endgenerate
    wire [31:0] sample=observed;
    assign shift_o=(phase==LOAD || phase==DRAIN);
    assign capture_o=(phase==CAP);
    assign done_o=(phase==FIN);
    always @(posedge clk40_i or negedge por_ni) begin
        if(!por_ni) begin
            phase<=IDLE; prpg<=SEED; sig_o<=0; pattern_o<=0; bit_o<=0;
        end else if(abort_i) phase<=IDLE;
        else case(phase)
            IDLE: if(start_i) begin
                phase<=LOAD; prpg<=SEED; sig_o<=0; pattern_o<=0; bit_o<=0;
            end
            // 首次装载链内为旧数据，跳过签名更新。排空只取末次响应，不产生新捕获。
            LOAD,DRAIN: begin
                prpg<=advance(prpg);
                // Discard initial chain contents, include every captured response.
                if(phase==DRAIN || pattern_o!=0) sig_o<=mixed^sample;
                if(bit_o==DEPTH-1) begin
                    bit_o<=0;
                    phase<=(phase==DRAIN) ? FIN : GAP;
                end else bit_o<=bit_o+1'b1;
            end
            // 捕获前后各空一拍，给扫描模式切换留出时间。FIN 只用于结算。
            GAP: phase<=CAP;
            CAP: phase<=RET;
            RET: begin
                if(pattern_o==PATTERNS-1) phase<=DRAIN;
                else begin pattern_o<=pattern_o+1'b1; phase<=LOAD; end
            end
            FIN: phase<=IDLE;
            default: phase<=IDLE; // sequencer watchdog must expire if no result
        endcase
    end
endmodule
`default_nettype wire
