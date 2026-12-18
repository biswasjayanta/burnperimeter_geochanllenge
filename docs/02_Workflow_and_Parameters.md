# Workflow and Parameters

*ASPRS UNC Charlotte Student Chapter · ASPRS 2026 GeoChallenge*

This document describes every processing step and every parameter of the Burn Perimeter workflow, with its default value and the reason for it. Assumptions and limitations are collected in `05_Assumptions_and_Limitations.md`.

## Overview

```
 fire point + dates ──► [1] Download Sentinel-2 ──► pre.tif, post.tif (7 bands, 20 m, same grid)
                                                        │
                                                        ▼
                         [2] Change features (Zc) ──► 14 scene-normalised features
                                                        │
                                                        ▼
                         [3] Random forest (ENVI) ──► burned / unburned per pixel
                                                        │
                                                        ▼
                         [4] Clean-up + fire selection at the fire point
                                                        │
                                                        ▼
                         [5] Perimeter + burn scar ──► perimeter.shp, burn_scar.shp
                                                        │
                         [6] Second opinion (no training) and warnings ──► summary.txt
                         [7] Optional accuracy check vs reference ──► accuracy.txt
```

Steps 1 and 2–7 are two ENVI tasks, each with a Toolbox dialog:

| Task | Toolbox name | IDL routine | Source |
| --- | --- | --- | --- |
| `BurnPerimeterDownloadS2` | Download Sentinel-2 pre- and post-fire images | `bs_s2_download` | `idl\bs_s2download.pro` + `s2_burn_composite.py` |
| `BurnPerimeter` | Burn Perimeter (random forest) | `burnperimeter` | `idl\burnperimeter.pro`, `idl\bs_zr.pro`, `bs_core.pro`, `bs_envi.pro` |

Both can also be called from IDL, for example `task = ENVITask('BurnPerimeter')`.

## Step 1. Image acquisition (download tool)

**Source:** Sentinel-2 Level-2A surface reflectance, Microsoft Planetary Computer STAC catalogue (`sentinel-2-l2a` collection).

**Processing (in `s2_burn_composite.py`):**

1. Search scenes that intersect the area of interest in each date window. Cloud cover is measured inside the AOI from the SCL layer. If at least 3 cloud-free acquisition days exist, only those are used; otherwise every day under the cloud limit is used, and the log warns when fewer than 3 remain.
2. Mask each scene with the Scene Classification Layer (SCL). Masked classes: 0 no data, 1 saturated or defective, 8 cloud medium probability, 9 cloud high probability, 10 thin cirrus; plus 11 snow/ice when *Mask snow* is set. Dark burned ground is labelled SCL 2 ("dark area") by ESA and is deliberately kept.
3. Remove the +1000 digital-number offset that ESA added from processing baseline 04.00 (25 January 2022), then scale to 0–1 reflectance. This makes 2020 and 2026 imagery directly comparable.
4. Take the per-pixel median of the clear observations in each window.
5. Write both composites on one 20 m grid in the UTM zone of the AOI centre.

**Output bands, in order:** B2 (blue), B3 (green), B4 (red), B8 (NIR), B8A (narrow NIR), B11 (SWIR 1), B12 (SWIR 2).

**Date windows:** pre-fire = the *pre days* before the fire start date; post-fire = the *post days* after the containment date. Any window boundary can be set explicitly. If a window contains no usable scene, it is widened by 30 days (pre: earlier start; post: later end), at most twice.

### Parameters: `BurnPerimeterDownloadS2`

