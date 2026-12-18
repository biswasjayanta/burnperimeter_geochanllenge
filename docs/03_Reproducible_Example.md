# Reproducible Example

*ASPRS UNC Charlotte Student Chapter · ASPRS 2026 GeoChallenge*

This example reproduces the published results for both development fires. Path A uses the exact composites the results were computed from, so the numbers should match to the decimal. Path B rebuilds everything from Microsoft Planetary Computer with the download tool; its numbers can differ slightly, because the scene-normalised features depend on the area covered.

## Fires

| | Pine Gulch Fire | First Point Fire |
| --- | --- | --- |
| Location | 18 miles north of Grand Junction, Colorado | Lake Okeechobee near Buckhead Ridge, Florida |
| Ignition | 31 July 2020 | 12 February 2026 |
| Landscape | Pinyon-juniper, shrubland, mixed conifer; 1,500–3,000 m | Lakeshore marsh, pasture, sugarcane; near sea level |
| Fire location used | −108.55422, 39.40963 | −80.87, 27.09 |
| Reference | WFIGS final perimeter, 56,189 ha | NV5 kickoff-slide boundary, 3,527 ha |

## Path A: reproduce the reported numbers

### Inputs (in `GEE_Pine_Gulch\Codes\Data\`)

| Fire | Pre-fire composite | Post-fire composite |
| --- | --- | --- |
| Pine Gulch | `PineGulch\PineGulch_pre_S2L2A_20200601_20200725_median_20m.tif` | `PineGulch\PineGulch_post_S2L2A_20200925_20201031_median_20m.tif` |
| First Point | `FirstPoint\FirstPoint_pre_S2L2A_20260122_20260211_median_20m.tif` | `FirstPoint\FirstPoint_post_S2L2A_20260214_20260331_median_20m.tif` |

All four are Sentinel-2 L2A median composites from Planetary Computer: 20 m, 7 bands (B2, B3, B4, B8, B8A, B11, B12), 0–1 reflectance, SCL-masked, pre and post on one UTM grid per fire.

Reference perimeters: `Codes\Data\pine_gulch_fire_peri.gpkg` (WFIGS), also as `envi_tool\validation\references\test_PineGulch_CO_2020.shp`, and the NV5 slide boundary `envi_tool\validation\references\test_FirstPoint_FL_2026.shp`.

### Run from the Toolbox

1. Open **Burn Perimeter (random forest)**.
2. Pre-fire image: the Pine Gulch pre composite. Post-fire image: the Pine Gulch post composite.
3. Fire location: longitude −108.55422, latitude 39.40963.
4. Output folder: a new, empty folder.
5. Reference perimeter: `pine_gulch_fire_peri.gpkg` (or the matching shapefile).
6. Click **OK**. Repeat with the First Point inputs, location −80.87, 27.09, and the NV5 boundary.

### Or run from IDL

```idl
e = ENVI()
d = 'C:\Users\jbiswas\UNC Charlotte Dropbox\Jayanta Biswas\GEE_Pine_Gulch\Codes\Data\'
t = ENVITask('BurnPerimeter')
t.INPUT_PRE_RASTER  = e.OpenRaster(d + 'PineGulch\PineGulch_pre_S2L2A_20200601_20200725_median_20m.tif')
t.INPUT_POST_RASTER = e.OpenRaster(d + 'PineGulch\PineGulch_post_S2L2A_20200925_20201031_median_20m.tif')
t.SEED_LON = -108.55422
t.SEED_LAT = 39.40963
t.REFERENCE_PERIMETER = e.OpenVector(d + 'pine_gulch_fire_peri.gpkg')
t.OUTPUT_DIRECTORY = 'C:\BurnPerimeter_runs\PineGulch'
t.Execute
PRINT, t.OUTPUT_SUMMARY
```

