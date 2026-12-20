// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  rtl/ist_scan_bridge.v
// 可综合 RTL。片内扫描命令与链首、链尾分发。只接受单侧选择和方向互斥的命令。
// 纯组合逻辑，不生成测试时钟。应答不能以收到首个脉冲为前提。
// ==========================================================================
// Proposed DIRECT internal scan interface. No assumed relation to PAD channel count.
// ATE owns a separate path. These outputs are commands to a DFT wrapper,
// never clocks. ACKs must report actual readiness, independent of edge requests.
`timescale 1ns/1ps
`default_nettype none
module ist_scan_bridge #(parameter integer CHAINS=2)(
    input wire ate_i,                          // 外测优先，高电平禁止内部选择
    input wire [1:0] req_i,                    // 控制器的两侧请求，位 0 对应 X
    input wire [1:0] ack_i,                    // 已同步应答，允许撤销请求后短暂保持
    input wire [1:0] shift_i,                  // 两侧移位命令
    input wire [1:0] capture_i,                // 两侧捕获命令
    input wire [CHAINS-1:0] si_i,              // 引擎产生的并行激励，位号对应链号
    input wire [CHAINS-1:0] so_x_i,            // X 侧扫描链尾数据
    input wire [CHAINS-1:0] so_y_i,            // Y 侧扫描链尾数据
    output wire [1:0] select_o,                // 仅外测未选择且请求独占时转发
    output wire [1:0] shift_cmd_o,             // 对应侧执行移位的请求
    output wire [1:0] capture_cmd_o,           // 对应侧执行捕获的请求
    output wire [CHAINS-1:0] si_x_o,           // X 侧链首，未选中时为零
    output wire [CHAINS-1:0] si_y_o,           // Y 侧链首，未选中时为零
    output wire [CHAINS-1:0] so_x_o,           // X 原始响应，交由引擎选择和屏蔽填充位
    output wire [CHAINS-1:0] so_y_o,           // Y 原始响应，交由引擎选择和屏蔽填充位
    output wire protocol_error_o               // 选择或命令冲突，送主控保护输入
);
    // 两位向量异或为 1 代表只选一侧。退出时应答可以滞后，但不能继续发脉冲。
    wire selected = ^req_i;
    wire active = selected && !ate_i && (ack_i==req_i);
    wire [1:0] cmd = shift_i | capture_i;
    wire legal = active && cmd==req_i && !(|(shift_i & capture_i));
    assign select_o = (selected && !ate_i) ? req_i : 2'b00;
    assign shift_cmd_o = legal ? shift_i : 2'b00;
    assign capture_cmd_o = legal ? capture_i : 2'b00;
    // 屏蔽未选中侧的链头，链尾保持直通，主控按侧别选择。
    assign si_x_o = select_o[0] ? si_i : {CHAINS{1'b0}};
    assign si_y_o = select_o[1] ? si_i : {CHAINS{1'b0}};
    assign so_x_o = so_x_i;
    assign so_y_o = so_y_i;
    // ack can legitimately linger after req falls. Core checks its timeout.
    assign protocol_error_o = (req_i==2'b11) || (ate_i && |req_i) ||
                              ((|cmd) && !legal);
endmodule
`default_nettype wire
