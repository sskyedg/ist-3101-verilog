// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/inc/leaf_cases.v
// 测试激励片段。C 组链端测试。独立观察 X、Y 的门控脉冲、SE、交还握手和首错。
// 仅仿真。输出 leaf_edges.csv 和 leaf.vcd，正常 C00 与漏捕获 C05 各保留一段波形。
// ==========================================================================
`ifdef IST_INCLUDE_LEAF_CASES
// Simulation only. Each mock chain advances on its own gated edge.
// Half-cycle command sampling models ideal zero-skew DFT cells, never use as RTL.
integer scenario,fd,tick;
wire [1:0] local_req, pulse_req, shift_mode;
wire handback_req;
reg [1:0] stage, settled;
reg returned, seen_x;
wire raw_mb,raw_scan,raw_icg,unused_trst;
wire ext_se=test_mode_i && scenario==1;
cpu_mode_photo legacy(sys_clk_i,power_rst_n_valid,test_mode_i,test_mode,
                      ext_se,ext_se,1'b1,ist_mbist_done,
                      raw_mb,raw_scan,raw_icg,unused_trst);
// The raw path also serves other blocks; only model a local override at CPU.
// Retain the neutral CPU mode clamp after clock handback. The old dynamic
// test_mode can remain high for several more cycles before the PLL restart.
wire takeover=!test_mode_i && ist_isolate_o;
wire [1:0] cpu_mb=takeover ? 2'b00 : {2{raw_mb}};
wire [1:0] cpu_scan=takeover ? local_req : {2{raw_scan}};
wire [1:0] cpu_icg=takeover ? local_req : {2{raw_icg}};
wire [1:0] cpu_se=takeover ? shift_mode : {2{ext_se}};
// Model the local wrapper taking two cycles to switch and secure reset.
// Never derive readiness from a shift/capture request.
always @(posedge sys_clk_i or negedge power_rst_n_valid)
    if(!power_rst_n_valid) begin
        stage<=0; settled<=0; returned<=0; seen_x<=0; tick<=0;
    end else begin
        stage<=cpu_scan & cpu_icg & ~cpu_mb & {2{takeover}};
        settled<=stage;
        returned<=handback_req && scenario!=8 && lane_func_start_n==0;
        seen_x<=seen_x || local_req[0];
        tick<=tick+1;
    end
// C07 在首次移位窗口内撤销 X 的就绪反馈。命令应立即被抑制。
wire lose_x=scenario==7 && ist_state_o==2 && ist_pattern_o==0 && ist_bit_o==3;
wire [1:0] ready=settled & {scenario!=3,!lose_x};
wire [1:0] parked=~(stage | settled) & {1'b1,!(scenario==4 && seen_x)};
wire handback_done=returned || scenario==9;

ist_cpu_dft_ctrl u_ctrl(
    .sys_clk_i(sys_clk_i),.por_ni(power_rst_n_valid),.ate_i(test_mode_pad),
    .isolated_i(ist_isolate_o && ist_iso_ok_i),.fail_i(ist_fail_o),
    .select_i(lbist_select),.shift_cmd_i(lbist_shift_cmd),.capture_cmd_i(lbist_capture_cmd),
    .ready_i(ready),.parked_i(parked),.restore_req_i(ist_restore_req_o),
    .handback_done_i(handback_done),.local_req_o(local_req),.pulse_req_o(pulse_req),
    .shift_mode_o(shift_mode),.ack_o(ist_test_ack_i),.handback_req_o(handback_req),
    .fault_o(local_fault),.restored_o(ist_restored_i));

// Inject faults AFTER the controller, before observing the two leaves.
// C05 仅在门控模型处移除 Y 第一次捕获。命令计数不变，实际链端少一个沿。
wire drop_y=scenario==5 && lbist_capture_cmd[1] && ist_pattern_o==0;
reg [1:0] gate=0,leaf_se=0;
// Verilog-2001 初始化时，时钟从 X 到 0 也能触发下降沿。硬复位清除待发脉冲。
always @(negedge sys_clk_i or negedge power_rst_n_valid) begin
    if (!power_rst_n_valid) begin
        gate <= 2'b00;
        leaf_se <= 2'b00;
    end else begin
        gate<=pulse_req & {!drop_y,1'b1};
        leaf_se<=cpu_se | {1'b0,scenario==6 && local_req[0]};
    end
end
assign lane_edges=gate & {2{sys_clk_i}};
assign applied_shift=leaf_se;
assign applied_capture=~leaf_se;
integer shifts[0:1],captures[0:1],commands[0:1];
// 直接在每侧链端上升沿取样，分别统计移位和捕获，并检查 12.5 ns 高脉宽。
for(k=0;k<2;k=k+1) begin: monitor
    realtime rise;
    always @(posedge lane_edges[k]) begin
        rise=$realtime;
        if ({power_rst_n_valid,test_mode_i,ist_isolate_o,ist_fail_o,
             cpu_mb[k],cpu_scan[k],cpu_icg[k],ready[k],parked[1-k],
             ist_test_ack_i[k],pulse_req[k],gate[1-k]} !== 12'b101001111110)
            begin
                $display("FAIL: C%02d illegal clock edge lane %0d",scenario,k);
                $finish;
            end
        if (leaf_se[k]===1'b1) shifts[k]=shifts[k]+1;
        else if (leaf_se[k]===1'b0) captures[k]=captures[k]+1;
        else begin
            $display("FAIL: unknown SE");
            $finish;
        end
        $fdisplay(fd,"C%02d,%0d,%0.1f,%0d,%0d,%0d,%b,%b,%b",scenario,tick+1,
                  $realtime,k,ist_pattern_o,ist_bit_o,lbist_shift_cmd[k],
                  lbist_capture_cmd[k],leaf_se[k]);
    end
    always @(negedge lane_edges[k])
        if(power_rst_n_valid && (shifts[k]+captures[k])>0 && $realtime-rise!=12.5)
            begin
                $display("FAIL: wrong pulse width");
                $finish;
            end
    always @(posedge sys_clk_i) if(power_rst_n_valid) begin
        if(lbist_capture_cmd[k]) commands[k]=commands[k]+1;
        if((^gate)===1'bx || gate[k] !== (pulse_req[k] && !(k==1 && drop_y)))
            begin
                $display("FAIL: gate sample mismatch");
                $finish;
            end
        if(gate[k] && scenario!=6 && leaf_se[k]!==lbist_shift_cmd[k])
            begin
                $display("FAIL: wrong SE");
                $finish;
            end
    end
end

// 依次配置用例、撤销硬复位、检查每拍联锁，最后核对两侧计数和是否允许 RUN。
task automatic exercise_leaf(input integer id,code,first,xs,ys,xc,yc);
    integer c,d,low,finish_at;
    begin
        scenario=id; m=(id==1 || id==2) ? 5 : 0;
        power_rst_n_valid=0; d=-1; low=0; finish_at=-1;
        shifts[0]=0; shifts[1]=0; captures[0]=0; captures[1]=0;
        commands[0]=0; commands[1]=0;
        repeat(16) @(negedge sys_clk_i);
        #1 power_rst_n_valid=1;
        for(c=1;c<=4000;c=c+1) begin
            @(negedge sys_clk_i);
            if((^{pulse_req,local_req,ready,parked,ist_test_ack_i,ist_restored_i,
                   ist_mbist_done,ist_fail_o,ist_run_o,ist_done_reset_n_mon})===1'bx)
                begin
                    $display("FAIL: unknown C%02d",id);
                    $finish;
                end
            if(ist_mbist_done && d<0) d=c;
            if(!ist_done_reset_n_mon) low=low+1;
            if(test_mode_i && (takeover || |local_req || |ist_test_ack_i ||
                {cpu_mb,cpu_scan,cpu_icg,cpu_se}!==((id==1) ? 8'b00111111 : 8'b11001100)))
                begin
                    $display("FAIL: external mode disturbed");
                    $finish;
                end
            if(!test_mode_i && ist_isolate_o && (cpu_mb!==0 || cpu_scan!==local_req ||
               cpu_icg!==local_req || (ist_restored_i && (|cpu_scan || |cpu_se))))
                begin
                    $display("FAIL: CPU mode escaped during isolation");
                    $finish;
                end
            if(ist_fail_o && (|pulse_req || !ist_isolate_o || ist_rst_release_req_o ||
                              ist_run_o || |core_n))
                begin
                    $display("FAIL: functional release after failure");
                    $finish;
                end
            if(local_req[1] && !parked[0]) begin
                $display("FAIL: early Y request");
                $finish;
            end
            if((ist_run_o || ist_fail_o || (test_mode_i && c==3300)) && finish_at<0)
                finish_at=c+12;
            if(c==finish_at) begin
                if(shifts[0]!==xs || shifts[1]!==ys || captures[0]!==xc || captures[1]!==yc ||
                   ist_cause_o!==code || ist_first_state_o!==first || ist_fail_o!==(code!=0) ||
                   ist_run_o!==(id==0) || commands[0]!==((id==6) ? 128 : xc) ||
                   commands[1]!==((id==5) ? 128 : yc))
                    begin
                        $display("FAIL: C%02d cause=%0d first=%0d leaf=%0d,%0d/%0d,%0d",id,
                       ist_cause_o,ist_first_state_o,shifts[0],shifts[1],captures[0],captures[1]);
                        $finish;
                    end
                if(id==0) begin
                    if(d<0 || low!=5 || !ist_restored_i || ist_pass_o!=3 || core_n!=3 ||
                       ist_sig_x_o!==IST_GOLD_X || ist_sig_y_o!==IST_GOLD_Y)
                        begin
                            $display("FAIL: bad functional handoff");
                            $finish;
                        end
                end else if(d>=0 || low!=0 || ist_restored_i) begin
                    $display("FAIL: false completion");
                    $finish;
                end
                $display("PASS C%02d shiftXY=%0d,%0d captureXY=%0d,%0d capCmd=%0d,%0d done=%0d low=%0d cause=%0d first=%0d run=%b",id,xs,ys,xc,yc,commands[0],commands[1],d,low,code,first,ist_run_o);
                disable exercise_leaf;
            end
        end
        begin
            $display("FAIL: C%02d watchdog",id);
            $finish;
        end
    end
endtask
initial begin
    #4; fd=$fopen("leaf_edges.csv","w");
    if(!fd) begin
        $display("FAIL: cannot open edge log");
        $finish;
    end
    $fdisplay(fd,"case,tick,time_ns,lane,pattern,bit,shift_cmd,capture_cmd,leaf_se");
    $dumpfile("leaf.vcd"); $dumpvars(0,tb_leaf);
    // id, cause, first state, X/Y shift edges, X/Y capture edges
    exercise_leaf(0,0,0,645,645,128,128);
    $dumpoff;
    exercise_leaf(1,0,0,0,0,0,0); // ATE scan
    exercise_leaf(2,0,0,0,0,0,0); // ATE MBIST
    exercise_leaf(3,5,1,645,0,128,0); // Y not ready
    exercise_leaf(4,5,3,645,0,128,0); // X never parks
    $dumpon;
    exercise_leaf(5,7,2,645,645,128,127); // first Y capture missing
    $dumpoff;
    exercise_leaf(6,6,2,773,0,0,0); // X SE stuck high
    exercise_leaf(7,1,2,3,0,0,0); // X readiness lost during shift
    exercise_leaf(8,5,4,645,645,128,128); // handback never completes
    exercise_leaf(9,5,4,645,645,128,128); // stale handback already high
    $fclose(fd);
    $finish;
end
`endif
