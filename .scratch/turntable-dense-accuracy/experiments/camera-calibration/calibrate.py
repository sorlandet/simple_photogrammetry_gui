import json
import sqlite3

import numpy as np
from scipy.optimize import least_squares
from scipy.spatial.transform import Rotation

from settings import project, work as root


def images(path):
    output = {}
    with path.open() as lines:
        for line in lines:
            if not line.strip() or line.startswith("#"):
                continue
            fields = line.split(maxsplit=9)
            output[fields[9].strip()] = (
                Rotation.from_quat(np.array(fields[1:5], float)[[1, 2, 3, 0]]).as_matrix(),
                np.array(fields[5:8], float),
            )
            next(lines)
    return output

poses = images(project / "temp/sparse/0/images.txt")
angles = json.loads((project / "turntable_capture.json").read_text())["angles_degrees"]
names_in_order = sorted(poses)
assert len(angles) == len(names_in_order)
angles_by_name = dict(zip(names_in_order, angles))
splits = {}
for start in (30, 300):
    held_out = [name for name in names_in_order if (angles_by_name[name] - start) % 360 < 50]
    splits[str(start)] = {
        "held_out": held_out,
        "training": [name for name in names_in_order if name not in held_out],
        "angles_degrees": angles_by_name,
    }
cam = next(r.split() for r in (project / "temp/sparse/0/cameras.txt").read_text().splitlines() if r and r[0] != "#")
assert cam[1] == "SIMPLE_PINHOLE"
f0, cx, cy = map(float, cam[4:])
center = np.array([cx, cy])

def essential(first, second):
    r1, t1 = poses[first]
    r2, t2 = poses[second]
    rel_r = r2 @ r1.T
    x, y, z = t2 - rel_r @ t1
    skew = np.array([[0, -z, y], [z, 0, -x], [-y, x, 0]])
    return skew @ rel_r

db = project / "temp/colmap_features/database.db"
with sqlite3.connect(db.as_uri() + "?mode=ro&immutable=1", uri=True) as con:
    names = dict(con.execute("SELECT image_id,name FROM images"))
    xy = {i: np.frombuffer(data, "<f4").reshape(n,c)[:,:2].astype(float)
          for i,n,c,data in con.execute("SELECT image_id,rows,cols,data FROM keypoints")}
    pairs = []
    for pair_id, n, content in con.execute("SELECT pair_id,rows,data FROM two_view_geometries WHERE rows>0"):
        i,j = divmod(pair_id,2147483647)
        first,second = names[i],names[j]
        idx = np.frombuffer(content, "<u4").reshape(n,2)
        pairs.append((first, second, xy[i][idx[:,0]], xy[j][idx[:,1]], essential(first,second)))

def pack(groups, *, max_rows=None):
    rng = np.random.default_rng(4937)
    l, r, matrices, keys, w = [], [], [], [], []
    for first, second, x, y, matrix in groups:
        if max_rows is not None and len(x) > max_rows:
            sel = rng.choice(len(x), max_rows, replace=False)
            x, y = x[sel], y[sel]
        keys.extend([first + " " + second] * len(x))
        l.append(x-center)
        r.append(y-center)
        matrices.append(np.broadcast_to(matrix, (len(x),3,3)))
        w.append(np.full(len(x),len(x)**(-0.5)))
    return np.concatenate(l), np.concatenate(r), np.concatenate(matrices), np.array(keys), np.concatenate(w)

def inverse_radial(pix, focal, k):
    distorted = pix / focal
    squared = (distorted**2).sum(axis=1)
    scale = np.ones(len(pix))
    if k:
        for _ in range(5):
            s2 = scale * scale
            scale -= (scale * (1+k*squared*s2)-1) / (1+3*k*squared*s2)
    point = distorted*scale[:,None]
    r2 = (point**2).sum(axis=1)
    a = 1+k*r2
    # The inverse Jacobian of q -> q(1 + k |q|²), followed by pixel scaling.
    corr = (2*k/(1+3*k*r2))
    return point, a, corr

