// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/inc/lock_cases.v
// 测试激励片段。K 组锁步对照。比较完成与错误同时出现时原策略和可选严格策略的差异。
// 检查 389 与 390 边界，区分本地超时、对端完成和 APB 错误位。
// ==========================================================================
`ifdef IST_INCLUDE_LOCK_CASES
// Included only inside tb_lock.k.lock_cases. SYS edge count starts at POR release.
wire tap_x, old_n, old_done, blocked_n, blocked_done;
lane_photo original(sys_clk_i,pll_lked_Z,ist_mbist_done,ls[0],,,tap_x,,);
legacy_reset_photo old(sys_clk_i,power_rst_n_valid,tap_x,ist_mbist_done,old_n,old_done);
// Counterfactual: with X held by the new interlock, could this legacy
// reset ever bring up an IST that must first generate its own completion?
legacy_reset_photo loop_probe(sys_clk_i,power_rst_n_valid,old_ist_n[0],1'b0,
                              blocked_n,blocked_done);
// Passive debug probe. Two independent APB readers modeled in parallel.
// Example 50 MHz APB, reset derived from both bus releases for this test only.
reg apb_clk=0;
always #10 apb_clk=~apb_clk;
wire apb_n;
tri_photo apb_start(apb_clk,&bus_n,1'b1,apb_n);
reg access;
always @(negedge apb_clk or negedge apb_n)
    if(!apb_n) access<=0;
    else access<=~access;
wire [31:0] c8_x,c8_y;
// K12 injects a local SRAM error independently of both done and timeout.
wire [14:0] y_errors=(kcase==12 && ls_raw[1]) ? 15'h0400 : 15'h0;
apb_photo probe(apb_clk,apb_n,apb_n,access,1'b0,32'h2014_00c8,
                {2{inside_en}},2'b10,ls_raw,err_axi,15'b0,y_errors,
                32'b0,32'b0,c8_x,c8_y);
// 检查原计数、超时侧别和双侧读数，比较默认与严格联锁。
task automatic check_boot(input integer id, expected_err, expected_code, wx, wy, bits_ok);
    integer c,old_at,d,err_at,cp,cr,r,f,low,bus,retire;
    begin
        kcase=id; m=0; power_rst_n_valid=0;
        repeat(16) @(negedge sys_clk_i);
        power_rst_n_valid=1; old_at=-1;d=-1;err_at=-1;cp=-1;cr=-1;r=-1;f=-1;
        low=0;bus=-1;retire=-1;
        for(c=1;c<=4000;c=c+1) begin
            @(negedge sys_clk_i);
            if((^{old_n,blocked_n,ist_mbist_done,ist_done_reset_n_mon,ist_fail_o,
                  ist_run_o,err_axi,ls_raw,ls,clean_sys,timeout_sys,cpu_n,core_n})===1'bx)
                begin
                    $display("FAIL: K%02d unknown c=%0d",id,c);
                    $finish;
                end
            if(old_n && old_at<0) old_at=c;
            if(old_at>=0 && !old_n) begin
                $display("FAIL: legacy hold lost");
                $finish;
            end
            if(ist_mbist_done && d<0) d=c;
            if(!ist_done_reset_n_mon) low=low+1;
            if(!ist_rst_release_req_o && ((bus<0 && blocked_n) || |bus_n || |cpu_n || |core_n))
                begin
                    $display("FAIL: premature release c=%0d",c);
                    $finish;
                end
            if(bus_n==3 && bus<0) bus=c;
            if(|err_axi && err_at<0) err_at=c;
            if(|cpu_n && cp<0) cp=c;
            if(|core_n && cr<0) cr=c;
            if(ist_run_o && r<0) r=c;
            if(ist_fail_o && f<0) f=c;
            if(strict && (|cpu_n || |core_n || ist_run_o) && clean_sys!=3)
                begin
                    $display("FAIL: strict launch without two clean results");
                    $finish;
                end
            if(ist_run_o && (core_n!=3 || ls!=3 || bus<0)) begin
                $display("FAIL: RUN order");
                $finish;
            end
            if(expected_code!=0 && (cp>=0 || cr>=0 || r>=0 || !ist_isolate_o))
                begin
                    $display("FAIL: K%02d leaked functional release",id);
                    $finish;
                end
            if((r>=0 || f>=0) && retire<0) retire=c+12;
            if(c==retire) begin
                if(old_at!=1139 || d!=2083 || low!=5 || bus!=3237 || !old_done ||
                   !ist_mbist_done || ist_pass_o!=3)
                    begin
                        $display("FAIL: K%02d boot old=%0d d=%0d low=%0d bus=%0d",id,old_at,d,low,bus);
                        $finish;
                    end
                if(timeout_sys!==expected_err || at_done[0]!==wx || at_done[1]!==wy ||
                   all_at_done!==bits_ok || ((err_at>=0)!=(expected_err!=0)))
                    begin
                        $display("FAIL: K%02d sample err=%b wind=%0d,%0d bits=%b",id,timeout_sys,
                           at_done[0],at_done[1],all_at_done);
                        $finish;
                    end
                if(ist_cause_o!==expected_code ||
                   (expected_code==0 && (f>=0 || !ist_run_o || cp<=bus || cr<=cp || r<=cr ||
                                        (expected_err!=0 && err_at>=cp))) ||
                   (expected_code!=0 && (!ist_fail_o || ist_first_state_o!=7 || ist_rst_release_req_o)))
                    begin
                        $display("FAIL: K%02d unexpected code=%0d state=%0d",id,ist_cause_o,ist_first_state_o);
                        $finish;
                    end
                if(expected_code==0) begin
                    if(c8_x!==(1 | ((expected_err & 1)<<1)) ||
                       c8_y!==(1 | (expected_err & 2) | (id==12 ? 32'h20 : 0)))
                        begin
                            $display("FAIL: C8 K%02d x=%h y=%h",id,c8_x,c8_y);
                            $finish;
                        end
                    $display("APB K%02d RUN x=%08h y=%08h",id,c8_x,c8_y);
                end else if(apb_n!==0 || c8_x!==0 || c8_y!==0)
                    begin
                        $display("FAIL: APB reset model K%02d",id);
                        $finish;
                    end
                $display("PASS K%02d strict=%b inside=%b old=%0d done=%0d bus=%0d windXY=%0d,%0d allYX=%b timeoutYX=%b errAt=%0d cpu=%0d core=%0d run=%0d fail=%0d cause=%0d",id,strict,inside_en,old_at,d,bus,at_done[0],at_done[1],all_at_done,timeout_sys,err_at,cp,cr,r,f,ist_cause_o);
                disable check_boot;
            end
        end
        begin
            $display("FAIL: K%02d watchdog",id);
            $finish;
        end
    end
endtask
// Unit probe: independently hold each of the 15 inputs low, then arrange
// for the synchronized enable to fall just as the old count reaches 390.
reg u_rst_n=0,u_start=0;
reg [14:0] u_bits=0;
wire u_en,u_done,u_err;
wire [15:0] u_window;
wire u_clc,u_back,u_sel;
lockstep_photo unit_path(axi_clk,u_rst_n,u_start,axi_clk,u_rst_n,u_rst_n,
                         u_done,1'b0,1'b0,u_clc,u_en,u_back,u_sel,u_window);
lockstep_result_photo unit_result(axi_clk,u_rst_n,u_bits,u_window,u_done,u_err);
// 逐一拉低 15 路完成输入，确认每一路都参与完成判定。
task automatic check_inputs;
    integer j;
    begin
        @(negedge axi_clk); u_rst_n=1; u_start=1;
        for(j=0;j<15;j=j+1) begin
            u_bits=15'h7fff ^ (15'b1 << j);
            @(negedge axi_clk);
            if({u_done,u_err}!==2'b00) begin
                $display("FAIL: bit %0d ignored",j);
                $finish;
            end
        end
        repeat(375) @(negedge axi_clk);
        if(u_window!==381) begin
            $display("FAIL: window setup");
            $finish;
        end
        u_start=0;
        repeat(9) @(negedge axi_clk);
        if(u_window!==390 || u_en!==0 || {u_done,u_err}!==2'b00)
            begin
                $display("FAIL: expiry setup");
                $finish;
            end
        @(negedge axi_clk);
        if(u_window!==0 || {u_done,u_err}!==2'b11) begin
            $display("FAIL: lost expiry");
            $finish;
        end
        repeat(3) @(negedge axi_clk);
        if({u_done,u_err}!==2'b11) begin
            $display("FAIL: lost sticky result");
            $finish;
        end
        u_rst_n=0; #1;
        if({u_done,u_err}!==2'b00) begin
            $display("FAIL: AXI reset");
            $finish;
        end
        $display("PASS K11 each of 15 inputs required, enable falling at old 390, sticky timeout and clear");
    end
endtask
initial begin
    #4;
    $dumpfile("lock.vcd"); $dumpvars(0,tb_lock);
    // id, timeout mask YX, cause, old X/Y counter, all-done mask YX
    check_boot(0,2,0,16,390,1); // photo behavior, Y SRAM low
    $dumpoff;
    check_boot(1,0,0,16,16,3);
    check_boot(2,0,0,16,389,3);
    check_boot(3,2,0,16,390,3);
    $dumpon;
    check_boot(4,2,1,16,390,1); // strict, same stimulus as K00
    $dumpoff;
    check_boot(5,0,0,16,389,3);
    check_boot(6,2,1,16,390,3);
    check_boot(7,1,1,390,16,2);
    check_boot(8,2,1,16,390,1); // local-only original selector
    check_boot(9,3,1,390,390,0);
    check_boot(10,0,5,16,0,3); // Y asserted done before enable
    check_inputs;
    $dumpon;
    check_boot(12,0,0,16,16,3); // IP error without timeout
    $finish;
end
`endif
