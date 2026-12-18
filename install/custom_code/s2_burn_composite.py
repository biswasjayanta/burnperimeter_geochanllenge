#!/usr/bin/env python
"""
s2_burn_composite.py - Sentinel-2 pre- and post-fire composites for burn-perimeter mapping.

Part of the Burn Perimeter tool for ENVI, developed by the ASPRS UNC Charlotte Student Chapter
(American Society for Photogrammetry and Remote Sensing, University of North Carolina at
Charlotte) for the ASPRS 2026 GeoChallenge, sponsored by NV5 Geospatial.
Chapter: https://community.asprs.org/chapter-charlotte

Downloads Sentinel-2 Level-2A surface reflectance from Microsoft Planetary Computer for an area
and date window, masks clouds with the Scene Classification Layer, removes the +1000 offset of
processing baseline 04.00 (January 2022 onward), and writes a per-pixel median composite as 0-1
reflectance on a UTM grid snapped to the pixel size. Pre- and post-fire runs over the same area
therefore share one grid.

Defaults: bands B02 B03 B04 B08 B8A B11 B12, 20 m, scene cloud < 10 %, SCL classes 0 1 8 9 10
masked (dark area and cloud shadow are kept, because fresh burn scars are often labelled as such).

Outputs in --out-dir:
  <prefix>_S2L2A_<start>_<end>_median_<res>m.tif   7-band composite (Cloud Optimized GeoTIFF)
  <prefix>_S2L2A_<start>_<end>_validcount.tif      clear observations per pixel
  <prefix>_S2L2A_<start>_<end>_indices_<res>m.tif  NBR, NBR2, NDVI (with --indices)
  <prefix>_S2L2A_<start>_<end>_scenes.csv          acquisition days, cloud statistics, selection
  <prefix>_S2L2A_<start>_<end>_metadata.json       run parameters

Examples:
  python s2_burn_composite.py --aoi fire.gpkg --start 2020-06-01 --end 2020-07-25 --prefix pre
  python s2_burn_composite.py --bbox -108.65 39.25 -108.20 39.60 --start 2020-09-25 --end 2020-10-31

Requires: pystac-client planetary-computer odc-stac rioxarray geopandas dask rasterio
"""

from __future__ import annotations

import argparse
import json
import logging
import math
import sys
from datetime import date, datetime, timedelta
from pathlib import Path

import geopandas as gpd
import numpy as np
import pandas as pd
import planetary_computer
import pystac_client
import rioxarray
import xarray as xr
from odc.geo.geom import Geometry
from odc.stac import load as stac_load
from shapely.geometry import box, mapping, shape

log = logging.getLogger("s2_burn_composite")

STAC_URL = "https://planetarycomputer.microsoft.com/api/stac/v1"
COLLECTION = "sentinel-2-l2a"

DEFAULT_BANDS = ["B02", "B03", "B04", "B08", "B8A", "B11", "B12"]
BAND_NAMES = {
    "B01": "coastal", "B02": "blue", "B03": "green", "B04": "red",
    "B05": "rededge1", "B06": "rededge2", "B07": "rededge3",
    "B08": "nir", "B8A": "nir08", "B09": "watervapor",
    "B11": "swir16", "B12": "swir22",
}

DEFAULT_MASK_CLASSES = [0, 1, 8, 9, 10]
CLOUD_CLASSES = [8, 9, 10]
NODATA_CLASSES = [0]


def read_aoi(aoi_path: str | None = None,
             bbox: list[float] | None = None,
             layer: str | None = None) -> gpd.GeoDataFrame:
    """Return a single-row GeoDataFrame (EPSG:4326) from a vector file or a W S E N extent."""
    if aoi_path:
        path = Path(aoi_path).expanduser()
        if not path.exists():
            raise FileNotFoundError(path)
        gdf = gpd.read_file(path, layer=layer) if layer else gpd.read_file(path)
        if gdf.empty:
            raise ValueError(f"No features in {path}")
        if gdf.crs is None:
            log.warning("AOI has no CRS; assuming EPSG:4326")
            gdf = gdf.set_crs(4326)
        gdf = gdf.to_crs(4326)
        geom = gdf.geometry.union_all() if hasattr(gdf.geometry, "union_all") \
            else gdf.geometry.unary_union
        if not geom.is_valid:
            geom = geom.buffer(0)
    elif bbox:
        w, s, e, n = bbox
        if not (-180 <= w < e <= 180 and -90 <= s < n <= 90):
            raise ValueError("bbox must be W S E N in decimal degrees (EPSG:4326)")
        geom = box(w, s, e, n)
    else:
        raise ValueError("Provide either an AOI file or a bbox")
    return gpd.GeoDataFrame(geometry=[geom], crs=4326)


