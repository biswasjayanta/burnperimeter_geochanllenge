# Burn Perimeter for ENVI

**ASPRS 2026 GeoChallenge (sponsored by NV5): supporting code and documentation**

Developed by the **ASPRS UNC Charlotte Student Chapter**, the student chapter of the American Society for Photogrammetry and Remote Sensing at the University of North Carolina at Charlotte, which enters the GeoChallenge on the chapter's behalf. The chapter brings together students working in photogrammetry, remote sensing and GIS, and offers hands-on learning and professional development. Chapter page: https://community.asprs.org/chapter-charlotte

Burn Perimeter turns a pre-fire and a post-fire Sentinel-2 image into a clean, contiguous wildfire perimeter shapefile in under a minute, inside ENVI. A companion tool downloads the images from Microsoft Planetary Computer, so a user needs only a point in the fire and its dates.

- **Repeatable:** two ENVI Toolbox tools with dialogs; no parameters to tune per fire. Python and its packages are found or installed automatically.
- **Built to transfer:** a random forest on burn-change indices normalised against each scene's own landscape, trained on 81 US wildfires from 14 fire regimes (WFIGS perimeters, 2020–2025). On 19 further fires it never saw, the tool's perimeters reached mean IoU 0.771 (median 0.897).
- **Operational outputs:** perimeter and burn-scar shapefiles, areas, automatic warnings, a training-free second opinion, and an optional accuracy report against an official perimeter.

| Fire | Reference | Tool perimeter | IoU | F1 |
| --- | --- | --- | --- | --- |
| Pine Gulch, CO (2020) | WFIGS, 56,190 ha | 53,653 ha | 0.936 | 0.967 |
| First Point, FL (2026) | NV5 boundary, 3,526 ha | 2,973 ha | 0.743 | 0.852 |
| 19 validation fires, 15 states | WFIGS perimeters | — | 0.771 (mean) | 0.840 (mean) |

Neither competition fire, nor any validation fire, was used to train the model (ENVI tool runs, 18 December 2026; details in the validation report).

## Documentation

| Document | Contents | Judging criterion |
| --- | --- | --- |
| [01 User Guide](docs/01_User_Guide.md) | Install, run, read the outputs, troubleshoot; for non-technical users | Communication, operational readiness |
| [02 Workflow and Parameters](docs/02_Workflow_and_Parameters.md) | Every processing step and parameter, with defaults | Repeatability, documentation |
| [03 Reproducible Example](docs/03_Reproducible_Example.md) | Inputs, parameters and expected outputs for both development fires | Repeatability |
| [04 Validation Report](docs/04_Validation_Report.md) | References, metrics, cross-fire tests, third-fire trial | Analytic performance |
| [05 Assumptions and Limitations](docs/05_Assumptions_and_Limitations.md) | What the method assumes and where it can fail | Documentation |
| [06 Developer Guide](docs/06_Developer_Guide.md) | Retraining, rebuilding, code map, design decisions | Repeatability |
| [ArcGIS Story Maps](https://arcg.is/14T9zz3) | Brief Documentation, maps, model description, results | Documentation |

## Quick start

Requirements: Windows, ENVI 6.3 with IDL. For the download tool: internet access and Python 3 (packages are installed automatically).

1. With ENVI closed, copy `install\custom_code\*` to `C:\Program Files\NV5\ENVI63\custom_code\` and `install\extensions\burnperimeter_toolbox.pro` to `C:\Program Files\NV5\ENVI63\extensions\`. Remove any older `burnperimeter*.sav` from the extensions folder.
2. Start ENVI. Open **Toolbox → Extensions → Download Sentinel-2 pre- and post-fire images**.
3. Enter the fire location, start and containment dates, and an output folder. Click **OK**.
4. When asked, run **Burn Perimeter**. The perimeter appears over the post-fire image, and `perimeter.shp` and `summary.txt` are in the output folder.

From IDL: `task = ENVITask('BurnPerimeter')`; see `docs/03_Reproducible_Example.md`.

## Workflow

```
Sentinel-2 L2A (Planetary Computer)
  → cloud-masked median composites, pre and post, 20 m, one UTM grid
  → 10 burn-change indices → robust z-score against the scene → + 100 m context = 14 features
  → ENVI random forest (100 trees), trained on 81 WFIGS wildfires + mined hard negatives
  → clean-up (majority filter, closing, small patches, water) → fire = patches within 200 m of each other
    that touch the given location
  → burn scar and perimeter → shapefiles + summary + second opinion (+ accuracy check)
```

## Contents

| Path | What it is |
| --- | --- |
| `install\` | Files to copy into ENVI |
| `idl\` | IDL source of both tools, training and build scripts, ENVI task definitions |
| `python\` | Training-label builder and the scikit-learn reference model |
| `model_HNM1500\` | Final random-forest model (81 training fires, hard negatives), training report and the 21 validation runs |
| `validation\` | Validation fire list and the 21 reference perimeters used by `validate_hnm` (including the georeferenced NV5 First Point boundary) |
| `examples\` | Tutorial runs for Pine Gulch and First Point (download tool, then Burn Perimeter) |
| `docs\` | This documentation |

The earlier two-fire model and its label rasters are not in this package (see the Google Drive link below). Shared routines live in `..\model_comparison\idl\` (`bs_core.pro`, `bs_envi.pro`); the download script in `..\Codes\s2_burn_composite.py`; the experiments behind the design in `..\lofo_experiment\` and `..\model_comparison\`.

## Team

ASPRS UNC Charlotte Student Chapter, University of North Carolina at Charlotte.

- Jayanta Biswas, PhD student, Department of Geography and Earth Sciences: workflow design, model development, ENVI tool
- Sam Penry, MA student, Department of Earth Environmental and Geographical Sciences, UNC Charlotte ASPRS Chapter President
- Alden Sanderson, MA student, Department of Earth Environmental and Geographical Sciences, UNC Charlotte ASPRS Chapter Secretary
- Carmen Palao, BS student, Department of Earth Environmental and Geographical Sciences, UNC Charlotte ASPRS Chapter Treasurer
- Morgan Williams, MA student, Department of Earth Environmental and Geographical Sciences, UNC Charlotte ASPRS Chapter Director of Social Media
- Josiah Williams, MA student, Department of Earth Environmental and Geographical Sciences, UNC Charlotte ASPRS Chapter Director of Technology

Advisor:

- Dr. Gang Chen, Professor, Department of Earth Environmental and Geographical Sciences, UNC Charlotte ASPRS Chapter Advisor

## Data and credits

- Copernicus Sentinel-2 Level-2A data (ESA), accessed through Microsoft Planetary Computer.
- Training and validation fires: WFIGS Interagency Fire Perimeters (NIFC), 100 wildfires 2020–2025.
- Pine Gulch references: WFIGS interagency fire perimeter; MTBS thematic burn severity (USGS, USDA Forest Service).
- First Point reference: NV5 GeoChallenge kickoff presentation, 21 October 2026.
- Table Rock reference: NIFS 2025 wildfire perimeters.
- Software: ENVI 6.3 and IDL (NV5 Geospatial); Python packages pystac-client, planetary-computer, odc-stac, rioxarray, geopandas, dask, rasterio.
- Trained model, training and validation data: [Google Drive](https://drive.google.com/drive/folders/1aHOaicZEkEFp8sXnNIHqVJqF5Amp1ZTc?usp=sharing)
