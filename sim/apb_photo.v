// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/apb_photo.v
// 仅仿真。APB 只读行为模型。复现模式、IST 结果、锁步状态和 Lane 编号四个地址。
// 在 APB 建立期采样，访问期保持。X、Y 的本地超时和模块错误分别读回。
// ==========================================================================
`timescale 1ns/1ps
`default_nettype none
// Read-only excerpt of sys_ctrl.v. Only the four addresses below are modeled.
// Do not use this as a replacement for the real APB slave.
module apb_photo(
    input wire apb_clk, apb_reset_n, psel, penable, pwrite,
    input wire [31:0] paddr,
    input wire [1:0] inside_en, lane_id, done_axi, timeout_axi,
    // These are already in the APB domain, indexed like the K-group done bits.
    input wire [14:0] errors_x_apb, errors_y_apb,
    input wire [31:0] ist_result_x, ist_result_y,
    output wire [31:0] prdata_x, prdata_y
);
    wire [1:0] done_local, timeout_local;
    wire rd_en=psel & !penable & !pwrite;
    genvar i;
    generate
    for(i=0;i<2;i=i+1) begin: lanes
        tri_photo d(apb_clk,apb_reset_n,done_axi[i],done_local[i]);
        tri_photo t(apb_clk,apb_reset_n,timeout_axi[i],timeout_local[i]);
        wire done_apb=inside_en[i] ? done_local[i] && done_local[1-i] : done_local[i];
        wire [14:0] e=i==0 ? errors_x_apb : errors_y_apb;
        // Match sys_ctrl 442-462, MSB first. Order differs from done vector.
        // 状态位 0 是完成，位 1 是本地超时。错误位要按寄存器顺序重排。
        wire [31:0] status={15'b0,e[14],e[7],e[6],e[9],e[8],e[5],e[4],
                           e[12],e[3],e[13],e[11],e[10],e[2],e[1],e[0],
                           timeout_local[i],done_apb};
        reg [31:0] prdata;
        always @(negedge apb_reset_n or posedge apb_clk)
            if(!apb_reset_n) prdata<=0;
            else if(rd_en) begin
                case(paddr)
                    32'h2014_0030: prdata<={31'b0,inside_en[i]};
                    32'h2014_0040: prdata<=i==0 ? ist_result_x : ist_result_y;
                    32'h2014_00c8: prdata<=status;
                    32'h2014_0100: prdata<={31'b0,lane_id[i]};
                    default: prdata<=0; // omitted addresses out of scope
                endcase
            end
        if(i==0) assign prdata_x=prdata;
        else assign prdata_y=prdata;
    end
    endgenerate
endmodule
`default_nettype wire
