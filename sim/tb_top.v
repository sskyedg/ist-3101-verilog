// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/tb_top.v
// 仅仿真。T、K、B、D、C 组共用启动环境。按仿真顶层选择一种激励，避免反馈线重复驱动。
// SYS 周期 25 ns。AXI 周期 6.25 ns 仅供示例。外测脚与动态模式使用不同信号。
// ==========================================================================
`timescale 1ns/1ps
`default_nettype none
module tb_fast_top;
    tb_top #(.FAST(1)) one_pattern();
endmodule
module tb_lock;
    tb_top #(.PHOTO(1)) k();
endmodule
module tb_status;
    tb_top #(.STATUS(1)) boot();
endmodule
module tb_cpu;
    tb_top #(.CPU(1)) boot();
endmodule
module tb_leaf;
    tb_top #(.LEAF(1)) boot();
endmodule
module tb_top #(parameter integer FAST=0, PHOTO=0, STATUS=0, CPU=0, LEAF=0);
    // Keep K stimulus IDs separate from the historic T fault injections.
    integer kcase;
    wire strict=PHOTO && kcase>=4;
    wire [1:0] timeout_sys,clean_sys,err_axi;
    wire [15:0] at_done[0:1];
    wire [1:0] all_at_done;
    localparam IST_CHAINS=2, IST_DEPTH=5, IST_PATTERNS=FAST ? 1 : 128,
        IST_LEN_X={2{32'd5}}, IST_LEN_Y=IST_LEN_X, IST_SEED=32'h1aceb00c,
        IST_GOLD_X=FAST ? 32'h45a86544 : 32'h2c3964e7, IST_GOLD_Y=IST_GOLD_X,
        IST_GOLD_VALID=1'b1, IST_WAIT_MAX=64, IST_SCAN_MAX=1100,
        IST_LOCK_MAX=2048, IST_LOCK_N=4, IST_RESET_MAX=256;
    reg sys_clk_i=0, power_rst_n_valid=1, axi_clk=0;
    always #12.5 sys_clk_i=~sys_clk_i;
    always #3.125 axi_clk=~axi_clk; // illustrative only
    integer m,age;
    wire ist_mbist_done, ist_mbist_done_dly_eco2, pll_lked_Z;
    wire test_mode_i=(m==5);
    // 动态测试模式服务于旧时钟复位路径。IST 的外测选择另走静态引脚。
    wire test_mode_inter=test_mode_i ? 1'b1 : ~ist_mbist_done_dly_eco2;
    // TOP L702-703. Keep these separate even when both are high in ATE.
    wire test_mode=test_mode_inter;
    wire test_mode_pad=test_mode_i;
    `define IST_INCLUDE_HOOKUP
    `include "hookup.v"
    `undef IST_INCLUDE_HOOKUP

    always @(posedge sys_clk_i or posedge pll_pd_mon)
        if (pll_pd_mon) age<=0;
        else age<=age+1;
    assign pll_lock_mon={!pll_pd_mon && age>=9,!pll_pd_mon && age>=6};
    sys_por_photo U_sys_por(.sys_clk_i(sys_clk_i),.sys_clk_t(sys_clk_i),
        .power_rst_n_valid(power_rst_n_valid),.test_mode(test_mode),
        .ist_mbist_done(ist_mbist_done),.cpu_pll_lock(pll_lock_mon[0]),
        .ddr_pll_lock(pll_lock_mon[1]),.rst_n(power_rst_n_valid),
        .ist_mbist_done_dly_eco2(ist_mbist_done_dly_eco2),
        .ist_done_reset(ist_done_reset_n_mon),.pll_rst(pll_pd_mon),
        .pll_lked_tmp(pll_guard_mon),.pll_lked_Z(pll_lked_Z));

    // Only this bench drives the unimplemented SoC/DFT acknowledgements.
    reg [1:0] ack,ret1,ret2;
    reg restored,clk_ok;
    wire [1:0] core_n,mod_n,bus_n,old_ist_n,cpu_n,ls,ls_sys,clc,clc_axi;
    wire [1:0] si_so_y;
    wire [1:0] raw_x;
    wire [1:0] applied_shift,applied_capture;
    wire local_fault;
    // C 组使用独立链端时钟，其余组通过系统时钟加使能驱动同一模拟链。
    wire [1:0] lane_edges;
    generate
    if(!LEAF) assign local_fault=1'b0;
    if(!CPU && !LEAF) begin: direct
        assign applied_shift=lbist_shift_cmd;
        assign applied_capture=lbist_capture_cmd;
        assign ist_test_ack_i=ack;
        assign ist_restored_i=restored;
    end
    if(!LEAF) assign lane_edges={2{sys_clk_i}};
    endgenerate
    mock_lane x(lane_edges[0],applied_shift[0],applied_capture[0],lbist_si_x,raw_x);
    mock_lane y(lane_edges[1],applied_shift[1],applied_capture[1],lbist_si_y,si_so_y);
    assign lbist_so_x=(STATUS && m==11) ? 2'b0 : raw_x;

    assign lbist_so_y=(m==4) ? 2'b0 : si_so_y;
    assign ist_trip_i=local_fault || (strict && (|timeout_sys));
    assign ist_iso_ok_i=1;
    assign ist_cfg_ok_i=1;
    assign ist_clk_ok_i=clk_ok;
    assign ist_rst_done_i=ret2;
    assign lane_sys_clk={2{sys_clk_i}};
    always @(posedge sys_clk_i or negedge power_rst_n_valid)
        if(!power_rst_n_valid) begin ack<=0; ret1<=0;ret2<=0;restored<=0;clk_ok<=0;end
        else begin
            ack<=lbist_select;
            // T06 deliberately waits for mode exit before returning restored.
            if(ist_restore_req_o && ack==0 && lane_func_start_n==0 && (m!=6 || !test_mode))
                restored<=1;
            clk_ok<=ist_clk_req_o;
            ret1<=core_n;
            ret2<=ret1;
        end

    // K uses nopad cross wiring. T retains the historical injected monitor faults.
    // 锁步交叉反馈。对侧未完成时，启用内部锁步的一侧必须继续等待。
    wire [1:0] mon_source=(m==1 || m==2) ? 2'b00 : {ls_sys[0],ls_sys[1]};
    wire inside_en=PHOTO ? (kcase!=8) : (m!=2 && m!=3);
    wire [1:0] ls_raw;
    wire [15:0] window[0:1];
    genvar i;
    generate
    for(i=0;i<2;i=i+1) begin: lanes
        wire axi_reset_n;
        tri_photo rst_axi(axi_clk,mod_n[i],1'b1,axi_reset_n);
        if (PHOTO) begin: photo_path
            // X and Y use a model AXI reset. Actual reset tree still required.
            wire stuck=(i==1 && (kcase==0 || kcase==4 || kcase==8 || kcase==9)) ||
                       (i==0 && (kcase==7 || kcase==9));
            wire [15:0] finish_at=(i==1 && (kcase==2 || kcase==5)) ? 16'd389 :
                                  (i==1 && (kcase==3 || kcase==6)) ? 16'd390 : 16'd16;
            wire ready=(i==1 && kcase==10) ||
                       (clc_axi[i] && (window[i]>=finish_at || ls_raw[i]));
            wire [14:0] bits=ready ? (stuck ? (15'h7fff ^ (15'b1 << (i==1 ? 10 : 13))) :
                                      15'h7fff) : 15'b0;
            lockstep_result_photo result(axi_clk,axi_reset_n,bits,window[i],ls_raw[i],err_axi[i]);
            // Alternate policy only. The original status path stays visible.
            ist_lockstep_guard guard(
                .axi_clk(axi_clk),.axi_reset_n(axi_reset_n),.clc_bist_en_axi(clc_axi[i]),
                .lockstep_done(ls_raw[i]),.lockstep_done_error(err_axi[i]),
                .sys_clk(sys_clk_i),.bus_rst_n(bus_n[i]),.sys_por_n(power_rst_n_valid),
                .clean_sys(clean_sys[i]),.timeout_sys(timeout_sys[i]));
            reg [15:0] sample;
            reg all_sample;
            always @(posedge axi_clk or negedge power_rst_n_valid)
                if(!power_rst_n_valid) begin sample<=16'hffff; all_sample<=0; end
                else if(axi_reset_n && !ls_raw[i] && ((&bits) || window[i]==390)) begin
                    sample<=window[i]; all_sample<=&bits;
                end
            assign at_done[i]=sample;
            assign all_at_done[i]=all_sample;
        end else begin: synthetic
            reg done_model;
            always @(posedge axi_clk or negedge axi_reset_n)
                if(!axi_reset_n) done_model<=0;
                else if(clc_axi[i] && window[i]>=((m==7 && i==1) ? 16'd300 : 16'd16)
                        && !(m==3 && i==1)) done_model<=1;
            assign ls_raw[i]=done_model;
            assign timeout_sys[i]=0;
            assign clean_sys[i]=0;
            assign err_axi[i]=0;
        end
        // T08 only: evaluate local reset qualification on both CLC stages.
        wire clc_reset_n=(m==8) ? lane_func_start_n[i] : pll_lked_Z;
        lockstep_photo path(sys_clk_i,clc_reset_n,ist_mbist_done,axi_clk,axi_reset_n,
            bus_n[i],ls_raw[i],inside_en,mon_source[i],clc[i],clc_axi[i],ls_sys[i],ls[i],window[i]);
        wire second_ok=ls[i] && (!strict || (&clean_sys));
        lane_photo lane(sys_clk_i,lane_func_start_n[i],ist_mbist_done,second_ok,
            mod_n[i],bus_n[i],old_ist_n[i],cpu_n[i],core_n[i]);
    end

    endgenerate
    // Phase sensitivity probe only. Model another related SYS clock delayed
    // by 2 ns, with and without a reset interlock at the CLC source.
    wire delayed;
    assign #2 delayed=sys_clk_i;
    wire raw1,raw2,held1,held2;
    tri_photo a(delayed,pll_lked_Z,ist_mbist_done,raw1);
    tri_photo b(delayed,pll_lked_Z,raw1,raw2);
    tri_photo h(delayed,lane_func_start_n[0],ist_mbist_done,held1);
    tri_photo j(delayed,lane_func_start_n[0],held1,held2);

    // 记录首次资格、二次复位、重锁、放行及两侧复位时刻，按用例逐项核对。
    task automatic exercise(input integer mode, code, state);
        integer c,d,e,p,beg_pd,end_pd,fz,sz,base,bus,sys_ok,rx,ry,run_at,low,early,clc_at;
        begin
            m=mode; power_rst_n_valid=0; repeat(16) @(negedge sys_clk_i);
            power_rst_n_valid=1;
            clc_at=-1;d=-1;e=-1;p=-1;beg_pd=-1;end_pd=-1;fz=-1;sz=-1;base=-1;bus=-1;
            sys_ok=-1;rx=-1;ry=-1;run_at=-1;low=0;early=0;
            for(c=1;c<=4500;c=c+1) begin
                @(negedge sys_clk_i);
                if((^{test_mode,ist_mbist_done,ist_done_reset_n_mon,pll_pd_mon,pll_lked_Z,
                      ist_fail_o,ist_run_o,lane_func_start_n,core_n,ls,clc,clc_axi})===1'bx)
                    begin
                        $display("FAIL: T%02d unknown at %0d",m,c);
                        $finish;
                    end
                if(!ist_mbist_done && pll_lked_Z && fz<0) fz=c;
                if(ist_mbist_done && d<0) d=c;
                if(!test_mode && e<0) e=c;
                if(!ist_done_reset_n_mon) begin low=low+1; if(p<0) p=c; end
                if(pll_pd_mon && beg_pd<0) beg_pd=c;
                if(!pll_pd_mon && beg_pd>0 && end_pd<0) end_pd=c;
                if(end_pd>0 && pll_lked_Z && sz<0) sz=c;
                if(lane_func_start_n==3 && base<0) base=c;
                if(bus_n==3 && bus<0) bus=c;
                if(sz>0 && clc==3 && clc_at<0) clc_at=c;
                if(ls==3 && sys_ok<0) sys_ok=c;
                if(core_n[0] && rx<0) rx=c;
                if(core_n[1] && ry<0) ry=c;
                if(ist_run_o && run_at<0) run_at=c;
                if(raw2 && beg_pd<0) early=early+1;
                if(held2 && !ist_rst_release_req_o) begin
                    $display("FAIL: early interlocked CLC");
                    $finish;
                end
                if(test_mode && (ist_rst_release_req_o || ist_run_o || !ist_isolate_o))
                    begin
                        $display("FAIL: functional release in internal mode");
                        $finish;
                    end
                if(!ist_rst_release_req_o && |{lane_func_start_n,mod_n,bus_n,core_n})
                    begin
                        $display("FAIL: early lane");
                        $finish;
                    end
                if((ls_sys & ~bus_n)!=0 || (ist_run_o && (core_n!=3 || ls!=3 || sz<0)))
                    begin
                        $display("FAIL: qualification failure");
                        $finish;
                    end
                if(mode==5) begin
                    if(|lbist_select || ist_mbist_done || ist_fail_o || !test_mode) begin
                        $display("FAIL: ATE");
                        $finish;
                    end
                    if(c==3500) begin $display("PASS T05 external test owns interface"); disable exercise; end
                end
                if(ist_fail_o || (run_at>=0 && c>run_at+8)) begin
                    if(ist_fail_o!==(code!=0) || ist_cause_o!==code ||
                       (code!=0 && (ist_first_state_o!==state || run_at>=0 || !ist_isolate_o)))
                        begin
                            $display("FAIL: T%02d state=%0d code=%0d c=%0d",m,ist_first_state_o,ist_cause_o,c);
                            $finish;
                        end
                    if(mode==4 || mode==6) begin
                        if(d!=-1 || e!=-1 || low!=0 || beg_pd!=-1) begin
                            $display("FAIL: unexpected done");
                            $finish;
                        end
                    end else begin
                        if(d<0 || e!=d+3 || p!=d+4 || low!=5 ||
                           beg_pd!=d+(FAST ? 3 : 6) || end_pd!=d+75 ||
                           sz!=d+1079 || base!=sz+11 || bus!=base+64 ||
                           (FAST ? fz!=-1 : fz!=1068)) begin
                               $display("FAIL: T%02d timing %0d %0d %0d %0d %0d %0d %0d %0d",m,d,e,p,beg_pd,end_pd,sz,base,fz);
                               $finish;
                           end
                    end
                    if(mode==1 && (rx!=-1 || ry!=-1 || sys_ok!=-1)) begin
                        $display("FAIL: missing monitor");
                        $finish;
                    end
                    if(mode==3 && (rx<0 || ry!=-1)) begin
                        $display("FAIL: missing local");
                        $finish;
                    end
                    if(mode==7 && (rx!=ry || rx<=base+102)) begin
                        $display("FAIL: late monitor");
                        $finish;
                    end
                    if(code==0 && clc_at!=(mode==8 ? base : sz)+6) begin
                        $display("FAIL: CLC timing");
                        $finish;
                    end
                    if(mode==8 && (early!=1 || !held2)) begin
                        $display("FAIL: phase probe");
                        $finish;
                    end
                    if(code==0 && mode!=7 && (sys_ok!=bus+3 || rx!=base+102 ||
                        rx!=ry || run_at!=ry+3)) begin
                            $display("FAIL: startup timing");
                            $finish;
                        end
                    $display("PASS T%02d firstZ=%0d done=%0d exit=%0d pulse=%0d pdOn=%0d pdOff=%0d newZ=%0d permit=%0d bus=%0d bothLS=%0d coreX=%0d coreY=%0d run=%0d earlyProbe=%0d clcAfterZ=%0d cause=%0d",m,fz,d,e,p,beg_pd,end_pd,sz,base,bus,sys_ok,rx,ry,run_at,early,clc_at,ist_cause_o);
                    disable exercise;
                end
            end
            begin
                $display("FAIL: T%02d watchdog",m);
                $finish;
            end
        end
    endtask
    genvar k;
    generate
    if(LEAF) begin: leaf_cases
        `define IST_INCLUDE_LEAF_CASES
        `include "sim/inc/leaf_cases.v"
        `undef IST_INCLUDE_LEAF_CASES
    end else if(CPU) begin: cpu_cases
        `define IST_INCLUDE_CPU_CASES
        `include "sim/inc/cpu_cases.v"
        `undef IST_INCLUDE_CPU_CASES
    end else if(STATUS) begin: status_cases
        `define IST_INCLUDE_STATUS_CASES
        `include "sim/inc/status_cases.v"
        `undef IST_INCLUDE_STATUS_CASES
    end else if(PHOTO) begin: lock_cases
        `define IST_INCLUDE_LOCK_CASES
        `include "sim/inc/lock_cases.v"
        `undef IST_INCLUDE_LOCK_CASES
    end else begin: old_cases
    initial begin
        #4;
        if(FAST) exercise(9,0,0);
        else begin
            $dumpfile("top.vcd"); $dumpvars(0,tb_top);
            exercise(0,0,0); $dumpoff;
            exercise(1,5,7);
            exercise(2,0,0);
            exercise(3,5,7);
            exercise(4,7,2);
            exercise(5,0,0);
            exercise(6,5,4);
            exercise(7,0,0);
            exercise(8,0,0);
        end
        $finish;
    end
    end
    endgenerate
endmodule
`default_nettype wire