def utm_epsg(lon: float, lat: float) -> int:
    """EPSG code of the WGS84 UTM zone containing the point."""
    zone = int(math.floor((lon + 180) / 6) + 1)
    return (32600 if lat >= 0 else 32700) + zone


def search_items(aoi_4326, start: str, end: str, max_cloud: float):
    """Sentinel-2 L2A items over the AOI and dates, least cloudy first."""
    catalog = pystac_client.Client.open(
        STAC_URL, modifier=planetary_computer.sign_inplace)
    search = catalog.search(
        collections=[COLLECTION],
        intersects=mapping(aoi_4326),
        datetime=f"{start}/{end}",
        query={"eo:cloud_cover": {"lt": max_cloud}},
    )
    items = list(search.items())
    items.sort(key=lambda it: (it.properties.get("eo:cloud_cover", 100),
                               it.datetime))
    return items


def solar_day(utc: datetime, lon: float) -> date:
    """Local solar date, the rule odc-stac uses for groupby='solar_day'."""
    return (utc + timedelta(seconds=lon * 240)).date()


def baseline_offset(item) -> int:
    """DN offset to subtract: 1000 for processing baseline 04.00 or later, else 0."""
    pb = item.properties.get("s2:processing_baseline")
    try:
        return 1000 if pb is not None and float(pb) >= 4.0 else 0
    except ValueError:
        return 1000 if item.datetime.date() >= date(2022, 1, 25) else 0


