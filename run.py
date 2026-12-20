"""Rebuild the testbenches without writing into other project versions."""
from pathlib import Path
import subprocess
import tempfile
import re
import csv

ROOT = Path(__file__).resolve().parent
REPORTS = ROOT / 'reports'


def simulate(top, extra, ids):
    # 逐组核对交付清单，避免单独仿真漏掉依赖文件。
    filelist = 'files/' + top + '.f'
    expected = (ROOT/'rtl.f').read_text().split() + ['sim/tb.v'] + extra
    if (ROOT/filelist).read_text().split() != expected:
        raise RuntimeError('unexpected file list: ' + filelist)
    with tempfile.TemporaryDirectory() as work:
        binary = Path(work) / 'sim.vvp'
        command = ['iverilog', '-g2001', '-gno-xtypes', '-gno-icarus-misc', '-Wall', '-s', top, '-o', str(binary),
                   '-f', filelist]
        subprocess.run(command, cwd=ROOT, check=True)
        run = subprocess.run(['vvp', str(binary)], cwd=work, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, universal_newlines=True)
        (REPORTS / (top + '.log')).write_text(run.stdout, encoding='utf-8')
        # Verilog-2001 的 $finish 也可能返回 0，同时检查失败标志和完整用例编号。
        passed = re.findall(r'^PASS ([LRPSTKABDOC]\d+) ', run.stdout, re.M)
        if run.returncode or re.search(r'^(FAIL|ERROR|FATAL):', run.stdout, re.M) or passed != ids:
            raise RuntimeError(run.stdout)
        for name in {'tb':['lbist.vcd','edges.csv'], 'tb_restart':['restart.vcd'], 'tb_photo':['photo.vcd'], 'tb_lane':['lane.vcd'], 'tb_short':[], 'tb_top':['top.vcd'], 'tb_fast_top':[], 'tb_lock':['lock.vcd'], 'tb_apb':['apb.vcd'], 'tb_status':['status40.vcd'], 'tb_cpu':['cpu.vcd'], 'tb_old_timeout':[], 'tb_leaf':['leaf.vcd','leaf_edges.csv']}[top]:
            (REPORTS / name).write_bytes((Path(work) / name).read_bytes())
        print(f'{top} {len(passed)}/{len(ids)} PASS')


def check_leaf_trace():
    # Reconstruct the 128-pattern schedule without using the RTL command counters.
    with (REPORTS/'leaf_edges.csv').open(newline='', encoding='utf-8') as f:
        rows = [r for r in csv.DictReader(f) if r['case']=='C00']
    if [r['lane'] for r in rows] != ['0']*773 + ['1']*773:
        raise RuntimeError('unexpected X/Y pulse order')
    origin = float(rows[0]['time_ns']) - 25*int(rows[0]['tick'])
    expected = []
    for pattern in range(128):
        expected.extend((pattern*8+b, pattern, b, 1, 0, 1) for b in range(5))
        expected.append((pattern*8+6, pattern, 0, 0, 1, 0))
    # DRAIN shifts out the last response; pattern_o holds index 127.
    expected.extend((128*8+b, 127, b, 1, 0, 1) for b in range(5))
    for lane in ('0','1'):
        edges = [r for r in rows if r['lane']==lane]
        start = int(edges[0]['tick'])
        for r, ref in zip(edges, expected):
            tick = int(r['tick'])
            key = (tick-start, *(int(r[k]) for k in
                  ('pattern','bit','shift_cmd','capture_cmd','leaf_se')))
            if key != ref or float(r['time_ns']) != origin + 25*tick:
                raise RuntimeError(f'bad pulse on lane {lane} at {tick}: {key} vs {ref}')
    if int(rows[773]['tick']) <= int(rows[772]['tick'])+1:
        raise RuntimeError('no quiet interval between X and Y')
    print('C00: 1546 leaf edges checked against SYS40 schedule')


if __name__ == '__main__':
    REPORTS.mkdir(exist_ok=True)
    subprocess.run(['iverilog', '-g2001', '-gno-xtypes', '-gno-icarus-misc', '-Wall', '-tnull', '-s', 'hookup_probe',
                    '-f', 'files/hookup_probe.f'], cwd=ROOT, check=True)
    print('Hookup example elaborated')
    simulate('tb', [], [f'L{i:02}' for i in range(37) if i != 32])
    simulate('tb_restart', ['sim/tb_restart.v'], [f'R{i:02}' for i in range(15)])
    from sim.reference128 import model
    if model()[1] != 0x45a86544 or model()[-1] != 0x2c3964e7 or model()!=model(31,23):
        raise RuntimeError('mock signature mismatch')
    simulate('tb_photo', ['sim/sys_por_photo.v','sim/tb_photo.v'], [f'P{i:02}' for i in range(13)])
    lane_files = ['sim/sys_por_photo.v','sim/lane_photo.v','sim/tb_lane.v']
    simulate('tb_lane', lane_files, [f'S{i:02}' for i in range(9)])
    simulate('tb_short', lane_files, ['S09'])
    top_files = ['sim/sys_por_photo.v','sim/lane_photo.v','sim/lockstep_photo.v','sim/tb_top.v','sim/apb_photo.v','rtl/ist_lockstep_guard.v']
    simulate('tb_top', top_files, [f'T{i:02}' for i in range(9)])
    simulate('tb_fast_top', top_files, ['T09'])
    simulate('tb_lock', top_files, [f'K{i:02}' for i in range(13)])
    simulate('tb_apb', ['sim/lockstep_photo.v','sim/apb_photo.v','sim/tb_apb.v'],
             [f'A{i:02}' for i in range(10)])
    simulate('tb_status', top_files+['sim/legacy40_photo.v','rtl/ist_status40.v'],
             [f'B{i:02}' for i in range(10)])
    simulate('tb_cpu', top_files+['sim/legacy40_photo.v'], [f'D{i:02}' for i in range(8)])
    simulate('tb_old_timeout', ['sim/legacy40_photo.v','sim/tb_old_timeout.v'], ['O00'])
    simulate('tb_leaf', top_files+['sim/legacy40_photo.v','rtl/ist_cpu_dft_ctrl.v'],
             [f'C{i:02}' for i in range(10)])
    check_leaf_trace()
    # Cross-check the offline decoder against both simulation environments.
    from decode_c8 import decode
    order = "gmac dma smc apbs3 apb_s5 apb_s6 pcie_m0 pcie_m1 pcie_s0 pcie_s1 sram ddr a664 cpu qspi".split()
    bits = re.findall(r"^BIT done_index=(\d+) c8_bit=(\d+)", (REPORTS/"tb_apb.log").read_text(), re.M)
    if len(bits) != 15 or any(int(i)!=idx or decode(1<<int(b))["errors"] != [order[idx]]
                              for idx,(i,b) in enumerate(bits)):
        raise RuntimeError("decoder and IP bit sweep disagree")
    snapshots = dict((k,(decode(int(x,16)),decode(int(y,16)))) for k,x,y in
                     re.findall(r"^APB (K\d+) RUN x=(\w+) y=(\w+)", (REPORTS/"tb_lock.log").read_text(), re.M))
    if (snapshots["K00"] != (decode(1),decode(3)) or snapshots["K12"] != (decode(1),decode(33))
            or not decode(3)["timeout"] or not decode(1)["done"] or decode(0)["done"]
            or not decode(1<<17)["reserved"]):
        raise RuntimeError("unexpected APB diagnostic snapshot")
    print("C8 decoder checked against APB and boot logs")