| Parameter | Dialog label | Type | Default | Notes |
| --- | --- | --- | --- | --- |
| `INPUT_AOI` | Area of interest (optional) | vector | none | Polygon covering the fire plus 5–10 km of unburned land. Unburned land is needed to normalise the features (step 2). |
| `FIRE_LON`, `FIRE_LAT` | Fire location | decimal degrees, WGS84 | none | Centre of the square AOI when no AOI is given; passed on to Burn Perimeter. |
| `AOI_SIZE_KM` | AOI size (km, square) | number | 30 | Side of the square around the fire location. |
| `FIRE_START_DATE` | Fire start date | YYYY-MM-DD | none | Pre-fire window ends the day before. |
| `FIRE_END_DATE` | Fire end / containment date | YYYY-MM-DD | start date | Post-fire window starts the day after. Use the containment date. |
| `PRE_DAYS` | Pre-fire window (days) | integer | 30 | |
| `POST_DAYS` | Post-fire window (days) | integer | 30 | Keep short where vegetation recovers quickly (grass, marsh). |
| `PRE_START`, `PRE_END`, `POST_START`, `POST_END` | explicit windows | YYYY-MM-DD | none | Override the automatic windows. |
| `MAX_CLOUD` | Maximum cloud (%) | number | 10 | Scene-level cloud cover limit. |
| `MASK_SNOW` | Mask snow | yes/no | no | Use for mountains in spring. |
| `PYTHON_EXE` | Python executable | path | automatic | Leave empty; see *Python handling* below. |
| `INSTALL_PACKAGES` | Install missing Python packages | yes/no | yes | Allows the one-time package install. |
| `SCRIPT_PATH` | Download script | path | installed copy | `s2_burn_composite.py` |
| `OUTPUT_DIRECTORY` | Output folder | folder | new folder in ENVI's output directory | |

**Outputs:** `pre_S2L2A_<start>_<end>_median_20m.tif`, `post_S2L2A_<start>_<end>_median_20m.tif`, and for each a `_scenes.csv` (scenes found and used), `_metadata.json` and `_validcount.tif` (clear observations per pixel); plus `download_pre.log`, `download_post.log` and `download_summary.txt`.

**Python handling.** The download step runs `s2_burn_composite.py` in Python 3 with `pystac-client`, `planetary-computer`, `odc-stac`, `rioxarray`, `geopandas`, `dask` and `rasterio`. The tool tests candidate Pythons in this order and uses the first that imports all seven packages: the dialog field; the `BURNPERIMETER_PYTHON` environment variable; the one used last time (`%LOCALAPPDATA%\BurnPerimeter\python_path.txt`); the tool's own environment; Anaconda, Miniconda, Miniforge and Mambaforge installs and their environments; python.org installs; `where python`; the `py -3` launcher. The Microsoft Store alias is skipped. If none has the packages, a private environment is created at `%LOCALAPPDATA%\BurnPerimeter\pyenv` and the packages are installed with pip. If no Python 3 exists, the tool stops with installation instructions.

## Step 2. Change features (Zc)

The classifier does not see raw reflectance. It sees how unusual each pixel's change is relative to the rest of the same scene. This is what lets one model work in a Colorado mountain shrubland and a Florida lakeshore marsh.

1. **Masks.** Valid = finite, positive reflectance in all 7 bands of both images. Water = MNDWI = (B3 − B11) / (B3 + B11) > 0.3 on either date. Land = valid and not water.
2. **Ten change indices** (pre minus post unless noted):

   | Feature | Index | Bands |
   | --- | --- | --- |
   | `z_dnbr` | dNBR; NBR = (B8A − B12) / (B8A + B12) | B8A, B12 |
   | `z_rdnbr` | RdNBR, dNBR relativized by pre-fire NBR (Miller and Thode 2007) | B8A, B12 |
   | `z_rbr` | RBR, relativized burn ratio (Parks et al. 2014) | B8A, B12 |
   | `z_dnbr2` | dNBR2; NBR2 = (B11 − B12) / (B11 + B12) | B11, B12 |
   | `z_dmirbi` | dMIRBI; MIRBI = 10·B12 − 9.8·B11 + 2 | B11, B12 |
   | `z_dndvi` | dNDVI; NDVI = (B8 − B4) / (B8 + B4) | B4, B8 |
   | `z_dndmi` | dNDMI; NDMI = (B8A − B11) / (B8A + B11) | B8A, B11 |
   | `z_dtcb`, `z_dtcg`, `z_dtcw` | change in tasseled-cap brightness, greenness, wetness (Crist 1985 coefficients) | B2, B3, B4, B8A, B11, B12 |

3. **Robust z-score against the scene.** Each index is standardised with the median and the robust spread (σ = 1.4826 × median absolute deviation) of all land pixels in the scene: z = (x − median) / σ. A value of 5 means "five spreads above this landscape's typical change", regardless of climate, season or sensor calibration.
4. **Spatial context.** The 5 × 5 pixel (100 m) mean of `z_dnbr`, `z_rbr`, `z_dnbr2` and `z_dndmi` is added as four more features (`ctx_z_*`), favouring coherent burned patches over speckle. Total: 14 features.
5. **Scaling for ENVI.** z is clipped to [−5, 25] and mapped linearly to [0.01, 1]. ENVI's machine-learning classifier treats a band value of exactly 0 as no data, so 0 is never produced.

