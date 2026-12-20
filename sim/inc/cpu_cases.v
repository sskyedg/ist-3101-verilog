// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/inc/cpu_cases.v
// 测试激励片段。D 组模式对照。比较原 CPU 接线与局部接管，检查未就绪、交还无应答及捕获丢失。
// 由 tb_cpu 选择。按系统时钟与命令使能更新模拟链，实际链端计数另见 C 组。
// ==========================================================================
`ifdef IST_INCLUDE_CPU_CASES
// Contract experiment, not a clock mux, scan insertion or a cell implementation.
// Observe the two legacy wiring hypotheses, or substitute a local DFT owner.
// Keep SoC test_mode and the SYS_POR sequencing unmodified throughout.
integer scenario;
wire ate=test_mode_i;
wire raw_mb,raw_scan,raw_icg,raw_trst;
wire local_mode=(scenario==7) ? test_mode_pad : test_mode;
cpu_mode_photo legacy(sys_clk_i,power_rst_n_valid,ate,local_mode,
                      scenario==2,scenario==2,1'b1,ist_mbist_done,
                      raw_mb,raw_scan,raw_icg,raw_trst);
// D00、D07 保留原接线，其余非外测用例允许局部接管。这里不建模物理时钟。
wire takeover=!ate && (scenario!=0 && scenario!=7) && ist_isolate_o;
// Independent per-lane wrapper abstract controls. No actual CPU pin mapping.
wire [1:0] cpu_mb=takeover ? 2'b00 : {2{raw_mb}};
wire [1:0] cpu_scan=takeover ? lbist_select : {2{raw_scan}};
wire [1:0] cpu_icg=takeover ? lbist_select : {2{raw_icg}};
wire [1:0] wrapper_ready=(scenario==4) ? 2'b01 : 2'b11;
wire [1:0] eligible=cpu_scan & ~cpu_mb & cpu_icg & wrapper_ready &
                   lbist_select & {2{!ate && ist_isolate_o && power_rst_n_valid}};
reg [1:0] settle,ready;
reg restore_ack;
always @(posedge sys_clk_i or negedge power_rst_n_valid)
    if(!power_rst_n_valid) begin settle<=0; ready<=0; restore_ack<=0; end
    else begin
        settle<=eligible;
        ready<=settle & eligible;
        if(ist_restore_req_o && takeover && scenario!=5 && ready==0 &&
           lane_func_start_n==0 && cpu_scan==0 && cpu_mb==0 && cpu_icg==0)
            restore_ack<=1;
    end
assign ist_test_ack_i=ready;
assign ist_restored_i=restore_ack;
assign applied_shift=lbist_shift_cmd & ready & eligible;
// D06 simulates a broken final capture path despite positive ready.
assign applied_capture=lbist_capture_cmd & ready & eligible &
                       ((scenario==6) ? 2'b01 : 2'b11);
integer sx_edges,sy_edges,cx_edges,cy_edges,cy_commands;
reg [1:0] prev_shift,prev_cap;
always @(posedge sys_clk_i or negedge power_rst_n_valid)
    if(!power_rst_n_valid) begin
        sx_edges<=0; sy_edges<=0; cx_edges<=0; cy_edges<=0; cy_commands<=0;
        prev_shift<=0; prev_cap<=0;
    end else begin
        if((applied_shift | applied_capture)==3 || |(applied_shift & applied_capture))
            begin
                $display("FAIL: simultaneous test edges");
                $finish;
            end
        if(|(applied_capture & prev_shift) || |(applied_shift & prev_cap))
            begin
                $display("FAIL: missing turnaround gap");
                $finish;
            end
        if((|applied_shift || |applied_capture) &&
           (ate || !ist_isolate_o || |cpu_mb || cpu_scan!=lbist_select || cpu_icg!=lbist_select))
            begin
                $display("FAIL: ownership violation");
                $finish;
            end
        if(scenario!=6 && {applied_shift,applied_capture}!=={lbist_shift_cmd,lbist_capture_cmd})
            begin
                $display("FAIL: dropped command");
                $finish;
            end
        if(applied_shift[0]) sx_edges<=sx_edges+1;
        if(applied_shift[1]) sy_edges<=sy_edges+1;
        if(applied_capture[0]) cx_edges<=cx_edges+1;
        if(applied_capture[1]) cy_edges<=cy_edges+1;
        if(lbist_capture_cmd[1]) cy_commands<=cy_commands+1;
        prev_shift<=applied_shift;
        prev_cap<=applied_capture;
    end

// 以命令被接受的次数和最后的功能放行为判据，注入未就绪或捕获丢失。
task automatic cpu_boot(input integer id,code,first,xs,ys,xc,yc);
    integer c,d,low,stop_at;
    begin
        scenario=id; m=(id==2 || id==3) ? 5 : 0;
        power_rst_n_valid=0;
        repeat(16) @(negedge sys_clk_i); power_rst_n_valid=1;
        d=-1;low=0;stop_at=-1;
        for(c=1;c<=4000;c=c+1) begin
            @(negedge sys_clk_i);
            if((^{applied_shift,applied_capture,cpu_mb,cpu_scan,cpu_icg,ready,
                  ist_mbist_done,ist_fail_o,ist_run_o,ist_done_reset_n_mon})===1'bx)
                begin
                    $display("FAIL: unknown control D%02d",id);
                    $finish;
                end
            if(ist_mbist_done && d<0) d=c;
            if(!ist_done_reset_n_mon) low=low+1;
            if(takeover && (|cpu_mb || cpu_scan!=lbist_select || cpu_icg!=lbist_select))
                begin
                    $display("FAIL: wrong mode while isolated");
                    $finish;
                end
            if(ate && (takeover || |lbist_select || |ready || !raw_trst ||
                       {raw_mb,raw_scan,raw_icg}!==((id==2) ? 3'b011 : 3'b101)))
                begin
                    $display("FAIL: ATE clobbered");
                    $finish;
                end
            if(!ate && c>12 && !ist_mbist_done && (id==0 || id==7) &&
               {raw_mb,raw_scan,raw_icg}!==((id==0) ? 3'b101 : 3'b001))
                begin
                    $display("FAIL: legacy mode");
                    $finish;
                end
            if(ist_fail_o && (!ist_isolate_o || ist_run_o || ist_rst_release_req_o))
                begin
                    $display("FAIL: failed boot leaked");
                    $finish;
                end
            if((ist_run_o || ist_fail_o || (ate && c==3300)) && stop_at<0) stop_at=c+12;
            if(c==stop_at) begin
                if(sx_edges!==xs || sy_edges!==ys || cx_edges!==xc || cy_edges!==yc ||
                   ist_cause_o!==code || ist_first_state_o!==first || ist_fail_o!==(code!=0) ||
                   ist_run_o!==(id==1) || cy_commands!==((id==6) ? 128 : yc))
                    begin
                        $display("FAIL: D%02d cause=%0d state=%0d edges=%0d,%0d,%0d,%0d",id,
                           ist_cause_o,ist_first_state_o,sx_edges,sy_edges,cx_edges,cy_edges);
                        $finish;
                    end
                if(id==1) begin
                    if(d<0 || low!=5 || !restore_ack || takeover || core_n!=3 ||
                       |cpu_scan || |cpu_mb || |cpu_icg || ist_pass_o!=3)
                        begin
                            $display("FAIL: functional handoff");
                            $finish;
                        end
                end else if(d>=0 || low!=0) begin
                    $display("FAIL: unexpected completion");
                    $finish;
                end
                $display("PASS D%02d shiftXY=%0d,%0d captureXY=%0d,%0d cmdY=%0d done=%0d low=%0d cause=%0d first=%0d run=%b",id,sx_edges,sy_edges,cx_edges,cy_edges,cy_commands,d,low,ist_cause_o,ist_first_state_o,ist_run_o);
                disable cpu_boot;
            end
        end
        begin
            $display("FAIL: D%02d watchdog",id);
            $finish;
        end
    end
endtask
initial begin
    #4; $dumpfile("cpu.vcd"); $dumpvars(0,tb_cpu);
    // id, cause, first_state, X/Y shifts, X/Y captures
    cpu_boot(0,5,1,0,0,0,0);
    cpu_boot(1,0,0,645,645,128,128);
    $dumpoff;
    cpu_boot(2,0,0,0,0,0,0);
    cpu_boot(3,0,0,0,0,0,0);
    cpu_boot(4,5,1,645,0,128,0);
    cpu_boot(5,5,4,645,645,128,128);
    $dumpon;
    cpu_boot(6,7,2,645,645,128,0);
    cpu_boot(7,5,1,0,0,0,0);
    $finish;
end
`endif
