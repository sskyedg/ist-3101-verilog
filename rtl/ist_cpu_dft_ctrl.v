// ==========================================================================
// HKSR3101  |  Verilog-2001  |  v0.4.9  |  rtl/ist_cpu_dft_ctrl.v
// 可综合 RTL。可选 CPU 测试控制适配器。授权、停稳、脉冲和交还请求均位于协议层。
// sys_clk_i 上升沿采样。返回信号须已同步。禁止将组合输出直接接到时钟或异步复位引脚。
// ==========================================================================
// Optional protocol adapter. All feedback must be qualified in the SYS40 domain.
// Each bit is one lane (X=0, Y=1). No clock, reset or PLL control cells here.
`timescale 1ns/1ps
`default_nettype none
module ist_cpu_dft_ctrl (
    input wire sys_clk_i,                      // 常开 40 MHz 协议时钟
    input wire por_ni,                         // 硬复位，低有效。释放需对本域同步
    input wire ate_i,                          // 外部测试机拥有控制权时为高
    input wire isolated_i,                     // 已发出并确认功能隔离
    input wire fail_i,                         // 控制器已失败，禁止继续发出命令
    input wire [1:0] select_i,                 // 请求侧别，01 选 X、10 选 Y
    input wire [1:0] shift_cmd_i,              // 桥接后的移位命令，每个有效拍请求一次移位
    input wire [1:0] capture_cmd_i,            // 桥接后的捕获命令，不得与移位重叠
    input wire [1:0] ready_i,                  // 模式、复位和时钟均就绪，由各侧独立返回
    input wire [1:0] parked_i,                 // 停钟且无待发脉冲，复位已处于安全状态
    input wire restore_req_i,                  // 两侧扫描结束后请求恢复
    input wire handback_done_i,                // 交还应答，请求期间先低后高才接受
    output wire [1:0] local_req_o,             // 本地测试路径建立请求，未选中侧保持停稳
    output wire [1:0] pulse_req_o,             // 逐拍脉冲请求，不能直接用作时钟
    output wire [1:0] shift_mode_o,            // 只在 pulse_req_o 有效时解释，1 移位、0 捕获
    output reg  [1:0] ack_o,                   // 对已就绪侧的应答，退出时保持至双侧停稳
    output wire handback_req_o,                // 两侧均停稳且无命令时请求交还
    output wire fault_o,                       // 检测冲突和资格丢失，汇入主控 trip_i
    output reg restored_o                      // 交还完成，一次上电内保持
);
    // A parked lane has no pending edge, test clock stopped and reset secured.
    // Release ACK only when both are parked. This prevents early X -> Y handoff.
    // 仅在硬复位释放、隔离确认、无外测和无首错时允许本轮接管。
    wire owner = por_ni && !ate_i && isolated_i && !fail_i && !restored_o;
    wire one = ^select_i;
    assign local_req_o = owner && one && !restore_req_i ? select_i : 2'b00;
    // 就绪位必须等于选择位，停稳位必须恰好相反。转换中两侧都未确认时保持等待。
    wire qualified = (|local_req_o) && ready_i == local_req_o &&
                     parked_i == ~local_req_o;
    wire quiet = (&parked_i) && !(|ready_i);
    wire granted = (|ack_o) && ack_o == local_req_o && qualified;
    wire [1:0] cmd = shift_cmd_i | capture_cmd_i;
    wire legal = granted && cmd == ack_o && !(|(shift_cmd_i & capture_cmd_i));
    assign pulse_req_o = legal ? cmd : 2'b00;
    assign shift_mode_o = legal ? shift_cmd_i : 2'b00;
    // 已授权的测试期间若资格消失，立即抑制命令并请求主控记录错误。
    assign fault_o = por_ni && !ate_i && !fail_i &&
                     ((&select_i) || (restore_req_i && |select_i) ||
                      ((|cmd) && !legal) ||
                      ((|ack_o) && (|select_i) && !granted));
    assign handback_req_o = owner && restore_req_i && !(|select_i) &&
                            !(|ack_o) && quiet && !(|cmd);
    // handback_done_i must respond to this boot's request, with functional
    // resets still held. Ignore stale high until a low has been observed.
    // 防止陈旧高电平假应答。交还请求有效期间先见低，再见高，才能锁定恢复完成。
    reg armed;
    always @(posedge sys_clk_i or negedge por_ni) begin
        if (!por_ni) begin
            ack_o <= 0;
            armed <= 0;
            restored_o <= 0;
        end else begin
            if (!owner || fault_o || quiet) ack_o <= 0;
            else if (qualified && ack_o==0) ack_o <= local_req_o;
            if (!handback_req_o) armed <= 0;
            else if (!handback_done_i) armed <= 1;
            else if (armed) restored_o <= 1;
        end
    end
endmodule
`default_nettype wire
