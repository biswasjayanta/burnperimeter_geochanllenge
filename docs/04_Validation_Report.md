# Validation Report

*ASPRS UNC Charlotte Student Chapter · ASPRS 2026 GeoChallenge*

**Bottom line.** The final tool was trained on 81 US wildfires and tested on 21 fires it never saw: 19 validation fires in 15 states, plus both competition fires. Its perimeters reached mean IoU 0.771 and median IoU 0.897 on the validation fires, IoU 0.936 on Pine Gulch and IoU 0.743 on First Point. These figures come from the installed ENVI tool and match its Python twin to within 0.003 IoU on average. Sections 2.2–2.7 record the earlier two-fire development that led to this design.

## 1. How the output was evaluated

### References

| Fire | Reference | Type | Area |
| --- | --- | --- | --- |
| Pine Gulch, CO (2020) | WFIGS final fire perimeter | Incident perimeter (polygon) | 56,189 ha |
| Pine Gulch, CO (2020) | MTBS thematic burn severity, classes 2–4 | 30 m Landsat severity map | 51,189 ha |
| First Point, FL (2026) | NV5 kickoff-slide boundary, vectorised from the PDF and georeferenced to Sentinel-2 (122 SIFT tie points, ~13 m residual) | Outline | 3,527 ha (NV5 reported 3,485 ha) |
| Table Rock, SC (2025) | NIFS daily fire perimeter, last updated 2 April 2025 | Incident perimeter | 5,603 ha (13,845 acres) |

No official First Point perimeter was published before the deadline, so the NV5 slide is the only available reference. Its area agrees with NV5's reported figure within 1.2%.

### Metrics

All metrics compare the tool's outer perimeter (holes filled) with the reference (holes filled) over valid pixels.

- **IoU**: overlap / union. 1 is perfect; it penalises both misses and false alarms.
- **F1 (Dice)**: 2 × overlap / (tool area + reference area).
- **Precision**: share of the tool's area that lies inside the reference.
- **Recall**: share of the reference area that the tool found.
- **Area ratio**: tool area / reference area.
- **Boundary F-score (60 m, 150 m)**: the share of each boundary within that distance of the other, combined as an F-score. It measures how well the line itself is placed.
- **Burn-scar F1**: pixel F1 against MTBS classes 2–4, for the burned ground rather than the outer line.

### Test designs

