import json

import numpy as np
from scipy.optimize import least_squares

from calibrate import f0, fit, pack, pairs, pixel_residual, splits
from settings import work as root


def select(data, keep):
    l,r,m,keys,_=data
    selected=keys[keep]
    unique, row_ids, counts=np.unique(selected,return_inverse=True, return_counts=True)
    return l[keep],r[keep],m[keep],selected,counts[row_ids]**-.5

diagnostics={}
for sector, split in splits.items():
    held=set(split['held_out'])
    training=[p for p in pairs if p[0] not in held and p[1] not in held]
    seed=pack(training,max_rows=128)
    init=abs(pixel_residual(seed,f0,0))
    moves=np.linalg.norm(seed[0]-seed[1],axis=1)
    keep=(init<4)&(moves>3)
    selected=select(seed,keep)
    initial_model=fit(selected,'radial')
    profile=[]
    for f in (f0*.7,f0*.85,f0,f0*1.15,f0*1.30):
        weights=seed[4]/np.median(seed[4])
        def solve(q):
            return pixel_residual(seed,f,q[0])*weights
        solution=least_squares(solve,[0.],bounds=([-.3],[.3]),loss='cauchy',f_scale=2,ftol=2e-7,max_nfev=40)
        profile.append([float(f),float(solution.x[0]),float(solution.cost)])
    leave_out=[]
    for start in (0,60,120,180,240,300):
        angle=split['angles_degrees']
        subset=[p for p in training if (angle[p[0]]-start)%360>=60 and (angle[p[1]]-start)%360>=60]
        data=pack(subset,max_rows=128)
        good=(abs(pixel_residual(data,f0,0))<4)&(np.linalg.norm(data[0]-data[1],axis=1)>3)
        leave_out.append([start,len(subset),int(np.sum(good)),fit(select(data,good),'radial')])
    diagnostics[sector]={"gated_training_rows":int(np.sum(keep)),"gated_fit":initial_model,
                         "fixed_f_profile":profile,"gated_leave_60_out":leave_out}
    print(sector,diagnostics[sector],flush=True)
(root/'sensitivity.json').write_text(json.dumps(diagnostics,indent=2)+'\n')
