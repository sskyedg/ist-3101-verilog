// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/tb.v
// 仅仿真。L 组内核测试。两条五级模拟链驱动完整状态机，对比签名、握手、超时和内部计数。
// 系统周期 25 ns。edges.csv 保存逐拍输入和结果。L32 是 L31 中途复位后的内部标记。
// ==========================================================================
`default_nettype none
`timescale 1ns/1ps
// Simulation-only pair. Neither the circuit nor the constants describe production silicon.
module mock_lane(input wire clk,shift,capture,input wire [1:0] si,output wire [1:0] so);
    reg [4:0] a,b; // deliberately unknown until first load
    assign so={b[4],a[4]};
    always @(posedge clk) begin
        if(shift) begin a<={a[3:0],si[0]}; b<={b[3:0],si[1]}; end
        else if(capture) begin
            a<={a[3:0],a[4]^a[2]^b[0]} ^ {b[1:0],b[4:2]};
            b<={b[0],b[4:1]} ^ (a | 5'b00101);
        end
    end
endmodule

module tb;
    reg clk40_i=0,por_ni=1,cfg_ok_i,iso_ok_i,trip_i,restored_i,clk_ok_i;
    always #12.5 clk40_i=~clk40_i;
    reg ist_done_reset_ni, pll_guard_ok_i;
    reg [1:0] pll_reset_i;
    wire [2:0] restart_phase_o;
    reg [1:0] test_ack_i,pll_lock_i,rst_done_i;
    wire isolate_o,restore_req_o,ist_lbist_done_o,clk_req_o,rst_release_req_o,run_o,fail_o,lane_o;
    wire [1:0] test_req_o,shift_o,capture_o,done_o,pass_o,scan_in_o,sx,sy;
    wire [31:0] sig_x_o,sig_y_o,pattern_o,bit_o;
    wire [3:0] state_o,first_state_o,cause_o;
    integer n,cy,fd,xs,ys,xc,yc,stall,locks,pr;
    reg [3:0] prev;
    wire [1:0] so_x_i=sx ^ ((n==1 && pattern_o==7 && bit_o==4 && xc==8)?2'b01:0);
    wire [1:0] so_y_i=sy ^ ((n==33 && pattern_o==7 && yc==8 && bit_o==3)?2'b01:0)
        ^ ((n==33 && pattern_o==7 && yc==8 && bit_o==4)?2'b10:0) ^ ((n==2 && pattern_o==7 && bit_o==4 && yc==8)?2'b01:0);
    mock_lane x(clk40_i,shift_o[0],capture_o[0],scan_in_o,sx);
    mock_lane y(clk40_i,shift_o[1],capture_o[1],scan_in_o,sy);
    ist_lbist_top #(.PATTERNS(8),.SEED(32'h1aceb00c),.GOLD_VALID(1),
        .GOLD_X(32'h7fca3953),.GOLD_Y(32'h7fca3953),
        .WAIT_MAX(10),.SCAN_MAX(71),.LOCK_MAX(12),.LOCK_N(4)) u(
        .clk40_i(clk40_i),
        .por_ni(por_ni),
        .cfg_ok_i(cfg_ok_i),
        .iso_ok_i(iso_ok_i),
        .trip_i(trip_i),
        .test_ack_i(test_ack_i),
        .so_x_i(so_x_i),
        .so_y_i(so_y_i),
        .restored_i(restored_i),
        .ist_done_reset_ni(ist_done_reset_ni),
        .pll_guard_ok_i(pll_guard_ok_i),
        .pll_reset_i(pll_reset_i),
        .pll_lock_i(pll_lock_i),
        .restart_phase_o(restart_phase_o),
        .clk_ok_i(clk_ok_i),
        .rst_done_i(rst_done_i),
        .isolate_o(isolate_o),
        .test_req_o(test_req_o),
        .scan_in_o(scan_in_o),
        .shift_o(shift_o),
        .capture_o(capture_o),
        .restore_req_o(restore_req_o),
        .ist_lbist_done_o(ist_lbist_done_o),
        .clk_req_o(clk_req_o),
        .rst_release_req_o(rst_release_req_o),
        .run_o(run_o),
        .fail_o(fail_o),
        .done_o(done_o),
        .pass_o(pass_o),
        .sig_x_o(sig_x_o),
        .sig_y_o(sig_y_o),
        .state_o(state_o),
        .first_state_o(first_state_o),
        .cause_o(cause_o),
        .lane_o(lane_o),
        .pattern_o(pattern_o),
        .bit_o(bit_o)
    );
    // Closed-by-default instance with no golden configuration.
    wire unconfigured, unsafe;
    ist_lbist_top disabled_dut(.clk40_i(clk40_i),.por_ni(por_ni),.cfg_ok_i(1'b1),
        .iso_ok_i(1'b1),.trip_i(1'b0),.test_ack_i(2'b0),.so_x_i(2'b0),.so_y_i(2'b0),
        .ist_done_reset_ni(1'b1),.pll_guard_ok_i(1'b0),.pll_reset_i(2'b11),
        .restored_i(1'b0),.pll_lock_i(2'b0),.clk_ok_i(1'b0),.rst_done_i(2'b0),
        .fail_o(unconfigured),.ist_lbist_done_o(unsafe));
    initial #500000 begin
        $display("FAIL: simulation watchdog");
        $finish;
    end
    // 每轮先复位并清空统计计数。故障注入和评分记录按同一用例号关联。
    task init;
    begin
        por_ni=0; cfg_ok_i=1; iso_ok_i=1; trip_i=0; restored_i=0; clk_ok_i=0;
        ist_done_reset_ni=1; pll_guard_ok_i=0; pll_reset_i=3;
        test_ack_i=0; pll_lock_i=0; rst_done_i=0; xs=0; ys=0; xc=0; yc=0;
        cy=0; stall=0; prev=15; locks=0; pr=-1;
        repeat(2) @(negedge clk40_i);
        if({ist_lbist_done_o,run_o,rst_release_req_o,fail_o,pass_o,done_o,test_req_o}!==0 || !isolate_o)
            begin
                $display("FAIL: POR");
                $finish;
            end
        por_ni=1;
    end endtask
    task step;
    begin
        if(prev==state_o) stall=stall+1; else stall=0;
        prev=state_o;
        test_ack_i=test_req_o; restored_i=restore_req_o; clk_ok_i=clk_req_o;
        // Short protocol for unit tests. Separate integration bench models 3+6 and 2+64 stages.
        ist_done_reset_ni=!(state_o==5 && stall==0);
        pll_reset_i=(state_o==5 && stall<=2) ? 3 : 0;
        pll_guard_ok_i=(pll_reset_i==0);
        pll_lock_i=pll_guard_ok_i?3:0; rst_done_i=rst_release_req_o?3:0;
        // 覆盖握手、签名、时限、丢锁、中途硬复位和强制破坏控制状态。
        case(n)
           3: if(state_o==1) test_ack_i=2;
           4: if(state_o==2 && xs==7) test_ack_i=0;
           5: if(state_o==3) test_ack_i=1;
           6: if(state_o==4) restored_i=0;
           7: if(state_o==2 && xs==6) ist_done_reset_ni=0;
           8: if(state_o==5) pll_lock_i=1;
           9: if(state_o==5 && stall==5) pll_lock_i=2;
          10: if(state_o==6) clk_ok_i=0;
          11: if(state_o==7) rst_done_i=1;
          12: if(state_o==8) pll_lock_i=2;
          13: if(state_o==8) rst_done_i=1;
          14: if(state_o==2 && ys==5) iso_ok_i=0;
          15: if(state_o==5 && stall==3) trip_i=1;
          16: if(state_o==1) cfg_ok_i=0;
          17: if(state_o==0) restored_i=1;
          18: if(state_o==2 && xc==2) rst_done_i=1;
          19: if(state_o==8) clk_ok_i=0;
          20: if(state_o==4) restored_i=(stall==9);
          21: if(state_o==4) restored_i=(stall==8);
          22: if(state_o==5) begin pll_lock_i=(stall>=8)?3:0; end
          23: if(state_o==5) begin pll_lock_i=(stall>=7)?3:0; end
          24: if(state_o==2 && ys==45) trip_i=1;
          25: if(state_o==7) rst_done_i=(stall<3)?1:3;
          26: if(state_o==1) test_ack_i=0;
          27: if(state_o==2 && xs==1) force u.engine.phase=0;
          28: if(state_o==0) test_ack_i=3;
          29: if(state_o==8) restored_i=0;
          30: if(state_o==6) pll_lock_i=0;
          34: if(state_o==2 && xs==2) begin
              force u.engine.phase=3'd4;
              force u.engine.sig_o=32'h7fca3953;
          end
          35: if(state_o==2 && ys==45) force u.n_capture=7;
          36: if(state_o==2 && xs==45) force u.n_shift=44;
          31: if(state_o==2 && ys==20) begin
                init; n=32;
              end
        endcase
        if((^({state_o,test_req_o,shift_o,capture_o,pass_o,done_o,ist_lbist_done_o,run_o,fail_o}))===1'bx)
            begin
                $display("FAIL: unknown control");
                $finish;
            end
        if(shift_o==3 || capture_o==3 || (|shift_o && |capture_o)) begin
            $display("FAIL: overlap");
            $finish;
        end
        if((|shift_o || |capture_o) && (ist_lbist_done_o || !isolate_o || rst_release_req_o)) begin
            $display("FAIL: unsafe scan");
            $finish;
        end
        if(shift_o[0]) xs=xs+1;
        if(shift_o[1]) ys=ys+1;
        if(capture_o[0]) xc=xc+1;
        if(capture_o[1]) yc=yc+1;
        if(state_o==5 && restart_phase_o==4) locks=(pll_lock_i==3)?locks+1:0;
        if(state_o==5 && pr<0) pr=cy;
        @(posedge clk40_i);
        $fwrite(fd,"%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,",
            n,cy,state_o,test_req_o,test_ack_i,shift_o,capture_o,pattern_o,bit_o,restored_i,pll_lock_i,clk_ok_i,rst_done_i);
        @(negedge clk40_i);
        $fdisplay(fd,"%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%08h,%08h",
           state_o,done_o,pass_o,restore_req_o,ist_lbist_done_o,clk_req_o,rst_release_req_o,run_o,isolate_o,fail_o,cause_o,sig_x_o,sig_y_o);
        if(unconfigured!==1 || unsafe!==0) begin
            $display("FAIL: unconfigured open");
            $finish;
        end
        if(ist_lbist_done_o && (pass_o!==3 || done_o!==3 || xs!=45 || ys!=45 || xc!=8 || yc!=8 ||
            sig_x_o!==32'h7fca3953 || sig_y_o!==32'h7fca3953 || !restore_req_o)) begin
                $display("FAIL: early completion");
                $finish;
            end
        if(clk_req_o && !fail_o && locks<4) begin
            $display("FAIL: lock filter");
            $finish;
        end
        if(rst_release_req_o && (!clk_req_o || !clk_ok_i || pll_lock_i!=3 || !ist_lbist_done_o)) begin
            $display("FAIL: early reset");
            $finish;
        end
        if(run_o && (isolate_o || !rst_release_req_o || rst_done_i!=3 || fail_o)) begin
            $display("FAIL: early run");
            $finish;
        end
        cy=cy+1;
    end endtask
    // 逐拍运行到成功或失败，再比较首错、签名和复位许可。结束时撤销强制注入。
    task exercise(input integer id,code,fs);
    begin
        n=id; init;
        while(!fail_o && (!run_o || id==12 || id==13 || id==19 || id==29) && cy<260) step;
        if(id==33 && sig_y_o!==32'h7b0b24e6) begin
            $display("FAIL: paired error");
            $finish;
        end
        if(id==34) begin release u.engine.phase; release u.engine.sig_o; end
        if(id==35) release u.n_capture;
        if(id==36) release u.n_shift;
        if(id==27) release u.engine.phase;
        if(cause_o!==code || fail_o!==(code!=0) || run_o!==(code==0) ||
           (code!=0 && first_state_o!==fs)) begin
               $display("FAIL: L%02d cause=%0d stage=%0d cycles=%0d",id,cause_o,first_state_o,cy);
               $finish;
           end
        if(code!=0) begin
            if(fs<=4 && ist_lbist_done_o) begin
                $display("FAIL: pre-PLL failure");
                $finish;
            end
            if(id==1 && (done_o!==1 || pass_o!==0 || sig_x_o!==32'h7fca3952)) begin
                $display("FAIL: X");
                $finish;
            end
            if(id==2 && (done_o!==3 || pass_o!==1 || sig_y_o!==32'h7fca3952)) begin
                $display("FAIL: Y");
                $finish;
            end
            trip_i=1; repeat(3) @(negedge clk40_i);
            if(cause_o!==code || state_o!==9 || !isolate_o || rst_release_req_o || run_o || test_req_o!=0)
               begin
                   $display("FAIL: fault hold");
                   $finish;
               end
        end
        if(id==31 && n!=32) begin
            $display("FAIL: missing POR");
            $finish;
        end
        $display("PASS L%02d cycles=%0d cause=%0d first=%0d done=%b pass=%b sx=%08h sy=%08h",
                id,cy,cause_o,first_state_o,done_o,pass_o,sig_x_o,sig_y_o);
    end endtask
    initial begin
        fd=$fopen("edges.csv","w");
        if(!fd) begin
            $display("FAIL: cannot write csv");
            $finish;
        end
        $fdisplay(fd,"mode,cycle,state,req,ack,shift,capture,pattern,bit_idx,restored,locks,clk_ok,rst_done,state_after,done_after,pass_after,restore_req_after,ist_done_after,clk_req_after,release_after,run_after,isolate_after,fail_after,cause_after,sig_x_after,sig_y_after");
        $dumpfile("lbist.vcd"); $dumpvars(0,tb);
        exercise(0,0,0); exercise(1,6,2); exercise(2,7,2); exercise(3,4,1);
        exercise(4,4,2); exercise(5,5,3); exercise(6,5,4); exercise(7,8,2);
        exercise(8,5,5); exercise(9,0,0); exercise(10,5,6); exercise(11,5,7);
        exercise(12,9,8); exercise(13,11,8); exercise(14,3,2); exercise(15,1,5);
        exercise(16,2,1); exercise(17,3,0); exercise(18,11,2); exercise(19,10,8);
        exercise(20,5,4); exercise(21,0,0); exercise(22,5,5); exercise(23,0,0);
        exercise(24,1,2); exercise(25,0,0); exercise(26,5,1); exercise(27,5,2);
        exercise(28,4,0); exercise(29,3,8); exercise(30,9,6); exercise(31,0,0);
        exercise(33,7,2); exercise(34,12,2); exercise(35,12,2); exercise(36,12,2);
        $fclose(fd); $finish;
    end
endmodule
`default_nettype wire
