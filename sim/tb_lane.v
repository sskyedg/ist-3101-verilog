// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/tb_lane.v
// 仅仿真。S 组两侧启动测试。比较直接使用首次锁定和等待新许可的两条复位路径。
// tb_short 把复位上限压缩至 64 拍，预期检测到超时。应分别选择两个顶层运行。
// ==========================================================================
`timescale 1ns/1ps
`default_nettype none
module tb_short;
    tb_lane #(.RESET_LIMIT(64)) u_short();
endmodule
module tb_lane #(parameter integer RESET_LIMIT=256);
    reg clk=0,por=1,drop_z=0,late_ok=0;
    always #12.5 clk=~clk;
    integer m,age;
    wire done,eco,pulse_n,pd,guard_ok,z,restore,clk_req,rst_req,running,failure,iso;
    wire [1:0] req,shift,cap,si,sx,sy,passed,sel,sh,ca,six,siy,sxo,syo;
    wire [1:0] local_n,mod_n,bus_n,ist_n,cpu_n,core_n;
    // Independent isolation contract model, not an implementation of a clamp cell.
    wire effective_iso=iso || !(&local_n);
    wire [3:0] cause,first;
    wire proto;
    reg [1:0] ack,ret1,ret2;
    reg restored,clk_ok;
    wire ate=(m==7);
    // pad_bist L929-934, conventional MUX semantics. S03 deliberately misroutes it.
    wire inter=ate ? 1'b1 : ~eco;
    wire mode_at_ist=(m==3) ? inter : ate;
    wire [1:0] ls={m!=1 && (m!=6 || late_ok),1'b1};
    always @(posedge clk or posedge pd)
        if(pd) age<=0; else age<=age+1;
    wire [1:0] locks={!pd && age>=9,!pd && age>=6};
    sys_por_photo U_sys_por(.sys_clk_i(clk),.sys_clk_t(clk),.power_rst_n_valid(por),
        .test_mode(ate),.ist_mbist_done(done),.cpu_pll_lock(locks[0]),.ddr_pll_lock(locks[1]),
        .rst_n(por && !drop_z),.ist_mbist_done_dly_eco2(eco),.ist_done_reset(pulse_n),
        .pll_rst(pd),.pll_lked_tmp(guard_ok),.pll_lked_Z(z));
    ist_3101 #(.PATTERNS(128),.SCAN_MAX(1100),.RESET_MAX(RESET_LIMIT),.SEED(32'h1aceb00c),
        .GOLD_VALID(1'b1),.GOLD_X(32'h2c3964e7),.GOLD_Y(32'h2c3964e7)) u_ist(
        .sys_clk_i(clk),.power_rst_n_valid(por),.test_mode(mode_at_ist),
        .pll_lked_Z(z),.ist_done_reset_n_mon(pulse_n),.pll_pd_mon(pd),
        .pll_guard_mon(guard_ok),.pll_lock_mon(locks),.ist_mbist_done(done),
        .cfg_ok_i(1'b1),.iso_ok_i(1'b1),.trip_i(proto),.test_ack_i(ack),
        .so_x_i(sxo),.so_y_i(syo),.restored_i(restored),.clk_ok_i(clk_ok),
        .rst_done_i(ret2),.isolate_o(iso),.test_req_o(req),.shift_o(shift),.capture_o(cap),
        .scan_in_o(si),.restore_req_o(restore),.clk_req_o(clk_req),.rst_release_req_o(rst_req),
        .run_o(running),.fail_o(failure),.cause_o(cause),.first_state_o(first),.pass_o(passed));
    ist_scan_bridge bridge(.ate_i(mode_at_ist),.req_i(req),.ack_i(ack),.shift_i(shift),
        .capture_i(cap),.si_i(si),.so_x_i(m==2 ? 2'b00 : sx),.so_y_i(sy),
        .select_o(sel),.shift_cmd_o(sh),.capture_cmd_o(ca),.si_x_o(six),.si_y_o(siy),
        .so_x_o(sxo),.so_y_o(syo),.protocol_error_o(proto));
    mock_lane x(clk,sh[0],ca[0],six,sx);
    mock_lane y(clk,sh[1],ca[1],siy,sy);
    genvar i;
    generate
    for(i=0;i<2;i=i+1) begin: lanes
        ist_lane_start permit(.lane_sys_clk(clk),.power_rst_n_valid(por),.pll_lked_Z(z),
            .rst_release_req_i(rst_req),.func_start_n_o(local_n[i]));
        lane_photo lane(clk,local_n[i],done,ls[i],mod_n[i],bus_n[i],ist_n[i],cpu_n[i],core_n[i]);
    end
    endgenerate
    // Reference only. No local interlock on the original raw Z.
    wire old_mod,old_bus,old_ist,old_cpu,old_core;
    lane_photo original(clk,z,done,1'b1,old_mod,old_bus,old_ist,old_cpu,old_core);
    always @(posedge clk or negedge por)
        if(!por) begin ack<=0; ret1<=0; ret2<=0; restored<=0; clk_ok<=0; end
        else begin
            ack<=sel;
            if(restore && ack==0 && local_n==0) restored<=1;
            clk_ok<=clk_req;
            // core_n is only a simulation proxy. S04 injects a premature acknowledgement.
            ret1<=m==4 ? {2{old_mod}} : core_n;
            ret2<=ret1;
        end
    // Standalone walk of nine example wires. No claim of nine physical chains.
    reg [1:0] r,a,h,k;
    reg ext;
    reg [8:0] bits;
    wire [1:0] os,oh,ok;
    wire [8:0] ix,iy,ox,oy;
    wire bad;
    ist_scan_bridge #(.CHAINS(9)) check9(ext,r,a,h,k,bits,bits,~bits,os,oh,ok,ix,iy,ox,oy,bad);
    // 独立逐位检查双侧桥的链头隔离和冲突检测。九位测试宽度不代表实际链数。
    task automatic check_bridge;
        integer j;
        begin
            ext=0;
            for(j=0;j<9;j=j+1) begin
                bits=9'b1<<j; r=1;a=1;h=1;k=0; #1;
                if({os,oh,ok,ix,iy,ox,oy,bad} !== {2'b01,2'b01,2'b0,bits,9'd0,bits,~bits,1'b0}) begin
                    $display("FAIL: X wires");
                    $finish;
                end
                r=2;a=2;h=0;k=2; #1;
                if({os,oh,ok,ix,iy,bad} !== {2'b10,2'b0,2'b10,9'd0,bits,1'b0}) begin
                    $display("FAIL: Y wires");
                    $finish;
                end
            end
            ext=1; #1; if({os,oh,ok,ix,iy,bad}!==25'd1) begin
                $display("FAIL: ATE conflict");
                $finish;
            end
            ext=0;h=2; #1; if({oh,ok,bad}!==5'd1) begin
                $display("FAIL: two commands");
                $finish;
            end
            h=0;a=1; #1; if({oh,ok,bad}!==5'd1) begin
                $display("FAIL: wrong ack");
                $finish;
            end
            r=3; #1; if({os,oh,ok,bad}!==7'd1) begin
                $display("FAIL: two requests");
                $finish;
            end
            $display("PASS S08 9-bit walk and command conflicts");
        end
    endtask
    // 分别记录原路径和受控路径的释放时刻，检查双侧功能域是否过早启动。
    task automatic exercise(input integer mode, code, state);
        integer c,fz,om,ob,oi,d,p,base,rm,rb,ri,rc,rx,ry,run_at;
        begin
            m=mode; drop_z=0; late_ok=0; por=0;
            repeat(16) @(negedge clk); por=1;
            fz=-1;om=-1;ob=-1;oi=-1;d=-1;p=-1;base=-1;
            rm=-1;rb=-1;ri=-1;rc=-1;rx=-1;ry=-1;run_at=-1;
            for(c=1;c<4200;c=c+1) begin
                @(negedge clk);
                if((^{z,done,proto,local_n,mod_n,bus_n,ist_n,cpu_n,core_n,rst_req,running,failure,iso})===1'bx)
                    begin
                        $display("FAIL: unknown mode=%0d c=%0d",m,c);
                        $finish;
                    end
                if(z && fz<0) fz=c;
                if(old_mod && om<0) om=c;
                if(old_bus && ob<0) ob=c;
                if(old_ist && oi<0) oi=c;
                if(done && d<0) d=c;
                if(rst_req && p<0) p=c;
                if(local_n==3 && base<0) base=c;
                if(mod_n==3 && rm<0) rm=c;
                if(bus_n==3 && rb<0) rb=c;
                if(ist_n==3 && ri<0) ri=c;
                if(cpu_n[0] && rc<0) rc=c;
                if(core_n[0] && rx<0) rx=c;
                if(core_n[1] && ry<0) ry=c;
                if(running && run_at<0) run_at=c;
                if(mode==6 && base>0 && c==base+120) late_ok=1;
                if((!rst_req || !z) && |{local_n,mod_n,bus_n,ist_n,cpu_n,core_n})
                    begin
                        $display("FAIL: local reset bypass");
                        $finish;
                    end
                if(running && (iso || !rst_req)) begin
                    $display("FAIL: inconsistent run status");
                    $finish;
                end
                if(!effective_iso && (!running || ret2!=3 || !z || core_n!=3))
                    begin
                        $display("FAIL: unsafe physical release");
                        $finish;
                    end
                if(drop_z && (!effective_iso || (c>run_at+9 && !failure)))
                    begin
                        $display("FAIL: lost Z protection");
                        $finish;
                    end
                if(mode==5 && run_at>0 && c==run_at+6) begin
                    drop_z=1; #1;
                    if(!effective_iso || |{z,local_n,mod_n,bus_n,ist_n,cpu_n,core_n}) begin
                        $display("FAIL: async clear");
                        $finish;
                    end
                end
                if(mode==3 || mode==7) begin
                    if(!mode_at_ist || failure || done || |req || running || !iso) begin
                        $display("FAIL: mode");
                        $finish;
                    end
                    if(c==3500) begin
                        $display("PASS S%02d no launch through 3500 ticks ate=%b inter=%b",m,ate,inter);
                        disable exercise;
                    end
                end
                if(failure || (run_at>0 && c-run_at>16)) begin
                    if(failure!==(code!=0) || cause!==code || (failure && first!==state))
                        begin
                            $display("FAIL: unexpected S%02d c=%0d first=%0d cause=%0d",m,c,first,cause);
                            $finish;
                        end
                    if(failure && (!iso || running || rst_req)) begin
                        $display("FAIL: fail not closed");
                        $finish;
                    end
                    if((mode==2 || mode==4) && (d!=-1 || p!=-1)) begin
                        $display("FAIL: late failure");
                        $finish;
                    end
                    if(mode==1 && (ry!=-1 || rx<0 || run_at!=-1)) begin
                        $display("FAIL: missing Y lockstep");
                        $finish;
                    end
                    if(mode==9 && (rm<0 || rx!=-1 || run_at!=-1)) begin
                        $display("FAIL: old budget");
                        $finish;
                    end
                    if(mode==5 && c!=run_at+9) begin
                        $display("FAIL: Z reporting latency");
                        $finish;
                    end
                    if(!failure || mode==5) begin
                        if(fz<0 || om!=fz+32 || ob!=fz+64 || oi!=fz+70 || d<=oi ||
                           p<=d || base!=p+3 || rm!=base+32 || rb!=base+64 ||
                           ri!=base+70 || rc!=base+86 || rx!=base+102 ||
                           (mode==6 ? ry<=base+120 : ry!=rx) || run_at<=ry)
                            begin
                                $display("FAIL: startup timing");
                                $finish;
                            end
                    end
                    $display("PASS S%02d first_Z=%0d old_mod=%0d old_bus=%0d old_ist=%0d done=%0d req=%0d local=%0d mod=%0d bus=%0d ist=%0d cpuX=%0d coreX=%0d coreY=%0d run=%0d cause=%0d",m,fz,om,ob,oi,d,p,base,rm,rb,ri,rc,rx,ry,run_at,cause);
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
        #1;
        if(RESET_LIMIT==64) exercise(9,5,7);
        else begin
            $dumpfile("lane.vcd"); $dumpvars(0,tb_lane);
            exercise(0,0,0); $dumpoff;
            exercise(1,5,7);
            exercise(2,6,2);
            exercise(3,0,0);
            exercise(4,11,2);
            exercise(5,9,8);
            exercise(6,0,0);
            exercise(7,0,0);
            check_bridge;
        end
        $finish;
    end
endmodule
`default_nettype wire
