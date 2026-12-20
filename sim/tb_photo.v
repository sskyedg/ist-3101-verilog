// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/tb_photo.v
// 仅仿真。P 组 SYS_POR 联调。模拟双 PLL 先后锁定，注入二次复位、资格与回读异常。
// 40 MHz 计拍，下降沿读取稳定结果。联调反馈由测试台提供。
// ==========================================================================
// Verifies the proposed interface, not a production netlist.
`timescale 1ns/1ps
`default_nettype none
module tb_photo;
    reg clk=0, hard_n=1;
    always #12.5 clk=~clk;
    integer m,age;
    wire global_ate=(m==1);
    wire bad_bypass=(m==2);
    wire ist_done,eco,pulse_n,pd,guard_ok,z;
    wire [1:0] locks;
    wire [1:0] req,shift,cap,si,sx,sy,passed;
    wire restore,clk_req,rst_req,running,failure,iso;
    wire [3:0] cause,first;
    wire [2:0] phase;
    reg [1:0] ack,rst_done;
    reg restored,clk_ok;
    reg second;
    always @(posedge clk or negedge hard_n)
        if (!hard_n) second<=0;
        else if (ist_done && !pulse_n) second<=1;
    always @(posedge clk or posedge pd)
        if (pd) age<=0;
        else age<=age+1;
    // 允许首次 PLL 已锁定，也覆盖首轮不锁的场景。第二次重启后重新判断。
    wire enable_locks=(m!=12 || second);
    assign locks[0]=(m==3 && second) || (enable_locks && !pd && age>=6);
    assign locks[1]=enable_locks && !pd && age>=9 && !(m==4 && second);
    reg lose_z;
    wire z_monitor=(m==10 && second) || (z && !lose_z);
    sys_por_photo U_sys_por(
        .sys_clk_i(clk),.sys_clk_t(clk),.power_rst_n_valid(hard_n),
        .test_mode(global_ate || bad_bypass),.ist_mbist_done(ist_done),
        .cpu_pll_lock(locks[0]),.ddr_pll_lock(locks[1]),
        .rst_n(hard_n && !(m==5 && second)),
        .ist_mbist_done_dly_eco2(eco),.ist_done_reset(pulse_n),
        .pll_rst(pd),.pll_lked_tmp(guard_ok),.pll_lked_Z(z));
    mock_lane U_HKSR3101_single_pad_x(clk,shift[0],cap[0],si,sx);
    mock_lane U_HKSR3101_single_pad_y(clk,shift[1],cap[1],si,sy);
    ist_3101 #(.PATTERNS(128),.SCAN_MAX(1100),.SEED(32'h1aceb00c),
        .GOLD_VALID(1'b1),.GOLD_X(32'h2c3964e7),.GOLD_Y(32'h2c3964e7)) u_ist(
        .sys_clk_i(clk),.power_rst_n_valid(hard_n),.test_mode(global_ate),
        .pll_lked_Z(z_monitor),.ist_done_reset_n_mon(m==8 ? 1'b1 : pulse_n),
        .pll_pd_mon(pd),.pll_guard_mon(guard_ok),.pll_lock_mon(locks),
        .ist_mbist_done(ist_done),.cfg_ok_i(1'b1),.iso_ok_i(1'b1),.trip_i(1'b0),
        .test_ack_i(ack),.so_x_i(sx),.so_y_i(sy),.restored_i(restored),
        .clk_ok_i(clk_ok),.rst_done_i(rst_done),.isolate_o(iso),.test_req_o(req),
        .shift_o(shift),.capture_o(cap),.scan_in_o(si),.restore_req_o(restore),
        .clk_req_o(clk_req),.rst_release_req_o(rst_req),.run_o(running),.fail_o(failure),
        .cause_o(cause),.first_state_o(first),.restart_phase_o(phase),.pass_o(passed));
    always @(posedge clk or negedge hard_n)
        if(!hard_n) begin ack<=0; rst_done<=0; restored<=0; clk_ok<=0; end
        else begin
            ack<=req;
            if(restore && ack==0) restored<=1;
            clk_ok<=clk_req && (m!=7);
            rst_done <= m==6 ? {2{z}} : {rst_done[0],rst_req};
        end

    // 采样各次锁定、完成延迟、PD 和功能许可，并与预期状态及故障码比较。
    task automatic exercise(input integer mode, exp_code, exp_state, exp_phase);
        integer c,d,p,q,b,e,g,fz,sz,cr,rr,w,ns,seen_run;
        begin
            m=mode; lose_z=0; hard_n=0; repeat(16) @(negedge clk); hard_n=1;
            d=-1;p=-1;q=-1;b=-1;e=-1;g=-1;fz=-1;sz=-1;cr=-1;rr=-1;w=0;ns=0;seen_run=-1;
            for(c=1;c<5000;c=c+1) begin
                @(negedge clk);
                if((^{ist_done,req,running,failure,rst_req,clk_req,iso,pulse_n,pd,z,guard_ok})===1'bx)
                    begin
                        $display("FAIL: unknown control mode=%0d c=%0d",m,c);
                        $finish;
                    end
                if(!ist_done && z && fz<0) fz=c;
                if(!ist_done && (rst_req || clk_req || running || !iso)) begin
                    $display("FAIL: first lock release");
                    $finish;
                end
                if(ist_done && d<0) d=c;
                if(d>0 && (!ist_done || passed!=3 || !restored || req!=0)) begin
                    $display("FAIL: done not sticky");
                    $finish;
                end
                if(eco && q<0) q=c;
                if(!pulse_n) begin
                    if(p<0) p=c;
                    w=w+1;
                end
                if(d>0 && pd && b<0) b=c;
                if(b>0 && !pd && e<0) e=c;
                if(e>0 && guard_ok && g<0) g=c;
                if(g>0 && z && sz<0) sz=c;
                if(clk_req && cr<0) cr=c;
                if(clk_req && (sz<0 || mode==10)) begin
                    $display("FAIL: switch before fresh Z");
                    $finish;
                end
                if(rst_req && rr<0) rr=c;
                if(rst_req && (sz<0 || !z || !clk_ok || !clk_req || pd || !guard_ok))
                    begin
                        $display("FAIL: premature release");
                        $finish;
                    end
                if(running && (iso || !rst_req || rst_done!=3)) begin
                    $display("FAIL: unsafe run");
                    $finish;
                end
                if(failure && (!iso || running || rst_req)) begin
                    $display("FAIL: unsafe fail");
                    $finish;
                end
                if(running && seen_run<0) seen_run=c;
                if(mode==11 && seen_run>=0 && c-seen_run==4) lose_z=1;
                if(mode==1 && (req!=0 || ist_done || !iso || failure || clk_req)) begin
                    $display("FAIL: ATE conflict");
                    $finish;
                end
                if(mode==1 && c==1400) begin
                    if(fz<0) begin
                        $display("FAIL: no first lock in ATE");
                        $finish;
                    end
                    $display("PASS P01 ATE ownership, IST idle"); disable exercise;
                end
                if(mode==9 && c==1570) begin
                    hard_n=0; repeat(3) @(negedge clk);
                    if(req!=0 || running || ist_done || failure || !iso) begin
                        $display("FAIL: POR");
                        $finish;
                    end
                    hard_n=1; fz=-1;
                end
                if(failure || (seen_run>=0 && c-seen_run>=20)) begin
                    if((mode==12 ? fz>=0 : fz<0) || failure!==(exp_code!=0) || cause!==exp_code ||
                       (failure && (first!==exp_state || phase!==exp_phase)))
                        begin
                            $display("FAIL: mode=%0d c=%0d cause=%0d first=%0d phase=%0d",m,c,cause,first,phase);
                            $finish;
                        end
                    if(!failure && (q-d!=3 || p-d!=4 || w!=5 || b-p!=2 || e-b!=69 ||
                         g-e!=1001 || sz-g!=3 || cr<sz || rr<=cr || seen_run<=rr))
                        begin
                            $display("FAIL: timing d=%0d eco=%0d pulse=%0d pd=%0d release=%0d guard=%0d z=%0d",d,q,p,b,e,g,sz);
                            $finish;
                        end
                    if(mode==2 && (w!=5 || b!=-1)) begin
                        $display("FAIL: bypass injection");
                        $finish;
                    end
                    if(mode==6 && d!=-1) begin
                        $display("FAIL: early rst_done not detected");
                        $finish;
                    end
                    $display("PASS P%02d first_Z=%0d done=%0d eco=%0d pulse=%0d width=%0d pd_on=%0d pd_off=%0d guard=%0d second_Z=%0d clk_req=%0d rst_req=%0d run=%0d cause=%0d phase=%0d",m,fz,d,q,p,w,b,e,g,sz,cr,rr,seen_run,cause,phase);
                    disable exercise;
                end
            end
            begin
                $display("FAIL: watchdog");
                $finish;
            end
        end
    endtask
    initial begin
        $dumpfile("photo.vcd"); $dumpvars(0,tb_photo);
        #1; exercise(0,0,0,4); $dumpoff;
        exercise(1,0,0,0); // ATE ownership
        exercise(2,5,5,2); // wrong SYS_POR test mode
        exercise(3,5,5,2); // CPU lock stuck high
        exercise(4,5,5,4); // DDR fails second lock
        exercise(5,5,5,4); // system reset veto before clock request
        exercise(6,11,2,0); // early lane release using first Z
        exercise(7,5,6,4); // no clock switching acknowledgement
        exercise(8,5,5,0); // missing pulse feedback
        exercise(9,0,0,4); // hard POR during scan
        exercise(10,5,5,4); // Z stuck high at the monitor
        exercise(11,9,8,4); // system qualification lost in RUN
        exercise(12,0,0,4); // no first lock, normal second startup
        $finish;
    end
endmodule
`default_nettype wire
