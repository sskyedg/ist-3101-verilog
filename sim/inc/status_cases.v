// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  sim/inc/status_cases.v
// 测试激励片段。B 组结果读回测试。比较旧结果位图、新快照、后续启动错误与 APB 复位重取。
// 两个独立 APB 时钟观察同一份冻结数据。快照不能代替后续运行状态。
// ==========================================================================
`ifdef IST_INCLUDE_STATUS_CASES
// Independent debug APB domains, deliberately available even for failures.
// Real CPU access while held in reset is NOT implied.
reg pclk=0, qclk=0, drop_x=0;
always #10 pclk=~pclk;
always #17 qclk=~qclk;
wire pn,qn,src_valid,xready,yready;
wire [7:0] held,xdata,ydata;
tri_photo rstp(pclk,power_rst_n_valid && !drop_x,1'b1,pn);
tri_photo rstq(qclk,power_rst_n_valid,1'b1,qn);
wire src_n;
tri_photo rst_src(sys_clk_i,power_rst_n_valid,1'b1,src_n);
ist_status40_src src(sys_clk_i,src_n,ist_mbist_done,ist_fail_o,
                     ist_done_o,ist_cause_o,held,src_valid);
ist_status40_rx rx(pclk,pn,held,src_valid,xdata,xready);
ist_status40_rx ry(qclk,qn,held,src_valid,ydata,yready);
// Explicitly repack the three fields in the order of sys_ctrl.v 911.
wire [31:0] xword={24'd0,xdata[7],xdata[6:4],xdata[3:0]};
wire [31:0] yword={24'd0,ydata[7],ydata[6:4],ydata[3:0]};
reg sel=0,en=0,sel_y=0,en_y=0;
wire [31:0] rd_x,rd_y;
apb_photo rd(pclk,pn,sel,en,1'b0,32'h2014_0040,2'b11,2'b10,2'b0,2'b0,
             15'b0,15'b0,xword,32'd0,rd_x,);
apb_photo rd_peer(qclk,qn,sel_y,en_y,1'b0,32'h2014_0040,2'b11,2'b10,2'b0,2'b0,
                  15'b0,15'b0,32'd0,yword,,rd_y);
wire mb,scan,icg,trst_n;
cpu_mode_photo modes(sys_clk_i,power_rst_n_valid,test_mode_i,test_mode,
                     1'b1,1'b0,1'b1,ist_mbist_done,mb,scan,icg,trst_n);
// 对两个 APB 时钟域分别读回同一冻结快照。
task automatic read40(input [31:0] expected);
    begin
        @(negedge pclk); sel=1;
        @(negedge pclk); en=1;
        if(rd_x!==expected) begin
            $display("FAIL: 40 expected %h X=%h",expected,rd_x);
            $finish;
        end
        @(negedge pclk); sel=0; en=0;
        @(negedge qclk); sel_y=1;
        @(negedge qclk); en_y=1;
        if(rd_y!==expected) begin
            $display("FAIL: 40 expected %h Y=%h",expected,rd_y);
            $finish;
        end
        @(negedge qclk); sel_y=0; en_y=0;
    end
endtask
// 同时观察原始完成、动态模式退出、二次复位宽度及后续故障。
task automatic boot40(input integer id,mode,code,expected);
    integer c,d,exit_at,low,finish_at;
    begin
        m=mode; power_rst_n_valid=0;
        repeat(16) @(negedge sys_clk_i);
        if({src_valid,xready,yready,xdata,ydata,held}!==0) begin
            $display("FAIL: stale 40");
            $finish;
        end
        power_rst_n_valid=1;d=-1;exit_at=-1;low=0;finish_at=-1;
        for(c=1;c<=4000;c=c+1) begin
            @(negedge sys_clk_i);
            if(ist_mbist_done && d<0) d=c;
            if(!ist_done_reset_n_mon) low=low+1;
            if(!test_mode && exit_at<0) exit_at=c;
            if(mode==5) begin
                if({mb,scan,icg,trst_n}!==4'b0111 || src_valid || ist_mbist_done ||
                   |lbist_select || ist_run_o) begin
                       $display("FAIL: external owner");
                       $finish;
                   end
                if(c==3500) begin
                    read40(0);
                    $display("PASS B05 ATE mode, no LBIST snapshot");
                    disable boot40;
                end
            end else begin
                if(scan!==0 || mb!==test_mode || icg!==test_mode ||
                   trst_n!==((c>=8) && (d<0 || c==d)))
                    begin
                        $display("FAIL: CPU mode m=%0d c=%0d",m,c);
                        $finish;
                    end
                if((|lbist_capture_cmd || |lbist_shift_cmd) && {mb,scan,icg}!==3'b101)
                    begin
                        $display("FAIL: unexpected original mode during LBIST");
                        $finish;
                    end
                if(xready && xdata!==expected) begin
                    $display("FAIL: X snapshot");
                    $finish;
                end
                if(yready && ydata!==expected) begin
                    $display("FAIL: Y snapshot");
                    $finish;
                end
                if((ist_run_o || ist_fail_o) && finish_at<0) finish_at=c;
                if(finish_at>0 && c==finish_at+16) begin
                    if(ist_cause_o!==code || {src_valid,xready,yready}!==3'b111 ||
                       held!==expected || ist_run_o!==(code==0) || ist_fail_o!==(code!=0))
                        begin
                            $display("FAIL: B%02d cause=%0d held=%h",id,ist_cause_o,held);
                            $finish;
                        end
                    if(expected & 128) begin
                        if(d!=2083 || exit_at!=d+3 || low!=5) begin
                            $display("FAIL: PLL path");
                            $finish;
                        end
                    end else if(d!=-1 || exit_at!=-1 || low!=0 || !ist_isolate_o)
                        begin
                            $display("FAIL: false completion");
                            $finish;
                        end
                    read40(expected);
                    $display("PASS B%02d word=%08h done=%0d modeExit=%0d pulseWidth=%0d finalCause=%0d",id,rd_x,d,exit_at,low,ist_cause_o);
                    disable boot40;
                end
            end
        end
        begin
            $display("FAIL: B%02d watchdog",id);
            $finish;
        end
    end
endtask
reg legacy_n=0,prog_done=0,prog_fail=0;
wire [1:0] old_idx;
wire [31:0] syn_word,other_word;
wire old_en;
assign syn_word[31:8]=0;
assign other_word[31:8]=0;
legacy40_photo #(.RG_CNT_NUM(64)) old(
    sys_clk_i,legacy_n,prog_done,prog_fail,1'b0,,,old_idx,old_en,
    syn_word[6:4],syn_word[3:0],syn_word[7]);
legacy40_photo #(.SYN_BRANCH(0)) other(
    sys_clk_i,legacy_n,prog_done,prog_fail,1'b0,,,,,
    other_word[6:4],other_word[3:0],other_word[7]);
// 按旧软件位序依次输入四个结果，覆盖全部十六种组合。
task automatic check_bitmap(input [3:0] bitmap);
    integer n;
    reg [3:0] seen;
    begin
        legacy_n=0; prog_done=0; prog_fail=0; seen=0;
        @(negedge sys_clk_i);
        if({syn_word,other_word}!==0) begin
            $display("FAIL: legacy reset");
            $finish;
        end
        legacy_n=1;
        repeat(3) @(negedge sys_clk_i);
        for(n=0;n<4;n=n+1) begin
            if(old_en!==1 || old_idx!==n) begin
                $display("FAIL: index %0d",n);
                $finish;
            end
            prog_done=1;prog_fail=bitmap[n];
            @(negedge sys_clk_i); // sampled done and fail together
            prog_done=0;prog_fail=~bitmap[n]; // next input must not corrupt the result
            if(syn_word[3:0]!==seen) begin
                $display("FAIL: early bitmap");
                $finish;
            end
            @(negedge sys_clk_i); // write before increment
            seen[n]=bitmap[n];
            if(syn_word[3:0]!==seen || syn_word[6:4]!==n || old_en!==0)
                begin
                    $display("FAIL: bitmap mismatch %h %d",bitmap,n);
                    $finish;
                end
            @(negedge sys_clk_i);
            if(syn_word[6:4]!==n+1 || syn_word[7]!==0) begin
                $display("FAIL: count or early done");
                $finish;
            end
            if(n<3) repeat(2) @(negedge sys_clk_i);
        end
        @(negedge sys_clk_i);
        if(syn_word!=={28'hc,bitmap} || other_word!=={28'h4,bitmap})
            begin
                $display("FAIL: legacy final status %h %h",syn_word,other_word);
                $finish;
            end
        $display("LEGACY flags=%h syn=%h other=%h",bitmap,syn_word,other_word);
    end
endtask
integer bitmap_id;
initial begin
    #4;
    $dumpfile("status40.vcd"); $dumpvars(0,tb_status);
    boot40(0,0,0,8'ha0);
    $dumpoff;
    boot40(1,11,6,8'h16);
    $dumpon;
    boot40(2,4,7,8'h27);
    $dumpoff;
    boot40(3,6,5,8'h25);
    boot40(4,1,5,8'ha0); // post-completion failure must not rewrite LBIST
    boot40(5,5,0,0);
    $dumpon;
    for(bitmap_id=0;bitmap_id<16;bitmap_id=bitmap_id+1) check_bitmap(bitmap_id[3:0]);
    $display("PASS B06 all 16 fail bitmaps, result before count, done after count");
    legacy_n=0;prog_done=0;prog_fail=0;
    @(negedge sys_clk_i); legacy_n=1;
    repeat(64) @(negedge sys_clk_i);
    if(syn_word!==0) begin
        $display("FAIL: limit early");
        $finish;
    end
    @(negedge sys_clk_i);
    if(syn_word!==32'h80 || other_word!==0) begin
        $display("FAIL: limit compare");
        $finish;
    end
    $display("PASS B07 shortened SYN_RTL limit 64, zero completions, word=80 at 65");
    repeat(935) @(negedge sys_clk_i);
    if(other_word!==0) begin
        $display("FAIL: non-SYN early");
        $finish;
    end
    @(negedge sys_clk_i);
    if(other_word!==32'h80) begin
        $display("FAIL: other branch");
        $finish;
    end
    $display("PASS B08 non-SYN_RTL word=80 at 1001");
    // Replay the successful boot with local APB reset after publication.
    m=0;power_rst_n_valid=0;
    repeat(16) @(negedge sys_clk_i);power_rst_n_valid=1;
    repeat(3300) @(negedge sys_clk_i);
    read40(8'ha0);drop_x=1; #1;
    if(xready!==0 || xdata!==0 || rd_x!==0 || ydata!==8'ha0 || !ist_run_o)
        begin
            $display("FAIL: local reset isolation");
            $finish;
        end
    repeat(4) @(negedge pclk);drop_x=0;
    repeat(10) @(negedge pclk);read40(8'ha0);
    if(!xready || !ist_run_o || !ist_done_reset_n_mon) begin
        $display("FAIL: local replay");
        $finish;
    end
    $display("PASS B09 local APB re-sample with POR-held snapshot");
    $finish;
end
`endif