def build_composite(
    aoi: gpd.GeoDataFrame,
    start: str,
    end: str,
    out_dir: str = ".",
    prefix: str = "AOI",
    bands: list[str] | None = None,
    resolution: float = 20,
    max_cloud: float = 10.0,
    aoi_cloud_check: bool = True,
    min_scenes: int = 3,
    zero_tol: float = 0.1,
    mask_classes: list[int] | None = None,
    composite: str = "median",
    buffer_m: float = 0,
    clip: bool = False,
    max_scenes: int | None = None,
    dtype: str = "float32",
    indices: bool = False,
    chunk: int = 2048,
) -> dict:
    """Search, select, mask and composite Sentinel-2 scenes; write the rasters and provenance.

    Scene selection: cloud cover is measured inside the AOI from the SCL layer. If at least
    min_scenes acquisition days are cloud-free (<= zero_tol %), only those are used; otherwise
    every day under max_cloud is used.
    """
    norm = []
    for b in (bands or DEFAULT_BANDS):
        b = b.upper().lstrip("B")
        norm.append("B8A" if b == "8A" else f"B{int(b):02d}")
    bands = norm
    mask_classes = DEFAULT_MASK_CLASSES if mask_classes is None else mask_classes
    out = Path(out_dir).expanduser()
    out.mkdir(parents=True, exist_ok=True)
    tag = f"{prefix}_S2L2A_{start.replace('-', '')}_{end.replace('-', '')}"

    aoi_geom = aoi.geometry.iloc[0]
    c = aoi_geom.centroid
    epsg = utm_epsg(c.x, c.y)
    aoi_utm = aoi.to_crs(epsg)
    if buffer_m:
        aoi_utm = gpd.GeoDataFrame(geometry=aoi_utm.buffer(buffer_m), crs=epsg)
    aoi_search = aoi_utm.to_crs(4326).geometry.iloc[0]
    geopoly = Geometry(aoi_utm.geometry.iloc[0], crs=f"EPSG:{epsg}")
    log.info("AOI centroid %.4f, %.4f -> EPSG:%d, %g m grid", c.x, c.y, epsg,
             resolution)

    items = search_items(aoi_search, start, end, max_cloud)
    if not items:
        raise RuntimeError(
            f"No Sentinel-2 scenes with cloud < {max_cloud}% between {start} "
            f"and {end}. Widen the date range or raise --max-cloud.")
    log.info("Found %d scenes (tile cloud < %g%%)", len(items), max_cloud)

    day_info: dict[date, dict] = {}
    for it in items:
        lon = shape(it.geometry).centroid.x if it.geometry else c.x
        d = solar_day(it.datetime, lon)
        rec = day_info.setdefault(d, {"ids": [], "tile_cloud": [], "offset": []})
        rec["ids"].append(it.id)
        rec["tile_cloud"].append(it.properties.get("eo:cloud_cover", np.nan))
        rec["offset"].append(baseline_offset(it))

    scl_lr = stac_load(items, bands=["SCL"], geopolygon=geopoly,
                       crs=f"EPSG:{epsg}", resolution=max(60, resolution),
                       groupby="solar_day", chunks={}, resampling="nearest",
                       fail_on_error=False)
    scl = (scl_lr["SCL"].rio.write_crs(epsg).rio.write_nodata(0)
           .rio.clip([aoi_utm.geometry.iloc[0]], drop=False))
    inside = scl.compute()
    valid = (~inside.isin(NODATA_CLASSES)).sum(("y", "x"))
    cloudy = inside.isin(CLOUD_CLASSES).sum(("y", "x"))
    aoi_cloud = (100 * cloudy / valid.where(valid > 0)).values
    coverage = (100 * valid / valid.max()).values

    rows = []
    for t, ac, cov in zip(scl.time.values, aoi_cloud, coverage):
        d = solar_day(pd.Timestamp(t).to_pydatetime(), c.x)
        info = day_info.get(d) or min(
            day_info.items(), key=lambda kv: abs((kv[0] - d).days))[1]
        rows.append({
            "time": pd.Timestamp(t), "solar_date": d.isoformat(),
            "tile_cloud_pct": float(np.nanmean(info["tile_cloud"])),
            "aoi_cloud_pct": float(ac) if np.isfinite(ac) else np.nan,
            "aoi_coverage_pct": float(cov),
            "dn_offset": max(set(info["offset"]), key=info["offset"].count),
            "item_ids": ";".join(info["ids"]),
        })
    df = pd.DataFrame(rows)
    df = df[df["aoi_coverage_pct"] > 1].copy()

    cloud_col = "aoi_cloud_pct" if aoi_cloud_check else "tile_cloud_pct"
    df["selected"] = False
    zero = df[df[cloud_col] <= zero_tol]
    ok = df[df[cloud_col] < max_cloud]
    if len(zero) >= min_scenes:
        chosen, tier = zero, f"cloud-free (<= {zero_tol}%)"
    elif len(ok) > 0:
        chosen, tier = ok, f"< {max_cloud}% cloud"
    else:
        raise RuntimeError(
            f"No scenes with {cloud_col} < {max_cloud}% over the AOI. "
            "Widen the date range, or use --no-aoi-cloud-check.")
    chosen = chosen.sort_values([cloud_col, "time"])
    if max_scenes:
        chosen = chosen.head(max_scenes)
    df.loc[chosen.index, "selected"] = True
    log.info("Using %d of %d acquisition days (%s, by %s)", len(chosen),
             len(df), tier, cloud_col)
    if len(chosen) < 3 and composite == "median":
        log.warning("Only %d scene(s) - median will be weakly constrained.",
                    len(chosen))
    for _, r in chosen.iterrows():
        log.info("  %s  tile %.2f%%  AOI %.2f%%", r.solar_date,
                 r.tile_cloud_pct, r.aoi_cloud_pct)

    ds = stac_load(
        items, bands=bands + ["SCL"], geopolygon=geopoly, crs=f"EPSG:{epsg}",
        resolution=resolution, groupby="solar_day",
        chunks={"x": chunk, "y": chunk},
        resampling={"SCL": "nearest", "*": "average" if resolution > 10
                    else "bilinear"},
        fail_on_error=False,
    )
    ds = ds.sel(time=chosen["time"].values).sortby("time")

    offsets = xr.DataArray(
        chosen.set_index("time").loc[ds.time.values, "dn_offset"].values
        .astype("float32"), dims="time", coords={"time": ds.time})
    good = ~ds["SCL"].isin(mask_classes)
    refl = {}
    for b in bands:
        dn = ds[b].astype("float32")
        r = ((dn - offsets) / 10000.0).clip(min=0)
        refl[b] = r.where(good & (ds[b] > 0))
    stack = xr.Dataset(refl)

    if composite == "median":
        stack = stack.chunk({"time": -1})
        comp = stack.median("time", skipna=True)
        count = stack[bands[-1]].notnull().sum("time").astype("uint16")
    else:
        comp, count = None, None

    def finalise(da: xr.DataArray) -> xr.DataArray:
        da = da.rio.write_crs(epsg)
        if da.dtype.kind in "ui":
            da = da.rio.write_nodata(65535)
        if clip:
            da = da.rio.clip([aoi_utm.geometry.iloc[0]], drop=True)
        return da

    def write(da: xr.DataArray, path: Path, names: list[str], kind="refl"):
        if kind == "refl" and dtype == "uint16":
            da = (da * 10000).round().fillna(0).clip(0, 65535).astype("uint16")
            nodata = 0
        elif kind == "count":
            nodata = None
        else:
            da = da.astype("float32")
            nodata = np.nan
        if nodata is not None:
            da = da.rio.write_nodata(nodata, encoded=False)
        da.attrs["long_name"] = tuple(names)
        da = da.compute()
        da.rio.to_raster(path, driver="COG", compress="DEFLATE",
                         predictor=3 if da.dtype.kind == "f" else 2,
                         BIGTIFF="IF_SAFER")
        log.info("Wrote %s", path)

    long_names = [f"{b}_{BAND_NAMES.get(b, b)}" for b in bands]
    res_tag = f"{int(resolution)}m"
    written = []
    if composite == "median":
        arr = finalise(comp.to_array("band").transpose("band", "y", "x"))
        log.info("Computing median composite %s x %s px ...",
                 arr.sizes["x"], arr.sizes["y"])
        p = out / f"{tag}_median_{res_tag}.tif"
        write(arr, p, long_names)
        written.append(str(p))
        p = out / f"{tag}_validcount.tif"
        write(finalise(count), p, ["clear_observations"], kind="count")
        written.append(str(p))
        if indices:
            idx = burn_indices(comp)
            if idx is not None:
                p = out / f"{tag}_indices_{res_tag}.tif"
                write(finalise(idx.to_array("band").transpose("band", "y", "x")),
                      p, list(idx.data_vars), kind="index")
                written.append(str(p))
    else:
        for t in stack.time.values:
            d = pd.Timestamp(t).strftime("%Y%m%d")
            arr = finalise(stack.sel(time=t).to_array("band")
                           .transpose("band", "y", "x"))
            p = out / f"{prefix}_S2L2A_{d}_{res_tag}.tif"
            write(arr, p, long_names)
            written.append(str(p))

    df.to_csv(out / f"{tag}_scenes.csv", index=False)
    meta = {
        "created": datetime.now().isoformat(timespec="seconds"),
        "source": f"{STAC_URL} / {COLLECTION}",
        "start": start, "end": end, "bands": bands, "resolution_m": resolution,
        "crs": f"EPSG:{epsg}", "composite": composite,
        "max_cloud_pct": max_cloud, "cloud_metric": cloud_col,
        "selection_tier": tier, "scl_masked_classes": mask_classes,
        "n_days_found": int(len(df)), "n_days_used": int(len(chosen)),
        "buffer_m": buffer_m, "clipped_to_aoi": clip, "dtype": dtype,
        "reflectance": "harmonised BOA reflectance (DN - offset)/10000",
        "outputs": written,
    }
    with open(out / f"{tag}_metadata.json", "w") as f:
        json.dump(meta, f, indent=2, default=str)
    return meta