**Intermediate outputs:** `features_Zc.dat` (14 bands), `mask.dat` (0 no data, 1 land, 2 water), `dnbr_rbr.dat` (raw dNBR, RBR, dNBR2), `zscore_combo.dat` (second-opinion index), `features_Zc_info.txt`.

**Input scaling.** 0–1 reflectance is used as is. 0–10,000 integers are detected and divided by 10,000. `BOA_OFFSET` = 1000 is needed only for raw, non-harmonised L2A from processing baseline 04.00 onward; the download tool already removes the offset.

## Step 3. Random-forest classification

| Setting | Value |
| --- | --- |
| Classifier | ENVI `TrainRandomForest` / `MachineLearningClassification` |
| Trees | 100 |
| Class balance | balanced |
| Training sample | per fire: 10,000 burned + 10,000 unburned random pixels (seed 20261210) + up to 1,500 hard negatives |
| Training fires | 81 US wildfires from the WFIGS interagency perimeters (2020–2025, 1,000–150,000 acres, 14 fire-regime regions); 19 more held out for validation |
| Training set | 803,942 burned, 810,000 unburned, 118,747 hard-negative pixels |
| Decision rule | the forest's class map (probability > 0.5) |
| Model file | `burnperimeter_model_RF.json` (installed in `custom_code`; built by `train_final_hnm.pro`, 357 MB) |

