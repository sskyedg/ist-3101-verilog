// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/tb_apb.v
// 仅仿真。A 组 APB 读回测试。逐位扫描 15 路错误，核对地址、建立期和局部复位行为。
// 示例 APB 周期 20 ns。每次读操作在建立期后及访问期后各比较一次。
// ==========================================================================
`timescale 1ns/1ps
`default_nettype none
module tb_apb;
    localparam [31:0] C8=32'h2014_00c8;
    reg clk=0, rst_n=1, sel=0, en=0, wr=0;
    reg [31:0] addr=0;
    reg [1:0] mode=3,done=0,timeout=0;
    reg [14:0] ex=0,ey=0;
    wire [31:0] x,y;
    always #10 clk=~clk;
    apb_photo dut(clk,rst_n,sel,en,wr,addr,mode,2'b10,done,timeout,ex,ey,
                  32'h12345678,32'habcdef01,x,y);
    task automatic check(input [31:0] a,b);
        if(x!==a || y!==b) begin
            $display("FAIL: addr=%h expected=%h,%h got=%h,%h",addr,a,b,x,y);
            $finish;
        end
    endtask
    // 建立阶段读取并在访问阶段复查，确保输出保持。
    task automatic read_pair(input [31:0] offset,a,b);
        begin
            @(negedge clk); addr=offset; sel=1; en=0; wr=0;
            @(negedge clk); check(a,b); en=1;
            @(negedge clk); check(a,b); en=0; sel=0;
        end
    endtask
    // 同一错误位分别注入 X、Y，避免错误映射或对端串扰。
    task automatic test_bit(input integer index, bit_number);
        begin
            ex=15'b1<<index; ey=0;
            read_pair(C8,1 | (1<<bit_number),1);
            ex=0; ey=15'b1<<index;
            read_pair(C8,1,1 | (1<<bit_number));
            ey=0;
            $display("BIT done_index=%0d c8_bit=%0d",index,bit_number);
        end
    endtask
    initial begin
        $dumpfile("apb.vcd"); $dumpvars(0,tb_apb);
        #2; rst_n=0; #1; check(0,0);
        @(negedge clk); rst_n=1;
        read_pair(C8,0,0);
        $display("PASS A00 reset and waiting");
        done=1; timeout=1;
        repeat(3) @(negedge clk);
        read_pair(C8,2,0);
        $display("PASS A01 local X timeout before peer done");
        mode=0;
        read_pair(C8,3,0);
        $display("PASS A02 local completion with inside disabled");
        done=3; mode=3;
        repeat(3) @(negedge clk);
        read_pair(C8,3,1);
        $display("PASS A03 peer sees done without local timeout");
        timeout=0; done=0; rst_n=0; #1; check(0,0);
        @(negedge clk); rst_n=1; done=3;
        repeat(3) @(negedge clk);
        // K index -> APB bit. Exercise both lane ports independently.
        test_bit(0,2); test_bit(1,3); test_bit(2,4); test_bit(3,8);
        test_bit(4,10); test_bit(5,11); test_bit(6,14); test_bit(7,15);
        test_bit(8,12); test_bit(9,13); test_bit(10,5); test_bit(11,6);
        test_bit(12,9); test_bit(13,7); test_bit(14,16);
        $display("PASS A04 all 15 IP errors on each lane");
        ex=15'h7fff; ey=15'h7fff; timeout=3;
        repeat(3) @(negedge clk);
        read_pair(C8,32'h1ffff,32'h1ffff);
        $display("PASS A05 all flags and reserved zeros");
        read_pair(32'h2014_0030,1,1);
        read_pair(32'h2014_0100,0,1);
        read_pair(32'h2014_0040,32'h12345678,32'habcdef01);
        $display("PASS A06 mode, lane ID and opaque IST result");
        addr=C8; sel=1; wr=1; en=0;
        @(negedge clk); en=1;
        @(negedge clk); sel=0; en=0; wr=0; check(32'h12345678,32'habcdef01);
        @(negedge clk); check(32'h12345678,32'habcdef01);
        $display("PASS A07 write and idle do not sample PRDATA");
        ex=0;ey=0;sel=1;
        @(negedge clk); check(3,3); en=1; ex=15'h7fff;
        @(negedge clk); check(3,3); sel=0; en=0; ex=0;
        $display("PASS A08 setup samples, access holds");
        rst_n=0; #1; check(0,0);
        @(negedge clk); rst_n=1;
        // First setup at the third synchronizer edge observes the old Q.
        repeat(2) @(negedge clk); sel=1;
        @(negedge clk); check(0,0); en=1;
        @(negedge clk); en=0;
        @(negedge clk); check(3,3); en=1;
        @(negedge clk); check(3,3);
        $display("PASS A09 resampling after APB reset with sticky AXI source");
        $finish;
    end
endmodule
`default_nettype wire
