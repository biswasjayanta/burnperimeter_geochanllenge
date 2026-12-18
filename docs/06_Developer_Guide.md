# Developer Guide

*ASPRS UNC Charlotte Student Chapter · ASPRS 2026 GeoChallenge*

How to retrain the model, rebuild the installable tool, and find your way around the code.

## Repository layout

```
GEE_Pine_Gulch\
├─ Codes\
│  ├─ s2_burn_composite.py         Sentinel-2 download and compositing (Planetary Computer)
│  └─ Data\PineGulch\, FirstPoint\ development composites; reference perimeters
├─ model_comparison\               Pine Gulch classifier and feature comparison
│  └─ idl\bs_core.pro, bs_envi.pro shared array routines and ENVI wrappers
├─ lofo_experiment\                leave-one-fire-out and label-rule experiments (Python)
└─ envi_tool\
   ├─ README.md                    submission overview
   ├─ docs\                        this documentation
   ├─ idl\
   │  ├─ bs_zr.pro                 Zc features (and the rejected ring variant, NORM='ring')
   │  ├─ train_final_hnm.pro       trains the final 100-fire forest (train_final_hnm) and validates it (validate_hnm)
   │  ├─ train_final_zr.pro        trains the earlier two-fire forest
   │  ├─ burnperimeter.pro         the Burn Perimeter task routine
   │  ├─ BurnPerimeter.task        its ENVI task definition
   │  ├─ bs_s2download.pro         the download task routine and Python discovery
   │  ├─ BurnPerimeterDownloadS2.task
   │  ├─ burnperimeter_toolbox.pro Toolbox entries and dialogs (deployed as source)
   │  ├─ build_burnperimeter.pro   packs the install folder
   │  ├─ run_examples.pro          both development fires end to end
   │  └─ diag_classify.pro         classification diagnostic (kept for reference)
   ├─ python\                      label building and the scikit-learn twin of the model
   ├─ model_HNM1500\               final model (model_RF.json), model_report.txt, training\, validation\
   ├─ validation\                  validation fire list and reference perimeters (incl. NV5 slide boundary)
   ├─ examples\                    tutorial runs (run_examples overwrites them)
   └─ install\                     what users copy into ENVI (built by build_burnperimeter)
```

## Compile everything

In the ENVI/IDL console (adjust `root`):

```idl
root = 'C:\Users\jbiswas\UNC Charlotte Dropbox\Jayanta Biswas\GEE_Pine_Gulch'
CD, root
.compile 'model_comparison\idl\bs_core.pro'
.compile 'model_comparison\idl\bs_envi.pro'
.compile 'envi_tool\idl\bs_zr.pro'
.compile 'envi_tool\idl\train_final_hnm.pro'
.compile 'envi_tool\idl\train_final_zr.pro'
.compile 'envi_tool\idl\burnperimeter.pro'
.compile 'envi_tool\idl\bs_s2download.pro'
.compile 'envi_tool\idl\burnperimeter_toolbox.pro'
.compile 'envi_tool\idl\run_examples.pro'
.compile 'envi_tool\idl\build_burnperimeter.pro'
```

## Retrain the earlier two-fire model (reference only)

