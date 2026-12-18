# Burn Perimeter for ENVI: User Guide

*ASPRS UNC Charlotte Student Chapter · ASPRS 2026 GeoChallenge*

This guide is for anyone who needs a wildfire perimeter and is comfortable with a desktop GIS. It does not assume remote-sensing or programming experience. With the tool installed, a run takes about 10 minutes of setup and under a minute of processing. The output is a fire-perimeter shapefile you can open in ArcGIS, QGIS or ENVI.

## What you need

| Item | Details |
| --- | --- |
| ENVI | ENVI 6.3 (6.2 should also work) with IDL, on Windows |
| Internet | Only for the download tool, to reach Microsoft Planetary Computer |
| Python 3 | Only for the download tool. If Python is missing, the tool says so. If Python is present without the required packages, the tool installs them itself. |
| Fire facts | A point inside or next to the fire (longitude, latitude), the date it started and the date it was contained |
| Optional | An official perimeter shapefile, if you want the tool to report its own accuracy |

## 1. Install (once per computer)

1. Close ENVI.
2. Copy every file in `envi_tool\install\custom_code\` into `C:\Program Files\NV5\ENVI63\custom_code\`. Windows will ask for administrator permission.
3. Copy `envi_tool\install\extensions\burnperimeter_toolbox.pro` into `C:\Program Files\NV5\ENVI63\extensions\`. If that folder holds an older `burnperimeter_extensions_init.sav`, `burnperimeter_toolbox.sav` or `burnperimeter.sav`, delete it.
4. Start ENVI. In the Toolbox, open **Extensions**. You should see:
   - **Download Sentinel-2 pre- and post-fire images**
   - **Burn Perimeter (random forest)**

If the two tools do not appear, see *Troubleshooting* below.

## 2. Get the satellite images

Double-click **Download Sentinel-2 pre- and post-fire images** and fill in:

| Field | What to enter | Example (First Point Fire, FL) |
| --- | --- | --- |
| Area of interest | Leave empty to use a square around the fire, or pick a polygon shapefile | empty |
| Fire location: longitude / latitude | A point in the fire, in decimal degrees | −80.87 / 27.09 |
| AOI size (km) | Width of the square. The whole fire plus 5–10 km of unburned land on each side | 55 |
| Fire start date | Ignition or discovery date, YYYY-MM-DD | 2026-02-12 |
| Fire end / containment date | The date the fire stopped growing | 2026-02-13 |
| Pre-fire window (days) | How many days before the start to search for clear images | 30 |
| Post-fire window (days) | How many days after containment to search | 46 |
| Output folder | Click **Browse** and pick an empty folder | |

Leave the other fields at their defaults and click **OK**.

The download takes one to a few minutes. When it finishes, ENVI shows the post-fire image in false colour: burned ground looks dark red-brown, healthy vegetation green. It then asks whether to run Burn Perimeter. Click **Yes**.

> **The containment date matters.** The post-fire images must be taken after the fire stopped growing. If you enter the start date as the end date for a fire that burned for weeks, the tool maps only the part that had burned when the images were taken.

## 3. Map the perimeter

If you came from the download tool, the images and the fire location are already filled in. Otherwise, double-click **Burn Perimeter (random forest)** and fill in:

| Field | What to enter |
| --- | --- |
| Pre-fire image / Post-fire image | The two images from step 2, or any Sentinel-2 pair in the same 7-band layout |
| Fire location: longitude / latitude | A point in the fire. Strongly recommended: without it the tool picks the largest burned-looking area in the scene, which near farmland can be a harvested field. |
| Output folder | Click **Browse** and pick a folder |
| Reference perimeter (optional) | An official perimeter shapefile, if you want an accuracy report. Leave empty to skip. |

Click **OK**. Processing takes 10–30 seconds for a typical fire. The new perimeter is drawn over the post-fire image.

## 4. Read the results

All files are in the output folder you chose.

| File | What it is | Use it for |
| --- | --- | --- |
| `perimeter.shp` | The fire boundary. Unburned islands of 2 ha or more stay as holes. | Maps, briefings, area reporting, overlay with assets |
| `burn_scar.shp` | The ground that actually burned | Damage and recovery assessment |
| `summary.txt` | Areas in hectares, and any warnings | Check this first |
| `accuracy.txt` | Only if you gave a reference perimeter: how closely the two agree | Quality control |
| `accuracy_agreement.dat` | Map of agreement: green both, red tool only, blue reference only | Seeing where they differ |

**Read the warnings in `summary.txt`.** The tool flags three situations:

- **No fire location given:** the largest burned area was used. Check that it is your fire.
- **No burned area within 1 km of the location:** the nearest burned area was used. Check the point and the dates.
- **The two methods disagree:** the tool also maps the fire with a second method that needs no training. If the two perimeters overlap by less than half, look at the images before using the result.

## 5. Use the perimeter in ArcGIS or QGIS

Open `perimeter.shp` directly. Before overlay analysis, run **Repair Geometry** (ArcGIS) or **Fix Geometries** (QGIS) once. ENVI's raster-to-vector step can produce a ring that touches itself at a pixel corner, which some tools reject. Repairing it does not change the area.

## Troubleshooting

| Message or symptom | What to do |
| --- | --- |
| The tools are not under Extensions | Check that `burnperimeter_toolbox.pro` is in `ENVI63\extensions`, that no older `burnperimeter*.sav` is in that folder, and restart ENVI. |
| "This computer has no working Python 3" | Install Python 3.10 or newer from python.org (tick *Add python.exe to PATH*) or Anaconda, then run the download again. |
| "Installing the Python packages failed" | The computer could not reach the internet, often because of a proxy. The pop-up shows the end of `python_install.log` in the output folder. |
| Download fails with "No ... widen the date range" | No cloud-free images in the window, even after the tool widened it twice. Increase the window days or the cloud limit. |
| Perimeter much smaller than expected | Check the containment date (see step 2) and the post-fire scenes listed in `post_..._scenes.csv`. |
| Perimeter includes fields or clear-cuts | Give the fire location, and make sure the point is inside the fire. |
| "Pre and post grids differ" or "Pre and post differ in CRS, origin or pixel size" | Use the download tool, which always puts both images on one grid. |
| "Expected 7 bands" | The images must have bands B2, B3, B4, B8, B8A, B11, B12 in that order. The download tool produces exactly this. |
| "The fire location ... is outside the images" | Check the longitude sign (west is negative) and that the area covers the fire. |
