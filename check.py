"""Offline review of supplied HKSR3101 evidence. Python 3.6+ stdlib. No HDL execution."""
import sys, csv, re, hashlib
from pathlib import Path
from decimal import Decimal

ROOT = Path(__file__).resolve().parent
E = ROOT / 'evidence'

def require(test, message):
    if not test:
        raise ValueError(message)

def verify_files():
    entries = (ROOT/'SHA256SUMS').read_text(encoding='utf8').splitlines()
    for line in entries:
        digest, name = line.split('  ', 1)
        file = (ROOT/name).resolve()
        require(ROOT in file.parents, 'unsafe path')
        require(hashlib.sha256(file.read_bytes()).hexdigest()==digest, 'changed: '+name)
    require(len(entries)>=20, 'short manifest')
    print('Files checked:',len(entries))

def logcheck():
    specs = {'tb':'L00-36','tb_restart':'R00-14','tb_photo':'P00-12','tb_lane':'S00-08',
        'tb_short':'S09-09','tb_top':'T00-08','tb_fast_top':'T09-09','tb_lock':'K00-12',
        'tb_apb':'A00-09','tb_status':'B00-09','tb_cpu':'D00-07','tb_old_timeout':'O00-00',
        'tb_leaf':'C00-09'}
    total=0
    for name,key in specs.items():
        data=(E/(name+'.log')).read_text(encoding='utf8')
        observed=re.findall(r'^PASS ([A-Z]\d\d) ',data,re.M)
        want=[key[0]+('%02d'%n) for n in range(int(key[1:3]),int(key[4:])+1)
              if not (key[0]=='L' and n==32)]
        require(observed==want and not re.search(r'^(FAIL|FATAL|ERROR)',data,re.M),name)
        total+=len(want)
    require(total==136,'test count')
    print('Archive: 13 logs, 136 expected PASS records (including negative tests).')

def step(q):
    return ((q<<1)&0xffffffff) ^ (0x04c11db7 if q&0x80000000 else 0)

def replay(rows):
    # Two 5-bit mock chains only. A missing capture does not advance the PRPG.
    a=b=misr=0
    q=0x1aceb00c
    for r in rows:
        if r['leaf_se']=='1':
            if int(r['pattern'])!=0:
                for _ in range(32):
                    misr=step(misr)
                misr ^= (a>>4) | ((b>>4)<<1)
            a=((a<<1)&31) | ((q^(q>>11))&1)
            b=((b<<1)&31) | (((q>>7)^(q>>18))&1)
            q=step(q)
        else:
            feedback=((a>>4)^(a>>2)^b)&1
            a,b=(((a<<1)|feedback)&31)^(((b<<3)&31)|(b>>2)), ((b>>1)|((b&1)<<4))^(a|5)
    return misr

def read_vcd():
    # Parse the named signals in this Icarus dump, in picoseconds.
    ids={}; stack=[]; values={}; history={}; edges=[]; timescale=False
    wanted={'lane_edges','ist_sig_x_o','ist_sig_y_o','ist_run_o','ist_mbist_done',
        'ist_done_reset_n_mon','ist_cause_o','ist_fail_o','pll_lked_Z','pll_pd_mon',
        'ist_restored_i','lbist_capture_cmd','ist_rst_release_req_o','core_n',
        'leaf_cases.drop_y','leaf_cases.leaf_se'}
    with (E/'leaf.vcd').open(encoding='ascii') as f:
        for line in f:
            w=line.split()
            if not w: continue
            if w[0]=='1ps': timescale=True
            if w[0]=='$scope': stack.append(w[2])
            if w[0]=='$upscope': stack.pop()
            if w[0]=='$var' and stack[:2]==['tb_leaf','boot']:
                name='.'.join(stack[2:]+[w[4]])
                if name in wanted:
                    ids[w[3]]=name; history[name]=[]
            if w[0]=='$enddefinitions': break
        require(timescale and set(history)==wanted,'wrong VCD scope/timebase')
        now=0
        for line in f:
            line=line.strip()
            if not line or line[0]=='$': continue
            if line[0]=='#':
                now=int(line[1:]); continue
            if line[0]=='b': bits, sym=line[1:].split()
            elif line[0] in '01xz': bits,sym=line[0],line[1:]
            else: continue
            if sym not in ids: continue
            name=ids[sym]
            new=None if any(c in bits for c in 'xz') else int(bits,2)
            old=values.get(name)
            if name=='lane_edges' and old is not None and new is not None and old!=new:
                require(old==0 or new==0,'overlapping clocks')
                require((old or new) in (1,2),'both sides pulsed')
                if new:
                    lane=new-1
                    edges.append((now,lane,(values['leaf_cases.leaf_se']>>lane)&1))
                else: require(edges and now-edges[-1][0]==12500,'pulse width')
            values[name]=new
            history[name].append((now,new))
    return edges,history

