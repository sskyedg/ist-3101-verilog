// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/tb_restart.v
// 仅仿真。R 组重启协议测试。对低脉冲、PD、两侧锁定与保护窗口分别注入异常。
// 行为模型使用缩短和正常两种等待过程。核对故障阶段、许可顺序和重启次数。
// ==========================================================================
// Simulation-only normal-mode contract for the 3101 SYS_POR drawing.
// No technology cells, analog timing, scan clock generation or ATE mode.
`timescale 1ns/1ps
`default_nettype none
module por_model(
    input wire clk, hard_n, ist_done, running,
    input wire [7:0] mode,
    output wire ist_done_reset,
    output wire [1:0] pll_reset, pll_lock,
    output wire guard_ok
);
    reg [2:0] sync_done;
    reg [5:0] taps;
    reg [65:0] release_pipe;
    integer elapsed, since_done;
    reg second;
    always @(posedge clk or negedge hard_n) begin
        if(!hard_n) begin sync_done<=0; taps<=0; since_done<=0; end
        else begin
            sync_done<={sync_done[1:0],ist_done};
            taps<={taps[4:0],sync_done[2]};
            if(ist_done) since_done<=since_done+1;
        end
    end
    // 用移位抽头构造五拍低脉冲，并按模式注入缺失、卡住或额外脉冲。
    wire pulse = taps[0] && !taps[5];
    assign ist_done_reset = !( (pulse && mode!=2) ||
        (mode==3 && since_done>=5) || (mode==4 && since_done==18) );
    wire reset_n = hard_n && (ist_done_reset || mode==5);
    // Simplified 2 + 64 release path. Reset asserts independently of IST POR.
    always @(posedge clk or negedge reset_n)
        if(!reset_n) release_pipe<=0;
        else release_pipe<={release_pipe[64:0],1'b1};
    wire active = !release_pipe[65];
    always @(posedge clk or negedge hard_n)
        if(!hard_n) begin second<=0; elapsed<=0; end
        else begin
            if(!ist_done_reset) second<=1;
            if(active) elapsed<=0; else elapsed<=elapsed+1;
        end
    wire cpu = !active && elapsed>=6 && (second || mode!=13);
    wire ddr = !active && elapsed>=9 && (second || mode!=13);
    assign pll_reset = {mode==6 && second ? 1'b0 : active, active};
    // Model synchronized raw locks separately from the SYS_POR guard.
    assign pll_lock[0] = (mode==7 && second) || (cpu && !(mode==11 && running));
    assign pll_lock[1] = ddr && !(mode==8 && second) &&
                        !(mode==12 && second && elapsed==11);
    assign guard_ok = (mode==9 && second) ||
        (!active && elapsed >= ((mode==0 || mode==13) ? 1000 : 4) &&
         !(mode==10 && second));
endmodule

module tb_restart;
    reg clk=0, hard_n=1;
    always #12.5 clk=~clk;
    reg [7:0] mode;
    wire [1:0] req,shift,capture,si,sx,sy,done,pass,pll_reset,locks;
    wire [2:0] phase;
    wire [3:0] state,cause,first;
    wire restore,ist_done,ist_done_reset,clk_req,rst_req,running,failed,guard_ok,iso;
    reg [1:0] ack,rst_done;
    reg restored,clk_ok;
    mock_lane u_lane_x(clk,shift[0],capture[0],si,sx);
    mock_lane u_lane_y(clk,shift[1],capture[1],si,sy);
    por_model u_sys_por(clk,hard_n,ist_done,running,mode,ist_done_reset,pll_reset,locks,guard_ok);
    ist_lbist_top #(.PATTERNS(8),.SEED(32'h1aceb00c),.GOLD_VALID(1'b1),
        .GOLD_X(32'h7fca3953),.GOLD_Y(32'h7fca3953)) u_ist(
        .clk40_i(clk),.por_ni(hard_n),.cfg_ok_i(1'b1),.iso_ok_i(1'b1),.trip_i(1'b0),
        .test_ack_i(ack),.so_x_i(sx),.so_y_i(sy),.restored_i(restored),
        .ist_done_reset_ni(ist_done_reset),.pll_reset_i(pll_reset),.pll_lock_i(locks),
        .pll_guard_ok_i(guard_ok),.clk_ok_i(clk_ok),.rst_done_i(rst_done),
        .isolate_o(iso),.test_req_o(req),.shift_o(shift),.capture_o(capture),.scan_in_o(si),
        .restore_req_o(restore),.ist_lbist_done_o(ist_done),.clk_req_o(clk_req),
        .rst_release_req_o(rst_req),.run_o(running),.fail_o(failed),
        .restart_phase_o(phase),.state_o(state),.first_state_o(first),.cause_o(cause),
        .done_o(done),.pass_o(pass));
    always @(posedge clk or negedge hard_n)
        if(!hard_n) begin ack<=0; rst_done<=0; restored<=0; clk_ok<=0; end
        else begin
            ack<=req;
            if(restore && ack==0) restored<=1;
            clk_ok<=clk_req;
            rst_done<={rst_done[0],rst_req};
        end
    integer c, d, p, width, pulses, clears, valid, prev_valid, first_run, release_at;
    integer clk_at, rst_at, prelock, interrupted, done_edges;
    reg prev_n, prev_done;
    // 复位后按预期故障码和重启阶段比较。超出拍数上限视为仿真异常。
    task automatic check_case(input integer id, expected, expected_phase);
        begin
            mode=id; hard_n=0; repeat(4) @(negedge clk); hard_n=1;
            d=-1; p=-1; pulses=0; width=0; clears=0; valid=0; first_run=-1;
            release_at=-1; clk_at=-1; rst_at=-1; prelock=0; prev_n=1;
            prev_done=0; done_edges=0; interrupted=0;
            for(c=1;c<2300;c=c+1) begin
                @(negedge clk);
                if((^{ist_done,ist_done_reset,pll_reset,guard_ok,locks,clk_req,rst_req,
                      running,failed,iso,phase,state,cause,pass,done})===1'bx)
                    begin
                        $display("FAIL: unknown mode=%0d cycle=%0d",id,c);
                        $finish;
                    end
                if(!ist_done && locks==3) prelock=1;
                if(ist_done && !prev_done) begin done_edges=done_edges+1; d=c; end
                if(prev_done && !ist_done) begin
                    $display("FAIL: completion not held");
                    $finish;
                end
                if(ist_done && (pass!=3 || done!=3 || !restored || ack!=0 || req!=0))
                    begin
                        $display("FAIL: premature completion");
                        $finish;
                    end
                if(prev_n && !ist_done_reset) begin
                    if(!ist_done) begin
                        $display("FAIL: pulse before done");
                        $finish;
                    end
                    pulses=pulses+1;
                    if(p<0) p=c;
                end
                if(!ist_done_reset) width=width+1;
                if(p>0 && ist_done_reset && pll_reset==3 && locks==0 && !guard_ok) clears=1;
                if(clears && pll_reset==0 && release_at<0) release_at=c;
                prev_valid=valid;
                if(release_at>=0 && locks==3 && guard_ok && pll_reset==0) valid=valid+1;
                else valid=0;
                if(id==12 && prev_valid>0 && valid==0) interrupted=1;
                if(clk_req && clk_at<0) begin
                    if(prev_valid<4 || pulses!=1 || !clears || !ist_done_reset)
                        begin
                            $display("FAIL: old lock or premature clock mode=%0d",id);
                            $finish;
                        end
                    clk_at=c;
                end
                if(rst_req && rst_at<0) begin
                    if(!clk_ok || clk_at<0 || clk_at>=c || locks!=3) begin
                        $display("FAIL: early reset");
                        $finish;
                    end
                    rst_at=c;
                end
                if(running && (iso || rst_done!=3 || !rst_req)) begin
                    $display("FAIL: bad RUN");
                    $finish;
                end
                if(running && first_run<0) first_run=c;
                if(failed && (!iso || rst_req || running)) begin
                    $display("FAIL: fail containment");
                    $finish;
                end
                if(id==14 && !interrupted && !ist_done_reset) begin
                    interrupted=1; hard_n=0; repeat(3) @(negedge clk);
                    if(ist_done || !ist_done_reset || running || failed || rst_req || !iso)
                        begin
                            $display("FAIL: POR while in pulse");
                            $finish;
                        end
                    hard_n=1; d=-1; p=-1; pulses=0; width=0; done_edges=0; prelock=0;
                end
                prev_n=ist_done_reset; prev_done=ist_done;
                if(failed || (first_run>=0 && c>=first_run+20)) begin
                    if(failed!==(expected!=0) || cause!==expected || done_edges!=1)
                        begin
                            $display("FAIL: mode=%0d cause=%0d phase=%0d",id,cause,phase);
                            $finish;
                        end
                    if(expected!=0 && (phase!=expected_phase || first!=(id==11 ? 8 : 5)))
                        begin
                            $display("FAIL: wrong failure location");
                            $finish;
                        end
                    if(expected==0 && (!running || pulses!=1 || width!=5 || p-d!=4 ||
                         release_at-p!=71 || (id==13 ? prelock!=0 : prelock!=1)))
                        begin
                            $display("FAIL: mode=%0d invalid timing",id);
                            $finish;
                        end
                    if(expected!=0 && id!=11 && (clk_at!=-1 || rst_at!=-1 || first_run!=-1))
                        begin
                            $display("FAIL: premature release mode=%0d",id);
                            $finish;
                        end
                    if((id==12 || id==14) && !interrupted) begin
                        $display("FAIL: missing event");
                        $finish;
                    end
                    $display("PASS R%02d done=%0d pulse=%0d width=%0d count=%0d clear=%0d released=%0d clk=%0d rst=%0d run=%0d cause=%0d phase=%0d",id,d,p,width,pulses,clears,release_at,clk_at,rst_at,first_run,cause,phase);
                    disable check_case;
                end
            end
            begin
                $display("FAIL: watchdog mode=%0d",id);
                $finish;
            end
        end
    endtask
    initial begin
        $dumpfile("restart.vcd"); $dumpvars(0,tb_restart);
        #1;
        check_case(0,0,4); // normal 25 us guard
        $dumpoff;
        check_case(1,0,4); // fast, both locked before completion
        check_case(2,5,0); // missing pulse
        check_case(3,5,1); // stuck low
        check_case(4,8,3); // duplicate pulse
        check_case(5,5,2); // pulse does not reach PLLs
        check_case(6,5,2); // missing DDR reset feedback
        check_case(7,5,2); // stale CPU lock
        check_case(8,5,4); // missing DDR lock
        check_case(9,5,2); // stale guard
        check_case(10,5,4); // guard never returns
        check_case(11,9,4); // loss after RUN
        check_case(12,0,4); // lock interruption before qualification
        check_case(13,0,4); // neither PLL locked on first launch
        check_case(14,0,4); // hard reset in pulse and fresh boot
        $finish;
    end
endmodule
`default_nettype wire
