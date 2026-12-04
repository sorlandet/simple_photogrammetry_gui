"""Compare all candidate clouds in the original RGB coordinate system."""
import json
import os
from pathlib import Path
import sys

import cv2
import numpy as np
from scipy.spatial import cKDTree
from scipy.spatial.transform import Rotation

from settings import project, repo, work

sys.path.insert(0, str(repo / "python"))
from turntable_holdout import _image_rows, _read_cloud, sample_projected_cloud_depth, score_view

fixtures = repo / ".scratch/turntable-dense-accuracy"
previous = os.environ.get("SPG_LENS_PRIOR")
fit = json.loads((work/'fits.json').read_text())
tracks = json.loads((fixtures/'ssr-5-spoke-tracks.json').read_text())['frames']
poses = {}
for _,name,line,_ in _image_rows(project/'temp/sparse/0/images.txt'):
    f = line.split()
    poses[name] = (
        Rotation.from_quat(np.array(f[1:5],float)[[1,2,3,0]]).as_matrix(),
        np.array(f[5:8], float),
    )

def calibration(model, width, height):
    sx,sy=width/1280,height/720
    f,cx,cy,k=[model[key] for key in ['focal','cx','cy','k']]
    matrix=np.array([[f*sx,0,cx*sx-.5],[0,f*sy,cy*sy-.5],[0,0,1.]])
    return matrix,np.array([k,0.,0.,0.,0.])

def forward(model, xyz, size):
    k,dist=calibration(model,*size)
    ratio = xyz[:,:2]/xyz[:,2,None]
    ratio *= 1+dist[0]*np.sum(ratio*ratio,axis=1,keepdims=True)
    return ratio @ k[:2,:2].T+k[:2,2]

def score_polygons(pixels, size, annotations, radius):
    tree=cKDTree(pixels[np.isfinite(pixels).all(axis=1)])
    output={}
    width,height=size
    for name, polygons in annotations.items():
        mask=np.zeros((height,width),np.uint8)
        for polygon in polygons:
            cv2.fillPoly(mask,[np.array(polygon,np.int32)],1)
        y,x=np.nonzero(mask)
        distances,_=tree.query(np.column_stack((x,y)),distance_upper_bound=radius)
        output[name]={"occupied":int(np.isfinite(distances).sum()),"pixels":len(distances)}
    return output

def triangulated_rgb(model, first, second, probes):
    size=(640,360)
    k,dist=calibration(model,*size)
    r1,t1=poses[first]
    r2,t2=poses[second]
    start=np.array([probe['start'] for probe in probes])
    end=np.array([probe['end'] for probe in probes])
    p1=cv2.undistortPoints(start[:,None,:].copy(),k,dist).reshape(-1,2)
    p2=cv2.undistortPoints(end[:,None,:].copy(),k,dist).reshape(-1,2)
    p=cv2.triangulatePoints(np.c_[r1,t1],np.c_[r2,t2],p1.T,p2.T).T
    world=p[:,:3]/p[:,3,None]
    a,b=world@r1.T+t1,world@r2.T+t2
    assert np.all(a[:,2]>0) and np.all(b[:,2]>0)
    reproj=(np.linalg.norm(forward(model,a,size)-start,axis=1)+np.linalg.norm(forward(model,b,size)-end,axis=1))/2
    return start,a[:,2],reproj

def score_cloud(cloud, model, labels, held):
    totals = {name:{"occupied":0,"pixels":0} for name in ['spoke','opening']}
    by_view={}
    for frame, regions in labels['frames'].items():
        assert frame in held
        r,t=poses[frame]
        cam = cloud @ r.T + t
        cam = cam[cam[:,2]>0]
        pixels=forward(model,cam,labels['size'])
        scores=score_polygons(pixels,labels['size'],regions,labels['radius_px'])
        if model['k']==0:
            expected=score_view(cloud,r,t,calibration(model,*labels['size'])[0],labels['size'],regions,labels['radius_px'])
            assert all(s['occupied']==expected[label]['occupied'] and s['pixels']==expected[label]['pixels']
                       for label,s in scores.items())
        by_view[frame]=scores
        for name, stats in scores.items():
            for key,value in stats.items():
                totals[name][key]+=value
    output={"points":len(cloud),"regions":totals,"views":by_view}
    depths, targets, baseline_targets, reprojections = [], [], [], []
    for frame, data in tracks.items():
        if frame not in held or data['target'] not in held:
            continue
        probes=data['probes']
        start,reference,reprojection=triangulated_rgb(model,frame,data['target'],probes)
        r,t=poses[frame]
        cam=cloud@r.T+t
        cam=cam[cam[:,2]>0]
        _,visible=sample_projected_cloud_depth(start,forward(model,cam,(640,360)),cam[:,2],labels['radius_px'])
        depths.extend(visible)
        targets.extend(reference)
        baseline_targets.extend(p["reference_depth"] for p in probes)
        reprojections.extend(reprojection)
    output["tracks"]={"cloud_depth":np.array(depths),"camera_reference":np.array(targets),
                      "original_reference":np.array(baseline_targets),"rgb_reprojection":np.array(reprojections)}
    return output

def summary(result, common):
    tracks=result.pop('tracks')
    depths=tracks['cloud_depth']
    visible=np.isfinite(depths)
    if visible.any():
        result['probes_matched']=int(visible.sum())
        result['median_projected_depth_error_all_visible'] = float(np.nanmedian(abs(depths-tracks['camera_reference'])))
    result['probes_total']=len(visible)
    result['probes_shared']=int(common.sum())
    result['rgb_track_reprojection_median_p90_px']=np.percentile(tracks['rgb_reprojection'],(50,90)).tolist()
    if common.any():
        result['paired_depth_p90_scene_units']=float(np.percentile(abs(depths[common]-tracks['camera_reference'][common]),90))
        result['paired_depth_p90_against_original_pose_calibration']=float(np.percentile(abs(depths[common]-tracks['original_reference'][common]),90))
    return result

if __name__=='__main__':
    all_data={}
    for sector in ('30','300'):
        split=json.loads((work/f'{sector}-baseline'/'split.json').read_text())
        labels=json.loads((fixtures/('ssr-5-sector-annotations.json' if sector=='30' else 'ssr-5-sector-300-annotations.json')).read_text())
        held=set(split['held_out'])
        raw={}
        paths={name:work/f'{sector}-{name}'/'prior4.ply' for name in ['baseline','pinhole','radial','radial-fixed-f']}
        if previous:
            paths['older_baseline']=Path(previous)/('final' if sector=='30' else 'sector-300')/'prior4.ply'
        for name, cloud in paths.items():
            cfg=fit[sector]['models']['baseline' if name=='older_baseline' else name]
            if name!='older_baseline':
                candidate=json.loads((cloud.parent/'split.json').read_text())
                assert candidate==split
            raw[name]=score_cloud(_read_cloud(cloud),cfg,labels,held)
        common=np.logical_and.reduce([np.isfinite(raw[name]['tracks']['cloud_depth'])
                                     for name in ('baseline','pinhole','radial','radial-fixed-f')])
        all_data[sector]={name:summary(result, common & np.isfinite(result['tracks']['cloud_depth']))
                          for name,result in raw.items()}
        for name,r in all_data[sector].items():
            print(sector,name,r['points'],r['regions'],r['probes_matched'],r.get('paired_depth_p90_scene_units'),r['rgb_track_reprojection_median_p90_px'])
    (work/'dense-results.json').write_text(json.dumps(all_data,indent=2)+'\n')
