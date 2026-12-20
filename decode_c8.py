"""Decode two captured SYS_CTRL C8 words. No hardware I/O or boot authorization."""
import argparse

# Order follows sys_ctrl.v 445-459 from least to most significant IP error.
IP = ("gmac", "dma", "smc", "sram", "ddr", "cpu", "apbs3", "a664",
      "apb_s5", "apb_s6", "pcie_s0", "pcie_s1", "pcie_m0", "pcie_m1", "qspi")


def decode(value):
    if not 0 <= value <= 0xffffffff:
        raise ValueError("需要 32 位无符号读数")
    return dict(done=bool(value & 1), timeout=bool(value & 2),
                errors=[name for i, name in enumerate(IP, 2) if value & (1 << i)],
                reserved=value >> 17)


def describe(x, y):
    lines = []
    for lane, value in (("X", x), ("Y", y)):
        d = decode(value)
        names = ", ".join(d["errors"]) or "无"
        lines.append(f"{lane}  0x{value:08X}  完成={int(d['done'])}  本侧超时={int(d['timeout'])}  本侧模块错误={names}")
        if d["reserved"]:
            lines.append(f"{lane}  高 15 位非零，请核对地址、寄存器版本和字节序。")
    if (x | y) & 0x1fffe:
        lines.append("发现锁步错误，请保留双侧原始读数。")
    elif x == y == 1:
        lines.append("双侧完成，当前读数未见锁步错误。不能据此判定 LBIST 通过。")
    else:
        lines.append("读数未确认双侧完成或字段异常，请核对复位、访问有效性与采样时机。")
    return "\n".join(lines)


def word(s):
    v = int(s, 0)
    if not 0 <= v <= 0xffffffff:
        raise argparse.ArgumentTypeError("需要 0 到 0xffffffff 范围内的值")
    return v


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("x", type=word, help="X Lane 读数，例如 0x01")
    parser.add_argument("y", type=word, help="Y Lane 读数，例如 0x03")
    args = parser.parse_args()
    print(describe(args.x, args.y))
