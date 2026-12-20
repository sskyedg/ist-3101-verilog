"""Independent arithmetic for the example ONLY. Never a source of silicon signatures."""
def step(q):
    return ((q*2)&0xffffffff) ^ (0x04c11db7 if q>>31 else 0)

def model(x=0,y=0):
    seed=0x1aceb00c
    misr=0
    trace=[]
    for p in range(129):
        for j in range(5):
            out=(x>>4)+2*(y>>4)
            if p:
                for _ in range(32):
                    misr=step(misr)
                misr^=out
            s=[((seed>>i)^(seed>>(i+11)))&1 for i in (0,7)]
            x=(2*x+s[0])%32
            y=(2*y+s[1])%32
            seed=step(seed)
        trace.append(misr)
        if p<128:
            fb=((x>>4)^(x>>2)^y)&1
            x,y=((2*x+fb)%32)^((y*8+y//4)%32), (y//2+(y%2)*16)^(x|5)
    return trace
if __name__=='__main__':
    print('%08x' % model()[-1])
    assert model()==model(31,23)