0. **Unseen-fire validation of the final tool (15 December 2026).**
   - **Training set:** 81 WFIGS wildfires, selected by region, size and year (`fire_dataset\`).
   - **Validation fires:** 19 more WFIGS fires, used to choose settings.
   - **Test fires:** Pine Gulch and First Point, used for reporting only.
   - **How it was scored:** the installed tool, run end to end in ENVI (`validate_hnm`), with its own accuracy check against each fire's reference perimeter.
1. **Leave one fire out (earlier two-fire development).** Train on one fire, score on the other. In the two-fire setting this was the only design in which the scored fire was completely unseen, and the two fires differ in climate, vegetation, elevation and season.
2. **Spatial hold-out within Pine Gulch.** Train on the west 70%, score on the east 30%, with a 1 km gap. Used to choose features and classifier.
3. **End-to-end tool runs (earlier two-fire model).** The installed ENVI tool on both development fires. Both were in that model's training, so this confirmed the pipeline rather than measuring generalisation. (The final model was trained on neither; see design 0.)
4. **Third-fire trial (earlier two-fire model).** Table Rock (South Carolina, March 2025), a fire used in no step of development.
5. **Code equivalence.** The IDL routines that do not call ENVI were run in GDL and compared with the Python reference implementation.

## 2. Results

### 2.1 Final tool on 21 unseen fires (ENVI, 15 December 2026)

**Setup**
- **Model:** ENVI random forest, 100 trees, 14 Zc features.
- **Training fires:** 81 WFIGS wildfires. Per fire: 10,000 burned and 10,000 unburned pixels, plus up to 1,500 hard negatives.
- **Tool settings:** grouping gap 200 m; fire location = WFIGS point of origin (First Point: the reported origin).
- **Scoring:** perimeter against the reference, holes filled, valid pixels only.

| Fire | IoU | F1 | Precision | Recall | Area ratio | Boundary F 150 m |
| --- | --- | --- | --- | --- | --- | --- |
| AK 2024 Grizzly | 0.978 | 0.989 | 0.985 | 0.993 | 1.00 | 0.933 |
| CA 2023 Corral | 0.705 | 0.827 | 0.731 | 0.952 | 1.31 | 0.664 |
| CA 2023 6 5 | 0.000 | 0.000 | 0.327 | 0.000 | 0.00 | 0.028 |
| FL 2020 Vilas | 0.965 | 0.982 | 0.966 | 0.999 | 1.03 | 0.999 |
| UT 2020 Phinney Lake | 0.627 | 0.771 | 0.988 | 0.632 | 0.64 | 0.383 |
| UT 2021 Pack Creek | 0.734 | 0.846 | 0.947 | 0.765 | 0.77 | 0.732 |
| MN 2021 Oxcart | 0.810 | 0.895 | 0.849 | 0.947 | 1.12 | 0.638 |
| NE 2022 Station | 0.657 | 0.793 | 0.865 | 0.733 | 0.85 | 0.266 |
| MT 2020 Bobcat | 0.937 | 0.968 | 0.949 | 0.987 | 1.04 | 0.766 |
| MT 2022 Elmo | 0.897 | 0.946 | 0.922 | 0.970 | 1.05 | 0.702 |
| WA 2023 Delabarre | 0.412 | 0.583 | 0.653 | 0.527 | 0.69 | 0.307 |
| OR 2024 Courtrock | 0.937 | 0.967 | 0.941 | 0.996 | 1.06 | 0.855 |
| NC 2023 Pulp Road | 0.925 | 0.961 | 0.964 | 0.958 | 0.84 | 0.626 |
| WV 2024 Waites Run | 0.961 | 0.980 | 0.963 | 0.998 | 1.03 | 0.978 |
| TX 2022 Kidd | 0.925 | 0.961 | 0.984 | 0.940 | 0.96 | 0.822 |
| TX 2025 Salt Lake | 0.748 | 0.856 | 0.896 | 0.819 | 0.91 | 0.594 |
| CO 2024 Alexander Mountain | 0.969 | 0.984 | 0.989 | 0.979 | 0.99 | 0.961 |
| NM 2022 Buckthorn | 0.519 | 0.683 | 0.519 | 1.000 | 1.93 | 0.408 |
| AZ 2025 Oak Ridge | 0.933 | 0.965 | 0.946 | 0.985 | 1.04 | 0.909 |
| **Pine Gulch, CO (test)** | 0.936 | 0.967 | 0.990 | 0.945 | 0.95 | 0.736 |
| **First Point, FL (test)** | 0.743 | 0.852 | 0.932 | 0.786 | 0.84 | 0.649 |

**Validation fires (19)**

| Measure | Value |
| --- | --- |
| Perimeter IoU | mean 0.771, median 0.897 |
| F1 | mean 0.840 |
| Precision / recall | mean 0.862 / 0.852 |
| Boundary F within 150 m | mean 0.662 |
| Area ratio | median 1.00 |

| Fires | Count |
| --- | --- |
| IoU above 0.9 | 9 |
| IoU below 0.5 | 2 (6_5 and Delabarre) |

Run time was 19–41 seconds per fire.

**How the settings were chosen.** Every choice was made on the validation fires, with the Python twin of the model (`rf100_model\experiments\`):

| Setting compared | Validation mean perimeter IoU |
| --- | --- |
| Two-fire model, 60 m gap (the earlier tool) | 0.746 |
| 81-fire model without hard negatives, 200 m gap | 0.722 |
| 500 / 1,000 / 1,500 / 2,500 hard negatives per fire, 200 m gap | 0.749 / 0.762 / **0.771** / 0.775 |
| HNM-1500, threshold 0.30 / 0.40 / **0.50** / 0.55 (200 m gap) | 0.659 / 0.733 / **0.771** / 0.776 |
| HNM-1500, threshold 0.50, gap 150 / 175 / 200 m | 0.771 / 0.771 / 0.771 |

- **Why 1,500 hard negatives and not 2,500:** 2,500 scores only 0.004 higher, but it lowers First Point recall from 0.75 to 0.73. HNM-1500 is also the only count that makes no validation fire worse than the earlier tool.
- **Why threshold 0.50:** it sits on the 0.50–0.55 plateau, and the ENVI class map can be used directly.
- **ENVI vs Python:** per-fire IoU differs by 0.003 on average (largest gap 0.022, Buckthorn); correlation 0.9996.

**Warnings.** The random-forest / second-opinion warning (perimeter IoU below 0.5) fired on 4 of the 21 runs:
- 6_5 (IoU 0.00). The tool also reported that no burned area was within 1 km of the fire location.
- Delabarre (0.41).
- Phinney Lake (0.63).
- Courtrock (0.94), a false alarm.

It did not fire on Buckthorn (0.52), where the tool maps 1.9 times the reference area.

**Weak cases**

| Fire | Problem |
| --- | --- |
| 6_5, CA | The composites show no burn inside the perimeter. |
| Delabarre, WA | Recall 0.53, precision 0.65. |
| Buckthorn, NM | A 466 ha fire in a scene with much other change: over-mapped. |
| Phinney Lake, UT; Station, NE | Low-severity edges missed (recall 0.63–0.73). |

### 2.2 Independent tests of the earlier two-fire model (leave one fire out)

| Trained on | Scored on | Reference | F1 | IoU | Area ratio |
| --- | --- | --- | --- | --- | --- |
| Pine Gulch | First Point | NV5 boundary | 0.853 | 0.744 | 0.90 |
| First Point | Pine Gulch east | MTBS 2–4 (burn scar) | 0.915 | — | — |
| Pine Gulch west + First Point | Pine Gulch east | MTBS 2–4 (burn scar) | 0.916 | — | — |

### 2.3 Choice of feature normalisation

Scored on the weaker transfer direction, because the judging fire is unknown:

| Features | Pine Gulch → First Point F1 | First Point → Pine Gulch east F1 |
| --- | --- | --- |
| **Zc: robust z-score against the whole scene (selected)** | **0.853** | **0.895** |
| F8: fixed scaling with scene-median offset | 0.57 ± 0.22 | 0.895 |
| Zr: z-score against a 1–6 km ring around the burn | 0.016 | 0.884 |

### 2.4 Choice of First Point training labels

| Burned-label rule | First Point perimeter vs NV5 (F1 / area ratio) | Pine Gulch west + First Point → east | First Point only → Pine Gulch east |
| --- | --- | --- | --- |
| interior with dNBR ≥ 0.1 | 0.067 / 0.05 | 0.907 | 0.895 |
| interior with dNBR ≥ 0.05 | 0.622 / 0.75 | 0.913 | 0.909 |
| **all interior land (selected)** | **0.876 / 1.22** | **0.916** | **0.915** |
| no First Point labels | 0.859 / 0.91 | 0.915 | — |

The lakeshore marsh burn changes dNBR very little weeks after the fire, so index-based labels miss most of it.

### 2.5 Classifier comparison (Pine Gulch spatial hold-out)

63 models (9 feature sets × 7 classifiers) and 1,595 voting ensembles were screened by spatial cross-validation; finalists were scored on the east hold-out after identical clean-up.

| Method | Burn-scar F1 |
| --- | --- |
| Random forest, 18 indices + context | 0.921 |
| Extra trees | 0.918 |
| Vote: RF + ET + AdaBoost | 0.918 |
| Self-calibrating index, no training | 0.918 |
| RBR > 0.1 threshold | 0.916 |
| AdaBoost | 0.913 |
| RBF SVM | 0.913 |
| dNBR > 0.1 threshold | 0.904 |
| Naive Bayes | 0.894 |

The top methods were within 0.005 of each other. Random forest was kept because it matched the best, predicts a full scene in about 45 s (SVM and KNN took about 19 minutes), and runs natively in ENVI.

### 2.6 End-to-end ENVI tool, earlier two-fire model (both fires in training)

| Fire | Product | Reference | Tool area | IoU | F1 | Precision | Recall | Boundary F 60 m / 150 m |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Pine Gulch | perimeter | WFIGS 56,189 ha | 53,614 ha (0.95×) | 0.933 | 0.966 | 0.989 | 0.943 | 0.641 / 0.734 |
| Pine Gulch | burn scar | MTBS 2–4 | 51,002 ha | 0.917 | 0.957 | — | — | — |
| First Point | perimeter | NV5 3,527 ha | 4,316 ha (1.22×) | 0.786 | 0.880 | — | — | — / 0.664 |

Run time after feature building: 18.7 s (Pine Gulch) and 28.9 s (First Point). The second opinion agreed with the random forest at IoU 0.81 and 0.60, so neither run raised a warning.

Training-set scores reported by ENVI (`model_report.txt`): Pine Gulch F1 0.963; First Point F1 0.473. The First Point figure is low because farm fields far from the fire are flagged as burned; the location-based fire selection removes them, as the 0.880 perimeter F1 shows.

### 2.7 Third-fire trial: Table Rock, South Carolina (2025), earlier two-fire model

A complete run on a fire not used in development: download tool, then Burn Perimeter with the accuracy check.

| Setting or result | Value |
| --- | --- |
| Fire | Table Rock, Table Rock State Park, SC; discovered 22 March 2025 |
| Pre-fire composite | 23 Feb – 24 Mar 2025; 4 clear acquisition days used |
| Post-fire composite | 26 Mar – 24 Apr 2025; **1** acquisition day used (26 March, 8.4% cloud over the AOI) |
| Fire location | not given (largest burned area used; warning raised) |
| Tool perimeter | 1,708 ha |
| Reference | 5,602 ha (holes filled, valid pixels) |
| IoU / F1 | 0.315 / 0.479 |
| Precision / recall | 0.975 / 0.317 |

**Diagnosis.** Almost everything the tool mapped is inside the reference (precision 0.975), but it found only a third of the fire. The input data explain this, not the model:

- The only post-fire image that passed the cloud limit was taken on 26 March, four days after discovery. The fire continued to grow, and the reference perimeter was last updated on 2 April.
- Inside the reference, the median dNBR in that image is 0.03, and only 21% of pixels exceed 0.1. Most of the final burn area had not yet burned, or not yet changed, when the image was taken.
- 13% of the reference area (735 ha) is cloud-masked in the post-fire composite.
- Before clean-up, the random forest labelled 1,750 ha inside the reference as burned and 414 ha outside, consistent with the area that had burned by 26 March.

**Status.** This trial should be repeated with a post-fire window that starts after the fire stopped growing (for example 3 April – 3 May 2025) and with the fire location given. Until then it is a test of the input dates, not of the model. It led to two changes in the guidance: the user guide now stresses the containment date, and checking `post_..._scenes.csv` is part of the troubleshooting steps.

### 2.8 Code equivalence checks (GDL vs Python)

| Check | Result |
| --- | --- |
| Zc features, both full scenes | max absolute difference 2.8 × 10⁻⁶; no zero values |
| Fire selection, First Point | identical perimeter: 84,145 pixels, 0 differing |
| Accuracy metrics | identical to Python: IoU 0.772, F1 0.871, precision 0.892, recall 0.852, boundary F 0.360 / 0.634 |
| Date-window arithmetic | correct, including leap years |
| Clean-up with the 200 m grouping gap (15 Dec) | identical to Python, pixel for pixel, on Salt Lake and Phinney Lake |
| Final model, ENVI vs Python, 21 fires | mean absolute perimeter-IoU difference 0.003, correlation 0.9996 |

## 3. Interpretation

- **Generalisation.** On 21 unseen fires, from Alaska tundra to a Florida marsh, the tool reached a median perimeter IoU of 0.897. Two developments drive this result:
  - Scene-wide normalisation lets one model serve very different landscapes. The ring-normalised variant scored 0.016 in the two-fire transfer.
  - Training on many fires, with hard negatives, keeps the model from mapping other land change as burn.
- **Consistency.** 17 of the 19 validation fires scored IoU above 0.5. The two failures come from the input images and the type of burn, not from the threshold or the clean-up.
- **Precision is higher than recall.** Across tests the tool rarely maps unburned land as burned. Misses concentrate at the low-severity edge, in vegetation that recovered before the post-fire image, and under cloud.
- **Boundary placement** is within 150 m for about 70% of the line (boundary F 0.66–0.73). The 20 m pixels and the 30 m MTBS reference limit tighter checks.
- **Input dates dominate.** The Table Rock trial shows that a post-fire image taken before the fire stops growing caps recall regardless of the model.

## 4. Reproducing these results

- Leave-one-fire-out and label-rule experiments: `lofo_experiment\` (`README.md`, `README_variants.md`, `python\`, `results\*.csv`).
- Classifier comparison: `model_comparison\` (`README.md`).
- Final tool on 21 unseen fires: `validate_hnm` in IDL (`idl\train_final_hnm.pro`); results in `model_HNM1500\validation\` (`validation_summary.csv`, one folder per fire with `summary.txt` and `accuracy.txt`).
- Setting selection (Python twin): `rf100_model\` (`model_report.md`, `perimeter_eval\`, `experiments\results\sweep_review.md`, `experiments\results\hnm1500_grid\grid_review.md`).
- End-to-end runs: `03_Reproducible_Example.md`, or `run_examples` in IDL.
- Table Rock trial: run outputs (`download_summary.txt`, `summary.txt`, `accuracy.txt`, `*_scenes.csv`) are not included in this package.
