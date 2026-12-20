// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/tb_old_timeout.v
// 仅仿真。O00 旧计数器边界测试。不给完成应答，比较第 1600000 拍和下一拍。
// 若仅超时就出现 0x80，说明不能把旧完成位解释为签名已通过。
// ==========================================================================
`timescale 1ns/1ps
`default_nettype none
module tb_old_timeout;
    reg clk=0,n=0;
    wire [7:0] status;
    always #12.5 clk=~clk;
    legacy40_photo old(clk,n,1'b0,1'b0,1'b0,,,,,status[6:4],status[3:0],status[7]);
    initial begin
        @(negedge clk); n=1;
        repeat(1600000) @(negedge clk);
        if(status!==0 || old.rg_cnt!==1600000) begin
            $display("FAIL: legacy default limit");
            $finish;
        end
        @(negedge clk);
        if(status!==8'h80 || old.rg_cnt!==1600000) begin
            $display("FAIL: legacy timeout");
            $finish;
        end
        $display("PASS O00 default RG_CNT_NUM=1600000, done at edge 1600001, no response, status=%h",status);
        $finish;
    end
endmodule
`default_nettype wire