def pixel_residual(data, f, k):
    l,r,mat,_,_ = data
    p,a,b = inverse_radial(l,f,k)
    q,c,d = inverse_radial(r,f,k)
    x = np.column_stack((p,np.ones(len(p))))
    y = np.column_stack((q,np.ones(len(q))))
    l2 = np.einsum("nij,nj->ni",mat,x)
    l1 = np.einsum("nji,nj->ni",mat,y)
    g1 = (l1[:,:2] - (b*np.sum(p*l1[:,:2],axis=1))[:,None]*p)/a[:,None]
    g2 = (l2[:,:2] - (d*np.sum(q*l2[:,:2],axis=1))[:,None]*q)/c[:,None]
    return (f*np.sum(y*l2,axis=1)) / np.sqrt(np.sum(g1*g1+g2*g2,axis=1)+1e-32)

def fit(data, mode, start=None):
    # Weight each pair equally and use a smooth robust loss in original pixels.
    weights = data[4]/np.median(data[4])
    def unpack(params):
        if mode == 'pinhole':
            return f0*params[0],0.
        if mode == 'radial-fixed-f':
            return f0,params[0]
        return f0*params[0],params[1]
    bounds = {
        'pinhole': ([.7],[1.65]),
        'radial-fixed-f': ([-.3],[.3]),
        'radial': ([.7,-.3],[1.65,.3]),
    }[mode]
    if start is None:
        start = [1.] if mode == 'pinhole' else ([0.] if mode == 'radial-fixed-f' else [1.,0.])
    solution = least_squares(lambda p: pixel_residual(data,*unpack(p))*weights,
                             start, bounds=bounds, loss="cauchy", f_scale=2,
                             ftol=2e-7, max_nfev=60)
    return [*map(float,unpack(solution.x)), float(solution.cost), list(solution.active_mask.astype(int).tolist())]

def metrics(data, f, k):
    error = abs(pixel_residual(data,f,k))
    distance = np.maximum(np.linalg.norm(data[0],axis=1),np.linalg.norm(data[1],axis=1))
    outer = distance >= np.percentile(distance,75)
    per_pair = [np.median(error[data[3]==key]) for key in np.unique(data[3])]
    return {
        "matches":len(error),
        "median_px":float(np.median(error)),
        "p90_px":float(np.percentile(error,90)),
        "within_2px":int(np.sum(error<=2)),
        "median_pair_median_px":float(np.median(per_pair)),
        "outer_median_px":float(np.median(error[outer])),
        "outer_p90_px":float(np.percentile(error[outer],90)),
    }

# Check the pixel-space residual against a direct K^-T E K^-1 pinhole calculation.
example = pack(pairs[:2],max_rows=8)
inv = np.linalg.inv([[f0,0,cx],[0,f0,cy],[0,0,1]])
F = inv.T @ example[2] @ inv
u = np.column_stack((example[0]+center,np.ones(len(F))))
v = np.column_stack((example[1]+center,np.ones(len(F))))
l2 = np.einsum("nij,nj->ni",F,u)
l1 = np.einsum("nji,nj->ni",F,v)
assert np.allclose(pixel_residual(example,f0,0),np.sum(v*l2,axis=1)/np.sqrt(np.sum(l1[:,:2]**2+l2[:,:2]**2,axis=1)))


def main():
    root.mkdir(parents=True, exist_ok=True)
    output = {}
    for name,split in splits.items():
        held, train = set(split['held_out']),set(split['training'])
        a = [p for p in pairs if p[0] in train and p[1] in train]
        b = [p for p in pairs if p[0] in held and p[1] in held]
        assert a and b and held.isdisjoint(train)
        inp,test = pack(a,max_rows=128),pack(b)
        states = {
            'baseline': [f0,0],
            'pinhole': fit(inp,'pinhole'),
            'radial-fixed-f': fit(inp,'radial-fixed-f'),
            'radial': fit(inp,'radial'),
        }
        r95 = np.percentile(np.maximum(np.linalg.norm(inp[0],axis=1),np.linalg.norm(inp[1],axis=1)),95)
        print(name, "training pairs",len(a),"held pairs",len(b), flush=True)
        models = {}
        for key,(f,k,*info) in states.items():
            d = float(k * (r95/f)**2*r95)
            models[key] = {"focal":f,"k":k,"cx":cx,"cy":cy,"fit":info,
                           "radial_effect_px_at_r95":d,"train":metrics(inp,f,k),"test":metrics(test,f,k)}
            print(key, f, k, 'test:',models[key]['test'], flush=True)
        output[name] = {
            "training_pairs":len(a), "held_out_pairs":len(b), "training_r95_px":float(r95),
            "models":models,
        }
        (root/'fits.json').write_text(json.dumps(output,indent=2)+'\n')


if __name__ == "__main__":
    main()