def burn_indices(comp: xr.Dataset) -> xr.Dataset | None:
    """NBR, NBR2 and NDVI from a composite (NBR uses B8A when present)."""
    nir = comp["B8A"] if "B8A" in comp else comp.get("B08")
    out = {}
    if nir is not None and "B12" in comp:
        out["NBR"] = (nir - comp["B12"]) / (nir + comp["B12"])
    if "B11" in comp and "B12" in comp:
        out["NBR2"] = (comp["B11"] - comp["B12"]) / (comp["B11"] + comp["B12"])
    if "B08" in comp and "B04" in comp:
        out["NDVI"] = (comp["B08"] - comp["B04"]) / (comp["B08"] + comp["B04"])
    if not out:
        log.warning("Bands needed for indices not present; skipping.")
        return None
    return xr.Dataset(out)


def valid_date(s: str) -> str:
    try:
        return datetime.strptime(s, "%Y-%m-%d").strftime("%Y-%m-%d")
    except ValueError:
        raise argparse.ArgumentTypeError(f"Not a YYYY-MM-DD date: {s}")


def interactive_args() -> list[str]:
    print("Sentinel-2 burn-scar composite (Planetary Computer)\n"
          "Burn Perimeter for ENVI - ASPRS UNC Charlotte Student Chapter\n")
    argv = []
    src = input("AOI file path (GeoJSON/GPKG/SHP), or press Enter to type an "
                "extent: ").strip().strip('"')
    if src:
        argv += ["--aoi", src]
    else:
        ext = input("Extent W S E N (decimal degrees): ").replace(",", " ")
        argv += ["--bbox", *ext.split()]
    argv += ["--start", input("Start date (YYYY-MM-DD): ").strip()]
    argv += ["--end", input("End date   (YYYY-MM-DD): ").strip()]
    pre = input("Output prefix [AOI]: ").strip()
    if pre:
        argv += ["--prefix", pre]
    od = input("Output folder [.]: ").strip().strip('"')
    if od:
        argv += ["--out-dir", od]
    return argv


