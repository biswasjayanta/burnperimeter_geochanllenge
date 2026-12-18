"""Python twin of train_final_zr.pro (Zc features, NV5-boundary First Point labels): same Zr features, same labels, same sampling, scikit-learn RF with
ENVI's settings (100 trees, sqrt features, balanced classes). Gives the numbers the ENVI model should
come close to, and a backup model (final_rf_zc.joblib). Features come from lofo_experiment (variants.py)."""
import numpy as np, rasterio, joblib, json
from sklearn.ensemble import RandomForestClassifier
C="/home/claude/lofo/cache/"; T="/home/claude/envi_tool/training_data/"; SEED=20261210
LAB={"PG":T+"PineGulch_labels_20m.tif","FP":T+"FirstPoint_labels_20m_nv5.tif"}
rng=np.random.default_rng(SEED); X=[]; y=[]; F={}
for s in ("PG","FP"):
    f=0.01+0.99*np.load(C+f"{s}_Zc.npy"); f=f.reshape(14,-1).T; F[s]=f   # same [0.01,1] scaling as bs_zr.pro
    l=rasterio.open(LAB[s]).read(1).ravel()
    for c in (0,1):
        w=np.flatnonzero(l==c); w=rng.choice(w,min(10000,len(w)),replace=False)
        X.append(f[w]); y.append(np.full(len(w),c))
X=np.concatenate(X); y=np.concatenate(y).astype(bool)
rf=RandomForestClassifier(100,max_features="sqrt",class_weight="balanced",n_jobs=2,random_state=SEED).fit(X,y)
rep={"n_train":int(len(y)),"n_burned":int(y.sum())}
for s in ("PG","FP"):
    l=rasterio.open(LAB[s]).read(1).ravel(); m=l!=255
    p=rf.predict(F[s][m]); t=l[m]==1
    tp=(p&t).sum(); fp=(p&~t).sum(); fn=(~p&t).sum(); pr=tp/(tp+fp); rc=tp/(tp+fn)
    rep[s]={"precision":round(float(pr),4),"recall":round(float(rc),4),"f1":round(float(2*pr*rc/(pr+rc)),4)}
rep["feature_importance"]=dict(zip(["z_dnbr","z_rdnbr","z_rbr","z_dnbr2","z_dmirbi","z_dndvi","z_dndmi","z_dtcb","z_dtcg","z_dtcw",
    "ctx_z_dnbr","ctx_z_rbr","ctx_z_dnbr2","ctx_z_dndmi"],[round(float(v),3) for v in rf.feature_importances_]))
joblib.dump(rf,"/home/claude/envi_tool/python/final_rf_zc.joblib",compress=3)
json.dump(rep,open("/home/claude/envi_tool/python/final_rf_zc_reference.json","w"),indent=1); print(json.dumps(rep,indent=1))