Its inputs (`training_data\`) and output (`model_Zc\`) are not in the shared package; they are in `envi_tool_not_shared\` and on the project Google Drive.

```idl
train_final_zr, root            ; add /REBUILD to recompute the features
```

Inputs: the development composites in `Codes\Data\`, and the labels `training_data\PineGulch_labels_20m.tif` and `training_data\FirstPoint_labels_20m_nv5.tif` (built by `python\make_training_labels.py`). Output: `model_Zc\model_RF.json` and `model_report.txt`. Expected training-set F1: about 0.963 (Pine Gulch) and 0.47 (First Point; see the validation report for why).

`python\train_final_zc_reference.py` trains the identical scikit-learn model (`final_rf_zc.joblib`) for checks outside ENVI.

## Retrain the 100-fire model (HNM-1500, 15 Dec 2026)

This model replaces the two-fire model. Its settings were chosen on 19 validation fires with the Python twin (`rf100_model\experiments\`):
- **Training data:** 81 WFIGS training fires. Per fire: 10,000 burned + 10,000 unburned random pixels, plus up to 1,500 mined hard negatives as extra unburned.
- **Tool settings:** the forest's class map (threshold 0.5) and a 200 m grouping gap. The gap is `GROUP_GAP_M` in `burnperimeter.pro`; the self-calibrating second opinion keeps 60 m.

```idl
.compile 'envi_tool\idl\train_final_hnm.pro'
train_final_hnm, root        ; labels: fire_dataset\labels_hnm1500\ (1 burned, 0 unburned, 2 hard negative)
validate_hnm, root           ; the tool on 19 validation fires + Pine Gulch + First Point, vs the Python twin
build_burnperimeter, root    ; packs model_HNM1500\model_RF.json
```

| Output | Contents |
| --- | --- |
| `model_HNM1500\model_RF.json`, `model_report.txt` | The model and how it was trained |
| `model_HNM1500\training\` | One training raster per fire. Kept, so the forest can be retrained without recomputing features. |
| `model_HNM1500\validation\validation_summary.csv` | ENVI vs Python perimeter IoU per fire |

- **Python twin, validation fires:** mean perimeter IoU 0.771; the earlier tool setup scored 0.746.
- **Python twin, test fires:** Pine Gulch 0.935, First Point 0.743.
- **Checked:** the IDL clean-up with the 200 m gap gives the same perimeter as the Python version, pixel for pixel (GDL test, Salt Lake and Phinney Lake).
- **Backup:** the version before this change, `burnperimeter_before_hnm1500.pro`, is kept outside the shared package (`envi_tool_not_shared\idl\`).

## Run the examples

```idl
run_examples, root
```

Writes `examples\PineGulch\` and `examples\FirstPoint\`. Expected numbers are in `03_Reproducible_Example.md`.

## Build the installable tool

```idl
build_burnperimeter, root
```

Writes:

| Folder | Files |
| --- | --- |
| `install\custom_code\` | `burnperimeter.sav` (all BS_* routines + BURNPERIMETER + BS_S2_DOWNLOAD), `BurnPerimeter.task`, `BurnPerimeterDownloadS2.task`, `s2_burn_composite.py`, `burnperimeter_model_RF.json` |
| `install\extensions\` | `burnperimeter_toolbox.pro` (Toolbox entries and dialogs, copied from `idl\`) |

At startup ENVI compiles each `.pro` in its extensions folder and calls `<file name>_extensions_init`. The extension is therefore shipped as source, `burnperimeter_toolbox.pro`, containing `burnperimeter_toolbox_extensions_init` and, as its last routine, `burnperimeter_toolbox`. Shipping source means a code change needs no rebuild of the extension, and the file cannot drift out of step with the build script. It requires a full ENVI + IDL licence (provided to GeoChallenge participants); a runtime-only installation would need the routines saved as `burnperimeter_toolbox.sav` instead. `build_burnperimeter` copies the file and deletes older extension `.sav` files from `install\extensions\`.

## ENVI and IDL pitfalls met during development

| Pitfall | Rule adopted |
| --- | --- |
| ENVI machine-learning classification treats any band value of exactly 0 as no data | Features are scaled to [0.01, 1] |
| IDL abbreviates keywords, so a keyword that is a prefix of another (AOI vs AOI_SIZE_KM) is ambiguous | No keyword name is a prefix of another; checked by script |
| A `.sav` keeps one routine per name, so a function and a procedure with the same name collide | Unique names (`bs_morph_close`) |
| `OpenRaster` of an open file returns the same object; closing it destroys the caller's raster | Library routines never close rasters they did not open |
| Task parameters differ between ENVI versions (e.g. REMOVE_OUTLIERS) | `bs_set_param` sets a parameter only if the task has it |
| `ENVIView::CreateLayer` is a function method | Called with function syntax |
| Toolbox entry names cannot contain "/" | Plain names |
| An extension file whose name does not match its `<name>_extensions_init` procedure is never initialised at startup | `burnperimeter_toolbox.pro` with `burnperimeter_toolbox_extensions_init` |
| A trailing `\` before a closing quote escapes it in Windows command lines | Trailing separators stripped before quoting |
| The Windows `python` command may be the Microsoft Store alias | Candidates under `WindowsApps` are skipped |

## Testing without ENVI

The array routines in `bs_core.pro` and `bs_zr.pro` make no ENVI calls and run in GDL (`gdl -quiet < script`). They were checked against the Python implementation: features within 2.8 × 10⁻⁶, identical fire selection, identical accuracy metrics.

## Design decisions

| Date (2026) | Decision | Evidence |
| --- | --- | --- |
| 23 Oct | Map all land cover, keep SCL class 2 (dark burned ground), add far-field negatives | Forest-only scope dropped most of the shrub scar; SCL 4/5-only masking removed 16% of high-severity pixels |
| 26 Oct | Random forest with index features plus 5 × 5 context | 63-model comparison; top methods within 0.005 F1 |
| 10 Dec | Scene-wide normalisation (Zc) instead of ring (Zr) | Pine Gulch → First Point F1 0.853 vs 0.016 |
| 11 Dec | First Point labels = all interior land | Index-based labels gave a 172 ha perimeter |
| 11 Dec | Fire chosen by location | The largest patch at First Point was farmland |
| 11 Dec | Second opinion 5 / 1.5 σ, warning below IoU 0.5 | At 5 / 2 σ it mapped 0.05× of the marsh burn |
| 11 Dec | Automatic Python discovery and package install | Users without the right Python could not run the download |
| 15 Dec | Replace the two-fire model with the 100-fire HNM-1500 forest (81 training fires, 1,500 hard negatives per fire, threshold 0.5, 200 m gap) | Validation mean perimeter IoU 0.746 → 0.771; Pine Gulch 0.924 → 0.936; First Point 0.719 → 0.743 |
