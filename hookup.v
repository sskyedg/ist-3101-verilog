// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  hookup.v
// 例化片段。nopad 集成例化片段。由顶层和端口探针包含，禁止与原 IST 实例同时驱动完成线。
// 外测用静态 test_mode_pad，原 SYS_POR 仍用动态 test_mode。新增反馈必须有独立来源。
// ==========================================================================
`ifdef IST_INCLUDE_HOOKUP
// ASIC integration proposal. Reconcile net drivers with the TOP generator.
// Replace the ASIC IST u_ist in place. Keep existing declarations for the
// original SYS_POR nets. Define IST_* from the approved chain/config map.
// New input nets below still need real drivers. Do not tie acknowledgements high.
wire                   ist_done_reset_n_mon;  // to IST
wire                   pll_pd_mon;  // to IST
wire                   pll_guard_mon;  // to IST
wire [1:0]             pll_lock_mon;  // to IST
wire                   ist_cfg_ok_i;  // to IST
wire                   ist_iso_ok_i;  // to IST
wire                   ist_trip_i;  // independent fault input
// nopad.test_mode_pad = TOP.test_mode_i (raw external selection).
// Keep U_sys_por.test_mode(test_mode) on its existing dynamic path.
wire                   ist_scan_fault;
wire [1:0]             lbist_select, lbist_shift_cmd, lbist_capture_cmd;
wire [IST_CHAINS-1:0]  lbist_si_x, lbist_si_y; // to DFT
wire [IST_CHAINS-1:0]  lbist_so_x, lbist_so_y; // from DFT (NOT GPIO)
wire [1:0]             lane_sys_clk; // candidates must be running before reset release
wire [1:0]             lane_func_start_n; // normal boot to functional startup sequencers only
wire [1:0]             ist_test_ack_i;  // to IST
wire [IST_CHAINS-1:0]  ist_so_x_i;  // to IST
wire [IST_CHAINS-1:0]  ist_so_y_i;  // to IST
// Local DFT exit and functional reset re-established. Must NOT wait for
// test_mode to drop, second lock, lockstep done or CPU reset release.
wire                   ist_restored_i;  // to IST
wire [2:0]             ist_restart_phase_o;  // from IST
wire                   ist_clk_ok_i;  // to IST
wire [1:0]             ist_rst_done_i;  // to IST
wire                   ist_isolate_o;  // from IST
wire [1:0]             ist_test_req_o;  // from IST
wire [IST_CHAINS-1:0]  ist_scan_in_o;  // from IST
wire [1:0]             ist_shift_o;  // from IST
wire [1:0]             ist_capture_o;  // from IST
wire                   ist_restore_req_o;  // from IST
wire                   ist_clk_req_o;  // from IST
wire                   ist_rst_release_req_o;  // from IST
wire                   ist_run_o;  // from IST
wire                   ist_fail_o;  // from IST
wire [1:0]             ist_done_o;  // from IST
wire [1:0]             ist_pass_o;  // from IST
wire [31:0]            ist_sig_x_o;  // from IST
wire [31:0]            ist_sig_y_o;  // from IST
wire [3:0]             ist_state_o;  // from IST
wire [3:0]             ist_first_state_o;  // from IST
wire [3:0]             ist_cause_o;  // from IST
wire                   ist_lane_o;  // from IST
wire [31:0]            ist_pattern_o;  // from IST
wire [31:0]            ist_bit_o;  // from IST

// Add these named connections inside U_sys_por (merge commas as needed):
// .ist_done_reset_n_mon(ist_done_reset_n_mon),
// .pll_pd_mon(pll_pd_mon),
// .pll_guard_mon(pll_guard_mon),
// .pll_lock_mon(pll_lock_mon),

// 请从经批准的实际链表配置参数。默认签名未授权，不得使用模拟链签名启动芯片。
ist_3101 #(
    .CHAINS(IST_CHAINS),
    .DEPTH(IST_DEPTH),
    .PATTERNS(IST_PATTERNS),
    .LEN_X(IST_LEN_X),
    .LEN_Y(IST_LEN_Y),
    .SEED(IST_SEED),
    .GOLD_X(IST_GOLD_X),
    .GOLD_Y(IST_GOLD_Y),
    .GOLD_VALID(IST_GOLD_VALID),
    .WAIT_MAX(IST_WAIT_MAX),
    .SCAN_MAX(IST_SCAN_MAX),
    .LOCK_MAX(IST_LOCK_MAX),
    .LOCK_N(IST_LOCK_N),
    .RESET_MAX(IST_RESET_MAX)
) u_ist (
    .sys_clk_i(sys_clk_i),
    .power_rst_n_valid(power_rst_n_valid),
    .test_mode(test_mode_pad),
    .pll_lked_Z(pll_lked_Z),
    .ist_done_reset_n_mon(ist_done_reset_n_mon),
    .pll_pd_mon(pll_pd_mon),
    .pll_guard_mon(pll_guard_mon),
    .pll_lock_mon(pll_lock_mon),
    .ist_mbist_done(ist_mbist_done),
    .cfg_ok_i(ist_cfg_ok_i),
    .iso_ok_i(ist_iso_ok_i),
    .trip_i(ist_trip_i | ist_scan_fault),
    .test_ack_i(ist_test_ack_i),
    .so_x_i(ist_so_x_i),
    .so_y_i(ist_so_y_i),
    .restored_i(ist_restored_i),
    .restart_phase_o(ist_restart_phase_o),
    .clk_ok_i(ist_clk_ok_i),
    .rst_done_i(ist_rst_done_i),
    .isolate_o(ist_isolate_o),
    .test_req_o(ist_test_req_o),
    .scan_in_o(ist_scan_in_o),
    .shift_o(ist_shift_o),
    .capture_o(ist_capture_o),
    .restore_req_o(ist_restore_req_o),
    .clk_req_o(ist_clk_req_o),
    .rst_release_req_o(ist_rst_release_req_o),
    .run_o(ist_run_o),
    .fail_o(ist_fail_o),
    .done_o(ist_done_o),
    .pass_o(ist_pass_o),
    .sig_x_o(ist_sig_x_o),
    .sig_y_o(ist_sig_y_o),
    .state_o(ist_state_o),
    .first_state_o(ist_first_state_o),
    .cause_o(ist_cause_o),
    .lane_o(ist_lane_o),
    .pattern_o(ist_pattern_o),
    .bit_o(ist_bit_o)
);

// Normal boot only. ATE path ownership and clock hardware are outside this template.
// 测试命令由包装层转换为实际时钟，返回应答不应依赖第一个脉冲。
ist_scan_bridge #(.CHAINS(IST_CHAINS)) u_ist_scan_bridge (
    .ate_i(test_mode_pad),.req_i(ist_test_req_o),.ack_i(ist_test_ack_i),
    .shift_i(ist_shift_o),.capture_i(ist_capture_o),.si_i(ist_scan_in_o),
    .so_x_i(lbist_so_x),.so_y_i(lbist_so_y),.select_o(lbist_select),
    .shift_cmd_o(lbist_shift_cmd),.capture_cmd_o(lbist_capture_cmd),
    .si_x_o(lbist_si_x),.si_y_o(lbist_si_y),.so_x_o(ist_so_x_i),.so_y_o(ist_so_y_i),
    .protocol_error_o(ist_scan_fault)
);
// Alternatively place one in each clk_rst next to startup_syn_1 with the
// actual local sys_clk. Do NOT globally replace raw pll_lked_Z in the top.
genvar ist_idx;
generate
    for (ist_idx=0;ist_idx<2;ist_idx=ist_idx+1) begin: g_lane_start
        ist_lane_start u_permit(
            .lane_sys_clk(lane_sys_clk[ist_idx]),.power_rst_n_valid(power_rst_n_valid),
            .pll_lked_Z(pll_lked_Z),.rst_release_req_i(ist_rst_release_req_o),
            .func_start_n_o(lane_func_start_n[ist_idx])
        );
    end
endgenerate
`endif