Training labels (`fire_dataset\labels_hnm1500\`):

| Label | Rule |
| --- | --- |
| Burned | All land at least 40 m inside the WFIGS perimeter |
| Unburned | Land more than 500 m outside the perimeter with offset dNBR < 0.1 (calm land) |
| Hard negative (unburned) | Land more than 1 km outside any fire in the set that a model trained on the other fires called burned (P ≥ 0.5; 5-fold cross-validation grouped by fire); up to 1,500 per fire, chosen at random |

Why hard negatives: random unburned samples rarely include harvested fields, flooded fields or other strong non-fire change, so a model trained only on them marked 7.5 % of the land outside the fires as burned (median of the validation fires). With hard negatives this fell to 1.8 %, and the validation perimeter IoU rose from 0.746 to 0.771. The count (500–2,500 per fire), the threshold (0.30–0.55) and the grouping gap (60–400 m) were all chosen on the 19 validation fires (`rf100_model\experiments\`).

The model can be replaced with `MODEL_URI` (any ENVI machine-learning `.json` trained on the same 14 features).

## Step 4. Clean-up and fire selection

Applied to the classification (and, with other thresholds, to the second opinion in step 6):

| Operation | Parameter | Purpose |
| --- | --- | --- |
| Majority filter | 3 × 3 pixels | Remove single-pixel noise |
| Morphological closing | 20 m | Join pixels split by roads and narrow gaps |
| Water removal | MNDWI mask | Lakes and rivers cannot burn |
| Small-patch removal | < 0.5 ha | Remove isolated false alarms |
| Grouping | patches within 200 m form one event (`GROUP_GAP_M`; 60 m for the second opinion) | Spotting and gaps between runs belong to one fire; a burn that breaks into pieces stays one fire |
| Fire selection | groups touching a 1 km circle around the fire point | Keep the fire, drop fields and clearcuts elsewhere |
| Fallback | nearest group if none within 1 km; largest group if no point is given | Both raise a warning |

## Step 5. Perimeter and burn scar

| Product | Definition | Files |
| --- | --- | --- |
| Burn scar | Selected burned pixels, unburned holes < 2 ha filled | `burn_scar.dat`, `burn_scar.shp` |
| Perimeter | Burn scar closed with a radius of half the grouping gap (100 m) and holes < 2 ha filled; unburned islands ≥ 2 ha remain as holes | `perimeter.dat`, `perimeter.shp` |
| Outer perimeter | Perimeter with all holes filled; used for "area inside perimeter" and for accuracy | reported in `summary.txt` |

Vectorisation uses ENVI's `ClassificationToShapefile`. Polygons are in the image's UTM coordinate system (`.prj` included).

## Step 6. Second opinion and warnings

A training-free index is mapped alongside the random forest so that a user without a reference can judge the result. It is the mean of the z-scores of RBR and dNBR2, each calibrated against unburned land in a 1–6 km ring around a provisional burn (found iteratively from pixels above 3σ). It is mapped by hysteresis: seed pixels above 5 spreads, grown through connected pixels above 1.5 spreads, then cleaned up as in step 4. Its perimeter is saved as `selfcal_perimeter.dat`.

`summary.txt` reports both areas, their perimeter IoU and these warnings:

| Warning | Trigger |
| --- | --- |
| No fire location given | `SEED_LON`/`SEED_LAT` empty |
| Nearest burned area used | nothing burned within 1 km of the point |
| No burned area found | empty result |
| Methods disagree | perimeter IoU between random forest and second opinion < 0.5 |

### Parameters: `BurnPerimeter`

| Parameter | Dialog label | Type | Default | Notes |
| --- | --- | --- | --- | --- |
| `INPUT_PRE_RASTER` | Pre-fire image | raster | required | 7 bands B2, B3, B4, B8, B8A, B11, B12 |
| `INPUT_POST_RASTER` | Post-fire image | raster | required | Same bands and grid as the pre-fire image |
| `SEED_LON`, `SEED_LAT` | Fire location | decimal degrees, WGS84 | none | Strongly recommended |
| `OUTPUT_DIRECTORY` | Output folder | folder | new folder in ENVI's output directory | |
| `MODEL_URI` | Model file | path | installed model | |
| `BOA_OFFSET` | BOA offset | number | 0 | 1000 only for raw post-2022 L2A in 0–10,000 |
| `REFERENCE_PERIMETER` | Reference perimeter for accuracy check | vector | none | Enables step 7 |
| `OUTPUT_PERIMETER_SHP`, `OUTPUT_SCAR_SHP`, `OUTPUT_SUMMARY`, `OUTPUT_ACCURACY` | outputs | path | | Returned file paths |

Fixed internal parameters (in `burnperimeter.pro`): pixel size from the image; fire search radius 1 km; grouping gap 200 m (keyword `GROUP_GAP_M` when called from IDL; 60 m for the second opinion); closing 20 m; minimum patch 0.5 ha; minimum kept island 2 ha; second-opinion thresholds 5 / 1.5; warning threshold IoU 0.5.

## Step 7. Optional accuracy check

When a reference perimeter is given, the tool reprojects it to the image grid (`ReprojectVector`), rasterises it (`GenerateMaskFromVector`), fills its holes, and compares it with the outer perimeter over valid pixels.

| Metric | Meaning |
| --- | --- |
| Reference area, tool area, ratio | Size agreement |
| IoU | overlap area / union area |
| F1 (Dice) | 2 × overlap / (tool area + reference area) |
| Precision | share of the tool's area inside the reference |
| Recall | share of the reference area found by the tool |
| Boundary F-score at 60 m and 150 m | share of each boundary lying within that distance of the other boundary, combined as an F-score |
| Second-opinion IoU | IoU of the training-free perimeter with the reference |

Outputs: `accuracy.txt` (also appended to `summary.txt`) and `accuracy_agreement.dat` (0 neither, 1 both, 2 tool only, 3 reference only).

## References

- Key, C. H., & Benson, N. C. (2006). Landscape assessment: Ground measure of severity, the Composite Burn Index; and remote sensing of severity, the Normalized Burn Ratio. USDA Forest Service RMRS-GTR-164-CD.
- Miller, J. D., & Thode, A. E. (2007). Quantifying burn severity in a heterogeneous landscape with a relative version of the delta Normalized Burn Ratio (dNBR). *Remote Sensing of Environment*, 109(1), 66–80.
- Parks, S. A., Dillon, G. K., & Miller, C. (2014). A new metric for quantifying burn severity: The relativized burn ratio. *Remote Sensing*, 6(3), 1827–1844.
- Crist, E. P. (1985). A TM tasseled cap equivalent transformation for reflectance factor data. *Remote Sensing of Environment*, 17(3), 301–306.
- Breiman, L. (2001). Random forests. *Machine Learning*, 45(1), 5–32.
- Monitoring Trends in Burn Severity (MTBS), USGS and USDA Forest Service: Pine Gulch thematic severity.
- Microsoft Planetary Computer, Sentinel-2 Level-2A collection; Copernicus Sentinel data, ESA.