`idl\run_examples.pro` runs both fires in one call (Path A inputs and fire locations) and writes `envi_tool\examples\PineGulch\` and `envi_tool\examples\FirstPoint\`.

### Expected outputs

Model: `model_HNM1500` (100-fire random forest with hard negatives, 15 December 2026), grouping gap 200 m.

| | Pine Gulch\* | First Point |
| --- | --- | --- |
| Burned ground (burn scar) | 49,846.3 ha | 2,659.8 ha |
| Area inside perimeter | 53,652.6 ha | 2,972.8 ha |
| Unburned islands ≥ 2 ha inside | 2,466.0 ha | 86.9 ha |
| Second-opinion perimeter area | 64,049.0 ha | 2,581.3 ha |
| Agreement, RF vs second opinion (IoU) | 0.84 | 0.72 |
| Warnings | none | none |
| Run time (features + classification + clean-up) | 28.5 s | 40.8 s |
| Accuracy vs reference: IoU / F1 | 0.936 / 0.967 | 0.743 / 0.852 |
| Accuracy vs reference: precision / recall | 0.990 / 0.945 | 0.932 / 0.786 |
| Boundary F-score, 60 m / 150 m | 0.630 / 0.736 | 0.393 / 0.649 |

Both columns come from the ENVI validation runs (`model_HNM1500\validation\test_*\summary.txt`). The First Point run used exactly the Path A inputs and fire location. \*The Pine Gulch run used the 100-fire dataset's composites (`fire_dataset\imagery\test\test_PineGulch_CO_2020\`: pre 1 June – 26 July, post 25 September – 6 November 2020) and the WFIGS point of origin (−108.5172, 39.4168); Path A's slightly shorter post-fire window and different point can change the Pine Gulch areas by a few percent.

Files written to each output folder: `perimeter.shp` (+ `.dbf`, `.shx`, `.prj`), `burn_scar.shp`, `perimeter.dat`, `burn_scar.dat`, `rf_burned.dat`, `selfcal_perimeter.dat`, `features_Zc.dat`, `mask.dat`, `dnbr_rbr.dat`, `zscore_combo.dat`, `summary.txt`, and with a reference `accuracy.txt` and `accuracy_agreement.dat`.

Neither fire was used to train the current model, so these are independent results. `04_Validation_Report.md` adds 19 more unseen fires.

## The `examples\` folder

`envi_tool\examples\` holds the two runs recorded for the tutorial videos: the download tool with 30-day windows (Pine Gulch pre 1–30 July, post 24 September – 23 October 2020; First Point pre 13 January – 11 February, post 16 February – 17 March 2026), then Burn Perimeter **without a fire location**, so each `summary.txt` carries the "no fire location given" warning. Against the same references they gave:

| | Pine Gulch | First Point |
| --- | --- | --- |
| Area inside perimeter (ratio to reference) | 54,393 ha (0.97×) | 4,665 ha (1.32×) |
| IoU / F1 | 0.940 / 0.969 | 0.706 / 0.827 |
| Precision / recall | 0.985 / 0.954 | 0.727 / 0.961 |

The First Point over-mapping shows why the fire location matters near farmland. Running `run_examples` replaces these folders with Path A runs.

## Path B: from scratch with the download tool

1. Open **Download Sentinel-2 pre- and post-fire images**.
2. Enter the values below, choose an output folder, and click **OK**.

   | Field | Pine Gulch | First Point |
   | --- | --- | --- |
   | Fire location (lon, lat) | −108.55422, 39.40963 | −80.87, 27.09 |
   | AOI size (km) | 70 | 55 |
   | Pre-fire start / end | 2020-06-01 / 2020-07-25 | 2026-01-22 / 2026-02-11 |
   | Post-fire start / end | 2020-09-25 / 2020-10-31 | 2026-02-14 / 2026-03-31 |
   | Maximum cloud (%) | 10 | 10 |

   The explicit windows match Path A; with all four window dates given, the fire dates can be left empty. The Pine Gulch square is large because the fire point lies in the western half of a fire about 40 km across. Alternatively, give the fire start and containment dates and let the tool set 30-day windows.
3. When asked, click **Yes** to run Burn Perimeter with the downloaded images and the same fire location.
4. Compare `summary.txt` with the table above. Areas should agree within a few percent; the square AOI is not identical to the original download extent.

## Checking a run

- `download_summary.txt` confirms that pre and post share one grid and lists the Python used.
- `pre_..._scenes.csv` and `post_..._scenes.csv` list every acquisition day found, its cloud cover inside the AOI, and whether it was used.
- `summary.txt` lists areas and warnings; `accuracy.txt` the agreement with the reference.
- In ENVI, display `accuracy_agreement.dat` over the post-fire image: green = both, red = tool only, blue = reference only.
