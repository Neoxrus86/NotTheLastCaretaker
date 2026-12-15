"""Compare recorded Night movement without opening game files or network connections."""
from __future__ import annotations

import argparse
from datetime import datetime
from itertools import permutations
from pathlib import Path
import re

import numpy as np


LAGS = range(-250, 251, 10)
MAX_GAP = 0.35
NIGHT = "DA_SwarmTemplate_Night"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def assignment(cost):
    """Minimum sum bijection for a square cost matrix, using Hungarian potentials."""
    n = len(cost)
    require(cost.shape == (n, n) and np.isfinite(cost).all(), "Bad assignment matrix")
    a = cost.tolist()
    u, v, p, way = ([0] * (n+1) for _ in range(4))
    for i in range(1, n+1):
        p[0] = i
        j = 0
        used = [False] * (n+1)
        best = [float("inf")] * (n+1)
        while True:
            used[j] = True
            row = p[j]
            delta = float("inf")
            for k in range(1, n+1):
                if used[k]:
                    continue
                value = a[row-1][k-1] - u[row] - v[k]
                if value < best[k]:
                    best[k], way[k] = value, j
                if best[k] < delta:
                    delta, next_j = best[k], k
            for k in range(n+1):
                if used[k]:
                    u[p[k]] += delta
                    v[k] -= delta
                else:
                    best[k] -= delta
            j = next_j
            if not p[j]:
                break
        while j:
            p[j] = p[way[j]]
            j = way[j]
    return np.argsort(p[1:])


def series(folder, role):
    rows, people = [], []
    text = (folder / (role+".log")).read_text("utf8", errors="replace")
    for line in text.splitlines():
        if "] cohort6 " not in line and "] endo6 " not in line:
            continue
        stamp = (datetime.fromisoformat(line[1:line.index("]")]) - datetime(2000, 1, 1)).total_seconds()
        if "] endo6 " in line:
            fields = line.split("] endo6 ", 1)[1].split()
            if len(fields) == 28:
                people.append([stamp, *map(float, fields[:3])])
            continue
        count, *points = line.split("] cohort6 ", 1)[1].split()
        current = {}
        for point in points:
            slot, x, y, z = point.split(",")
            current[int(slot)] = tuple(map(float,(x,y,z)))
        require(len(current) == int(count) == len(points), "Repeated or missing local key")
        rows.append((stamp, current))
    last = max(i for i, (_, row) in enumerate(rows) if row)
    require(last+1 < len(rows), "Missing terminal empty sample")
    slots = rows[last][1].keys()
    first = last
    while first and rows[first-1][1].keys() == slots:
        first -= 1
    segment = rows[first:last+1]
    times = np.array([stamp for stamp,_ in segment])
    positions = np.array([[row[k] for k in sorted(slots)] for _,row in segment])
    require(len(times) >= 20 and np.isfinite(positions).all(), "Short or incomplete cohort")
    require(np.all((np.diff(times) > 0) & (np.diff(times) <= MAX_GAP)), "Gap in stable block")
    return times, positions, np.asarray(people), rows[last+1][0], text


def interpolate(times, values, at):
    i = np.searchsorted(times, at).clip(1, len(times)-1)
    dt = times[i]-times[i-1]
    require(np.all((dt > 0) & (dt <= MAX_GAP)) and at.min() >= times[0] and at.max() <= times[-1],
            "Insufficient interpolation coverage")
    fraction = ((at-times[i-1])/dt).reshape(-1, *([1]*(values.ndim-1)))
    return values[i-1] + fraction*(values[i]-values[i-1])


def packet_fields(line):
    """Read original TSV and ST7 rows with a trailing connection stamp."""
    return re.sub(r"\t@7[0-9a-f]{16}$", "", line).split("\t")


def wire(folder, n):
    def packets(role):
        for line in (folder / (role+".tsv")).read_text("utf8", errors="replace").splitlines():
            if line.startswith("j\t"):
                yield packet_fields(line)
    replies = [p for p in packets("C") if p[1]=="R" and len(p)==7]
    bound, removed = ({(p[2],p[4],p[5]):i for i,p in enumerate(replies) if p[6]==state}
                      for state in ("bound","removed"))
    deaths = {(p[2],p[4]) for p in packets("H") if p[1]=="D" and p[5]==NIGHT}
    require(len(bound)==n and bound.keys()==removed.keys() and all(bound[k]<removed[k] for k in bound)
            and all((e,k) in deaths for e,k,_ in bound),
            "Inconsistent bound/removal evidence")
    print("Verified bound IDs with matching host D and guest removed", len(bound))


def engine_stats(text):
    totals = []
    for key in ("pre-correction","nearby","distant"):
        matches = re.findall(r"enemy5 guest "+key+
                             r" samples=(\d+) mean=([\d.]+)cm within50=(\d+) max=([\d.]+)cm",text)
        data = np.array(matches, dtype=float)
        require(len(data)>0, "Missing stamped telemetry")
        n, hits = int(data[:,0].sum()), int(data[:,2].sum())
        avg = np.average(data[:,1],weights=data[:,0])
        print(f"  {key:15} samples={n:6} mean={avg:5.1f} within50={hits}/{n} "
              f"({hits/n:.1%}) max={data[:,3].max():.1f}")
        totals.append((n,hits))
    require(np.array_equal(totals[0], np.sum(totals[1:],axis=0)), "Inconsistent distance bins")


def pairwise(h,c):
    return np.linalg.norm(h[:,:,None,:] - c[:,None,:,:],axis=3)