def check():
    verify_files()
    logcheck()
    edges,h=read_vcd()
    with (E/'leaf_edges.csv').open(encoding='utf8',newline='') as f:
        data=[r for r in csv.DictReader(f) if r['case'] in ('C00','C05')]
    expected=[(int(Decimal(r['time_ns'])*1000),int(r['lane']),int(r['leaf_se'])) for r in data]
    require(edges==expected,'VCD / CSV edge disagreement')
    def value(name,t):
        return next(v for n,v in reversed(h[name]) if n<=t)
    for case in ('C00','C05'):
        rows=[r for r in data if r['case']==case]
        start=int(Decimal(rows[0]['time_ns'])*1000)-18*25000
        stop=start+(3290 if case=='C00' else 2090)*25000
        def at(name,tick):
            return value(name,start+tick*25000)
        for j in range(2):
            lane=[r for r in rows if int(r['lane'])==j]
            base=(18,1056)[j]
            schedule=[]
            for p in range(128):
                for b in range(5): schedule.append((base+p*8+b,p,b,1))
                if not (case=='C05' and j==1 and p==0): schedule.append((base+p*8+6,p,0,0))
            for b in range(5): schedule.append((base+1024+b,127,b,1))
            for r in lane:
                require(int(Decimal(r['time_ns'])*1000)==start+int(r['tick'])*25000,'SYS40 timing')
                require(int(r['shift_cmd'])==int(r['leaf_se'])==1-int(r['capture_cmd']),'SE command')
            require(schedule==[tuple(int(r[k]) for k in ('tick','pattern','bit','leaf_se')) for r in lane],
                    'bad schedule '+case)
            sig=replay(lane)
            require(value(('ist_sig_x_o','ist_sig_y_o')[j],stop)==sig,'signature mismatch '+case)
            require((sig==0x2c3964e7)==(case=='C00' or j==0),'wrong result')
            print('%s %s: shift=645 capture=%d MISR=%08X'%(case,'XY'[j],len(lane)-645,sig))
        if case=='C00':
            require(at('ist_mbist_done',2091)==0 and at('ist_mbist_done',2092)==1,'completion')
            require([at('ist_done_reset_n_mon',t) for t in range(2095,2102)]==[1,0,0,0,0,0,1],'pulse')
            require(at('ist_run_o',3290)==1,'RUN')
        else:
            t=start+1062*25000
            require(value('leaf_cases.drop_y',t-1)==1 and value('lbist_capture_cmd',t-1)==2
                    and value('lane_edges',t)==0,'C05 fault not present')
            require(at('ist_cause_o',2090)==7 and at('ist_fail_o',2090)==1 and
                    at('ist_run_o',2090)==at('ist_mbist_done',2090)==0,'C05 startup protection')
        print(case,'observed transitions (tick, value), first 6 per signal:')
        for name in ('pll_lked_Z','ist_restored_i','ist_mbist_done','ist_done_reset_n_mon',
                     'pll_pd_mon','core_n','ist_run_o','ist_fail_o','ist_cause_o'):
            print(' ',name,[(int((n-start)//25000),v) for n,v in h[name] if start<n<=stop and v is not None][:6])
    print('PASS: archived evidence and mock-chain replay only. No RTL simulation performed.')

if __name__=='__main__':
    try:
        if len(sys.argv)==2 and sys.argv[1] in ('1','2','3','4'):
            doc=next((ROOT/'txt').glob('0'+sys.argv[1]+'_*.txt'))
            print(doc.read_text(encoding='utf8'))
        elif len(sys.argv)==1: check()
        else: raise ValueError('Usage: python3 check.py [1-4]')
    except Exception as exc:
        print('FAIL:',repr(exc),file=sys.stderr)
        sys.exit(1)
