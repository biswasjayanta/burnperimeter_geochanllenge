"""Training labels for the final Zr random forest, written once as GeoTIFFs on each fire's 20 m grid.
Values: 1 = burned, 0 = unburned, 255 = not used.

Pine Gulch (MTBS thematic severity, resampled to the 20 m composite grid with the majority rule):
  burned = MTBS 2-4; unburned = MTBS 1, or MTBS 0 more than 500 m from any mapped class.
First Point (PROVISIONAL - no official perimeter exists yet):
  1. self-calibrating combo score (RBR + dNBR2 z-scores against a 0.5-3 km ring) on the First Point scene
  2. outer perimeter = patches touching 1 km around the reported origin (27.09 N, 80.87 W),
     grouped at 60 m, thresholds k_core 5 / k_low 1.5
  3. burned = score >= 5 and >= 40 m inside that perimeter; unburned = > 1 km outside it and score < 2
No information from Pine Gulch is used for the First Point labels.
Water (MNDWI > 0.3 on either date) and no-data pixels are never labelled."""
import sys, numpy as np, rasterio, geopandas as gpd
from rasterio.features import shapes
from shapely.geometry import shape
from scipy import ndimage as ndi
sys.path.insert(0, "/home/claude/lofo")
C = "/home/claude/lofo/cache/"; OUT = "/home/claude/envi_tool/training_data/"; PX = 20.0
from consts import SC

def write(arr, ref, path, desc):
    with rasterio.open(ref) as ds: prof = ds.profile
    prof.update(count=1, dtype="uint8", nodata=255, compress="deflate")
    with rasterio.open(path, "w", **prof) as d:
        d.write(arr.astype("uint8"), 1); d.set_band_description(1, desc)

# Pine Gulch
s = np.load(C+"PG_mtbs.npy"); land = np.load(C+"PG_valid.npy") & ~np.load(C+"PG_water.npy") & (s != 255)
far = ndi.distance_transform_edt(~((s >= 1) & (s <= 6))) * PX > 500
lab = np.full(s.shape, 255, np.uint8)
lab[((s == 1) | ((s == 0) & far)) & land] = 0; lab[(s >= 2) & (s <= 4) & land] = 1
write(lab, SC["PG"][0], OUT+"PineGulch_labels_20m.tif", "1 burned 0 unburned 255 unused (MTBS 2-4 vs 0/1)")
print("Pine Gulch  burned", int((lab == 1).sum()), " unburned", int((lab == 0).sum()))

# First Point (provisional)
land = np.load(C+"FP_valid.npy") & ~np.load(C+"FP_water.npy"); sc = np.load(C+"FP_selfcal.npy")
outer = np.load(C+"FP_seeded.npz")["self-cal_combo_5/1.5|3"]
lab = np.full(sc.shape, 255, np.uint8)
lab[(ndi.distance_transform_edt(~outer) * PX > 1000) & (sc < 2) & land] = 0
lab[(ndi.distance_transform_edt(outer) * PX >= 40) & (sc >= 5) & land] = 1
write(lab, SC["FP"][0], OUT+"FirstPoint_labels_20m_provisional.tif", "1 burned 0 unburned 255 unused (PROVISIONAL, self-cal)")
print("First Point burned", int((lab == 1).sum()), " unburned", int((lab == 0).sum()))
with rasterio.open(SC["FP"][0]) as ds: T, crs = ds.transform, ds.crs
g = [shape(p) for p, v in shapes(outer.astype("uint8"), outer, transform=T)]
gpd.GeoDataFrame({"source": ["self-cal 5/1.5 seeded at reported origin (provisional)"]},
                 geometry=[gpd.GeoSeries(g).union_all()], crs=crs).to_file(OUT+"FirstPoint_provisional_perimeter.gpkg")

# ---------------------------------------------------------------------------------------------------
# First Point from NV5's boundary (kickoff deck, slide "The What"), georeferenced to the S2 grid by image
# matching (lofo_experiment). 3,527 ha vs 8,612 ac (3,485 ha) reported. Used for the final model.
#   burned   = all land >= 40 m inside the boundary (rule B, 11 Dec). An extra "offset dNBR >= 0.1" filter
#              kept only 35 % of the interior - a lakebed marsh burn barely changes dNBR weeks later - and the
#              model then mapped 0.05x of the fire; rule B is best on every test (lofo_experiment\fp_label_rules.py)
#   unburned = land > 500 m outside the boundary with offset dNBR < 0.1 ("calm" land: harvested farmland
#              is left out - as unburned examples it taught the model that large change means "not fire")
ref = np.load(C+"FP_nv5_ref.npy"); land = np.load(C+"FP_valid.npy") & ~np.load(C+"FP_water.npy")
d = np.load(C+"FP_dnbr.npy"); far = ndi.distance_transform_edt(~ref) * PX > 500
od = d - np.median(d[land & far])
lab = np.full(ref.shape, 255, np.uint8)
lab[land & far & (od < 0.1)] = 0
lab[land & (ndi.distance_transform_edt(ref) * PX >= 40)] = 1
write(lab, SC["FP"][0], OUT+"FirstPoint_labels_20m_nv5.tif", "1 burned 0 unburned 255 unused (NV5 slide boundary, all interior >= 40 m)")
print("First Point (NV5 boundary) burned", int((lab == 1).sum()), " unburned", int((lab == 0).sum()))