def parse_args(argv=None):
    p = argparse.ArgumentParser(
        description="Sentinel-2 L2A median composite for burn-scar mapping "
                    "(Microsoft Planetary Computer). Burn Perimeter for ENVI, "
                    "ASPRS UNC Charlotte Student Chapter.",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter)
    g = p.add_mutually_exclusive_group(required=True)
    g.add_argument("--aoi", help="AOI vector file (.geojson, .gpkg, .shp, ...)")
    g.add_argument("--bbox", nargs=4, type=float, metavar=("W", "S", "E", "N"),
                   help="AOI extent in decimal degrees (EPSG:4326)")
    p.add_argument("--layer", help="Layer name inside a GPKG")
    p.add_argument("--start", required=True, type=valid_date, help="YYYY-MM-DD")
    p.add_argument("--end", required=True, type=valid_date, help="YYYY-MM-DD")
    p.add_argument("--out-dir", default=".", help="Output folder")
    p.add_argument("--prefix", default="AOI", help="Output file prefix")
    p.add_argument("--bands", nargs="+", default=DEFAULT_BANDS,
                   help="Sentinel-2 bands to export")
    p.add_argument("--resolution", type=float, default=20, choices=[10, 20, 30, 60],
                   help="Output pixel size (m)")
    p.add_argument("--max-cloud", type=float, default=10.0,
                   help="Max cloud cover %% (scene metadata and AOI)")
    p.add_argument("--min-scenes", type=int, default=3,
                   help="Use only cloud-free scenes if at least this many exist")
    p.add_argument("--zero-tol", type=float, default=0.1,
                   help="AOI cloud %% treated as 'cloud-free'")
    p.add_argument("--no-aoi-cloud-check", action="store_true",
                   help="Select on tile-level eo:cloud_cover only")
    p.add_argument("--mask-classes", nargs="+", type=int,
                   default=DEFAULT_MASK_CLASSES, help="SCL classes to mask")
    p.add_argument("--composite", choices=["median", "none"], default="median",
                   help="'none' writes each masked scene separately")
    p.add_argument("--max-scenes", type=int, default=None,
                   help="Cap on the number of (least cloudy) scenes used")
    p.add_argument("--buffer", type=float, default=0,
                   help="Buffer the AOI by this many metres")
    p.add_argument("--clip", action="store_true",
                   help="Mask pixels outside the AOI polygon (default: bbox)")
    p.add_argument("--dtype", choices=["float32", "uint16"], default="float32",
                   help="float32 reflectance 0-1, or uint16 reflectance x10000")
    p.add_argument("--indices", action="store_true",
                   help="Also write NBR, NBR2, NDVI from the composite")
    p.add_argument("-v", "--verbose", action="store_true")
    a = p.parse_args(argv)
    if a.start >= a.end:
        p.error("--start must be before --end")
    return a


def main(argv=None):
    if argv is None and len(sys.argv) == 1:
        argv = interactive_args()
    a = parse_args(argv)
    logging.basicConfig(level=logging.DEBUG if a.verbose else logging.INFO,
                        format="%(asctime)s %(levelname)s %(message)s",
                        datefmt="%H:%M:%S")
    aoi = read_aoi(a.aoi, a.bbox, a.layer)
    meta = build_composite(
        aoi, a.start, a.end, out_dir=a.out_dir, prefix=a.prefix,
        bands=a.bands, resolution=a.resolution, max_cloud=a.max_cloud,
        aoi_cloud_check=not a.no_aoi_cloud_check, min_scenes=a.min_scenes,
        zero_tol=a.zero_tol, mask_classes=a.mask_classes,
        composite=a.composite, buffer_m=a.buffer, clip=a.clip,
        max_scenes=a.max_scenes, dtype=a.dtype, indices=a.indices)
    print(json.dumps({k: meta[k] for k in
                      ("selection_tier", "n_days_used", "crs", "outputs")},
                     indent=2))


if __name__ == "__main__":
    main()