def calibrate(t,x,u,y):
    candidates = []
    for lag in LAGS:
        h = interpolate(t,x,u-lag/1000)
        cost = pairwise(h,y).mean(axis=0)
        order = assignment(cost)
        candidates.append((cost[np.arange(len(order)), order].mean(), abs(lag), lag, order))
    return min(candidates,key=lambda r:r[:3])[2:]


def summary(label,d):
    if d.size:
        median,p95 = np.percentile(d,[50,95])
        print(f"  {label:17} n={d.size:6} mean={d.mean():5.1f} median={median:5.1f} "
              f"p95={p95:5.1f} within50={np.mean(d<=50):6.1%} max={d.max():6.1f}")


def compare(folder):
    t,x,hp,hzero,_ = series(folder,"H")
    u,y,cp,czero,text = series(folder,"C")
    n = x.shape[1]
    require(y.shape[1] == n, "Different stable cohort sizes")
    print("Final cohort", n, "Night")
    wire(folder,n)
    print("In-mod stamped comparisons against the latest host observation, cm")
    engine_stats(text)
    print(f"Stable frames H/C={len(t)}/{len(u)} overlap={min(t[-1],u[-1])-max(t[0],u[0]):.2f}s "
          f"first empty C-H={1000*(czero-hzero):.0f}ms "
          f"empty transition bounds=[{1000*(u[-1]-hzero):.0f},{1000*(czero-t[-1]):.0f}]ms")
    keep = (u>=t[0]+max(LAGS)/1000) & (u<=t[-1]+min(LAGS)/1000)
    u,y = u[keep],y[keep]
    split = len(u)//3
    require(split>=10,"Too few common observations")
    lag, order = calibrate(t,x,u[:split],y[:split])
    # The same frozen permutation, guest frames and distance bins for both offsets.
    u,y = u[split:],y[split:]
    h0 = interpolate(t,x,u)
    player_h = interpolate(hp[:,0],hp[:,1:],u)
    player_c = interpolate(cp[:,0],cp[:,1:],u)
    near = np.minimum(np.linalg.norm(h0-player_h[:,None,:],axis=2),
                      np.linalg.norm(h0-player_c[:,None,:],axis=2)) < 1000
    guessed = assignment(pairwise(interpolate(t,x,u-lag/1000),y).mean(axis=0))
    print(f"Calibration frames={split} frozen guest delay={lag:+d}ms "
          f"held-out frames={len(u)} map agreement={np.sum(order==guessed)}/{n}")
    for shift in dict.fromkeys((0,lag,100,-100)):
        h = interpolate(t,x,u-shift/1000)
        fixed = np.linalg.norm(h-y[:,order],axis=2)
        matrices = pairwise(h,y)
        per_frame = np.array([assignment(d) for d in matrices])
        cloud = matrices[np.arange(len(u))[:,None],np.arange(n),per_frame]
        require(np.all(cloud.sum(axis=1)<=fixed.sum(axis=1)+1e-6),"Nonoptimal frame assignment")
        print(f"Held-out spatial distances at guest delay {shift:+d}ms, cm")
        summary("frozen trajectory",fixed)
        summary("frozen near",fixed[near])
        summary("frozen far",fixed[~near])
        summary("frame set",cloud)
        print(f"  frame assignments different from frozen order={np.sum(per_frame!=order)}/{per_frame.size}")
        # Compare actual track displacement vectors over about half a second.
        j=np.searchsorted(u,u+0.5)
        i=np.flatnonzero(j<len(u))
        j=j[i]
        dh,dc=h[j]-h[i],y[j][:,order]-y[i][:,order]
        mag_h,mag_c=np.linalg.norm(dh,axis=2),np.linalg.norm(dc,axis=2)
        moving=(mag_h>=50)&(mag_c>=50)
        for title,mask in (("all",moving),("near",moving & near[i] & near[j]),
                           ("far",moving & ~near[i] & ~near[j])):
            cosine=(dh*dc).sum(axis=2)[mask]/(mag_h[mask]*mag_c[mask])
            if len(cosine):
                angle=np.degrees(np.arccos(np.clip(cosine,-1,1)))
                print(f"  moving {title:4} n={angle.size} dt={np.median(u[j]-u[i]):.3f}s "
                      f"angle median={np.median(angle):.1f}deg p95={np.percentile(angle,95):.1f}deg "
                      f"within30deg={np.mean(angle<=30):.1%}")


def checks():
    row = "j\tR\tepoch\t9\t2\t1\tbound"
    stamped = row + "\t@7" + "af"*8
    require(packet_fields(row)==packet_fields(stamped)==row.split("\t"), "Wire stamp changed fields")
    require(len(packet_fields(stamped[:-1]))==8, "Malformed stamp was accepted")
    rng=np.random.default_rng(57)
    for n in range(1,8):
        for _ in range(4):
            c=rng.integers(0,11,(n,n))
            best=min(sum(c[i,k] for i,k in enumerate(p)) for p in permutations(range(n)))
            require(c[np.arange(n),assignment(c)].sum()==best, "Hungarian check failed")
    t=np.arange(100)*.08
    u=t[5:-5]
    x=rng.normal(size=(len(t),5,3)).cumsum(axis=0)
    order=np.array([1,4,0,2,3])
    for delay in (0, -120, 90):
        y=interpolate(t,x,u-delay/1000)[:,order]
        lag, found=calibrate(t,x,u,y)
        require(lag==delay and np.array_equal(order[found],np.arange(5)), "Lag or permutation failed")
    print("PASS assignment, interpolation and signed delay checks")


if __name__=="__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("folders",type=Path,nargs="*")
    args=ap.parse_args()
    checks()
    for i,folder in enumerate(args.folders,1):
        print(f"\nRecording {i}")
        compare(folder)
