from concurrent.futures import ThreadPoolExecutor, as_completed
import json
import os
from pathlib import Path
import subprocess
import sys

import cv2
import numpy as np
cv2.setNumThreads(1)

from settings import project, repo, work

sys.path.insert(0, str(repo / "python"))
from turntable_holdout import prepare_holdout
from turntable_free_space import depth_view_ids

tools = Path(os.environ.get("SPG_OPENMVS_BIN",
               Path.home() / "Library/Application Support/simple_photogrammetry_gui/bin/OpenMVS"))
fit = json.loads((work/"fits.json").read_text())

def remap_run(run, f, cx, cy, k):
    width,height=1280,720
    camera=np.array([[f,0,cx-.5],[0,f,cy-.5],[0,0,1.]])
    if k:
        map1,map2=cv2.initUndistortRectifyMap(camera,np.array([k,0.,0.,0.,0.]),None,camera,
                                            (width,height),cv2.CV_32FC1)
        for folder, mode, method in [
            ('dense/images',cv2.IMREAD_COLOR,cv2.INTER_LINEAR),
            ('openmvs_masks',cv2.IMREAD_GRAYSCALE,cv2.INTER_NEAREST),
        ]:
            files=list((run/folder).glob('*.png'))
            assert files
            for file in files:
                raw=cv2.imread(str(file),mode)
                assert raw is not None and raw.shape[:2]==(height,width)
                transformed=cv2.remap(raw,map1,map2,method,borderMode=cv2.BORDER_CONSTANT)
                assert file.is_symlink()
                file.unlink()
                assert cv2.imwrite(str(file),transformed)
                if mode==cv2.IMREAD_GRAYSCALE:
                    assert set(np.unique(transformed)).issubset({0,255})
    (run/'dense/sparse/cameras.txt').write_text(f'1 SIMPLE_PINHOLE {width} {height} {f:.12g} {cx:.12g} {cy:.12g}\n')

def execute(run, log, tool, *args):
    with (run/log).open('wb') as records:
        subprocess.run([str(tools/tool), *map(str,args)],cwd=run,stdout=records,stderr=subprocess.STDOUT,check=True)

def branch(sector, name):
    run = work/f'{sector}-{name}'
    cfg = fit[sector]['models'][name]
    if (run/'lens.json').exists():
        split=json.loads((run/'split.json').read_text())
        assert cfg==json.loads((run/'lens.json').read_text())
    else:
        split=prepare_holdout(project,run,int(sector),50)
        remap_run(run,cfg['focal'],cfg['cx'],cfg['cy'],cfg['k'])
        (run/'lens.json').write_text(json.dumps(cfg)+'\n')
    print(run.name, 'starting',len(split['training']),flush=True)
    if not (run/'model_colmap.mvs').exists():
        execute(run,'import.log','InterfaceCOLMAP','--working-folder',run/'dense',
                '--input-file',run/'dense','--output-file',run/'model_colmap.mvs')
    common = ['--input-file','model_colmap.mvs','--working-folder',run,
              '--max-resolution','1024','--roi-border','10','--mask-path','openmvs_masks',
              '--ignore-mask-label','0','--view-neighbors-file','turntable_neighbors.txt',
              '--gpu-device','cpu','--max-threads','8']
    if len(list(run.glob('depth*.dmap'))) != len(split['training']):
        execute(run,'maps.log','DensifyPointCloud',*common,'--output-file','maps.mvs','--fusion-mode','1')
    maps=list(run.glob('depth*.dmap'))
    assert len(maps)==len(split['training']), (run.name,len(maps),len(split['training']))
    expected = {int(Path(name).stem.split('_')[1]) for name in split['training']}
    headers = [depth_view_ids(file.read_bytes()) for file in maps]
    assert {ids[0] for ids in headers} == expected, run.name
    assert all(set(ids) <= expected for ids in headers), run.name
    if not (run/'prior4.ply').exists():
        execute(run,'fusion.log','DensifyPointCloud',*common,'--output-file','prior4.ply',
                '--geometric-iters','0','--postprocess-dmaps','0','--fusion-prior-weight','4')
    assert (run/'prior4.ply').stat().st_size>0
    print(run.name, 'done',len(maps),'depth maps',flush=True)
    return run

if __name__=='__main__':
    names = sys.argv[1:] or ['baseline', 'pinhole', 'radial-fixed-f', 'radial']
    combinations = [(sector, name) for name in names for sector in fit]
    with ThreadPoolExecutor(max_workers=2) as pool:
        tasks={pool.submit(branch,*job): job for job in combinations}
        for future in as_completed(tasks):
            try:
                future.result()
            except Exception as failure:
                print(tasks[future], type(failure).__name__, failure, flush=True)
                for task in tasks:
                    task.cancel()
                raise
