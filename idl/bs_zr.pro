; bs_zr.pro -- scene-normalised (Zc, default) or ring-normalised (Zr) features for the burn-perimeter
; random forest.  NORM='scene' (default): robust z-scores against all valid land in the scene - the
; setting chosen on 10 Dec after testing against NV5's First Point boundary (Zr failed Pine Gulch ->
; First Point because the ring around First Point is mostly farmland).  NORM='ring': the old Zr.
; Needs bs_core.pro (model_comparison\idl). The array routines here make no ENVI calls, so they
; also run in GDL; bs_make_features_zr is the ENVI wrapper.
;
; Zr = 10 change indices (dNBR, RdNBR, RBR, dNBR2, dMIRBI, dNDVI, dNDMI, dTCB, dTCG, dTCW), each turned
; into a robust z-score against the unburned land in a 1-6 km ring around the provisional burn,
; plus the 5x5 mean of the z-scores of dNBR, RBR, dNBR2 and dNDMI (14 bands). Every band is mapped with
; the fixed z range [-5, 25], identical for every fire, onto [0.01, 1] - NOT [0, 1]: ENVI Machine
; Learning classification treats a pixel with any band exactly 0 as no data ("Unclassified"), and burned
; pixels routinely clip at the bottom (the dMIRBI z-score falls below -5). The 0.01 floor is a monotonic
; change, so a random forest makes the same decisions as with variants.py's [0, 1] features.
;
;   .compile bs_core.pro
;   .compile bs_zr.pro

FUNCTION bs_zr_change_names
  COMPILE_OPT IDL2
  RETURN, ['dnbr','rdnbr','rbr','dnbr2','dmirbi','dndvi','dndmi','dtcb','dtcg','dtcw']
END

FUNCTION bs_zr_names
  COMPILE_OPT IDL2
  RETURN, ['z_' + bs_zr_change_names(), 'ctx_z_' + ['dnbr','rbr','dnbr2','dndmi']]
END

; robust median / sigma (1.4826 x MAD) with a small floor, as consts.robust
FUNCTION bs_zr_robust, x, FLOOR=fl
  COMPILE_OPT IDL2
  IF N_ELEMENTS(fl) EQ 0 THEN fl = 1e-4
  med = MEDIAN(x, /EVEN)
  sig = 1.4826 * MEDIAN(ABS(x - med), /EVEN)
  RETURN, [med, sig > fl]
END

; bs_calibrate (bs_core) with the coarse grid and ring given in metres, so it behaves the same at
; any pixel size. Defaults = the configuration validated in lofo_experiment on the 20 m composites:
; 200 m coarse cells and a 1-6 km ring. (The Python experiment used 10-pixel cells with radii computed
; for 100 m cells; at 20 m that is exactly 200 m cells and a 1-6 km ring.)
FUNCTION bs_calibrate_px, x, land, PX=px, K_CAL=k_cal, RING_M=ring_m, CELL_M=cell_m
  COMPILE_OPT IDL2
  IF N_ELEMENTS(px) EQ 0 THEN px = 20.0
  IF N_ELEMENTS(k_cal) EQ 0 THEN k_cal = 3.0
  IF N_ELEMENTS(ring_m) EQ 0 THEN ring_m = [1000.0, 6000.0]
  IF N_ELEMENTS(cell_m) EQ 0 THEN cell_m = 200.0
  f = ROUND(cell_m / px) > 1
  d = SIZE(x, /DIMENSIONS)
  il = WHERE(land, nl)
  IF nl LT 100 THEN MESSAGE, 'Too few valid pixels to calibrate.'
  ms = bs_robust(x[il])
  FOR it=0, 3 DO BEGIN
    prov = land AND ((x - ms[0]) / ms[1] GT k_cal)
    prov = bs_remove_small(prov, LONG(1e4 / px^2))
    IF TOTAL(prov) EQ 0 THEN BREAK
    c = bs_coarse_any(prov, f)
    cell = px * f
    inner = bs_up(bs_dilate(c, ring_m[0] / cell), f, d[0], d[1])
    outer = bs_up(bs_dilate(c, ring_m[1] / cell), f, d[0], d[1])
    ring = land AND (inner EQ 0) AND outer
    IF TOTAL(ring) LT 2000 THEN ring = land AND (inner EQ 0)
    IF TOTAL(ring) LT 2000 THEN BREAK
    new = bs_robust(x[WHERE(ring)])
    conv = ABS(new[0] - ms[0]) LT 0.05 * new[1]
    ms = new
    IF conv THEN BREAK
  ENDFOR
  RETURN, ms
END

; 1-6 km ring (defaults, see bs_calibrate_px) around the provisional burn (self-calibrating
; combo > 3, patches >= 1 ha). COMBO (out): the self-calibrating combo z-score (RBR + dNBR2),
; reused as the second opinion.
FUNCTION bs_zr_ring, rbr, dnbr2, land, PX=px, COMBO=combo, RING_M=ring_m, CELL_M=cell_m
  COMPILE_OPT IDL2
  IF N_ELEMENTS(ring_m) EQ 0 THEN ring_m = [1000.0, 6000.0]
  IF N_ELEMENTS(cell_m) EQ 0 THEN cell_m = 200.0
  c1 = bs_calibrate_px(rbr, land, PX=px, RING_M=ring_m, CELL_M=cell_m)
  c2 = bs_calibrate_px(dnbr2, land, PX=px, RING_M=ring_m, CELL_M=cell_m)
  combo = ((rbr - c1[0]) / c1[1] + (dnbr2 - c2[0]) / c2[1]) / 2.0
  d = SIZE(rbr, /DIMENSIONS)
  f = ROUND(cell_m / px) > 1
  prov = bs_remove_small(land AND (combo GT 3.0), LONG(1e4 / px^2))
  c = bs_coarse_any(prov, f)
  cell = px * f
  inner = bs_up(bs_dilate(c, ring_m[0] / cell), f, d[0], d[1])
  outer = bs_up(bs_dilate(c, ring_m[1] / cell), f, d[0], d[1])
  ring = land AND (inner EQ 0) AND outer
  IF TOTAL(ring) LE 2000 THEN ring = land AND (inner EQ 0)
  RETURN, ring
END

; pre, post: [nx,ny,7] reflectance 0-1 (B2,B3,B4,B8,B8A,B11,B12). PX: pixel size in metres.
; Returns [nx,ny,14] Zr features in [0,1] (invalid pixels = -9999).
; VALID, WATER, RING (out): masks.  STATS (out): [2,10] ring median / sigma per change index.
; RAW3 (out): [nx,ny,3] raw dNBR, RBR, dNBR2.  COMBO (out): self-calibrating combo z-score.
FUNCTION bs_zr_features, pre, post, PX=px, VALID=valid, WATER=water, RING=ring, STATS=stats, $
  NAMES=names, RAW3=raw3, COMBO=combo, NORM=norm
  COMPILE_OPT IDL2
  IF N_ELEMENTS(px) EQ 0 THEN px = 20.0
  IF N_ELEMENTS(norm) EQ 0 THEN norm = 'scene'
  dims = SIZE(pre, /DIMENSIONS)
  nx = dims[0] & ny = dims[1]
  valid = BYTARR(nx, ny) + 1B
  FOR ib=0,6 DO valid = valid AND FINITE(pre[*,*,ib]) AND (pre[*,*,ib] GT 0) AND $
    FINITE(post[*,*,ib]) AND (post[*,*,ib] GT 0)
  bad = WHERE(valid EQ 0, nbad)
  p = pre & q = post
  IF nbad GT 0 THEN FOR ib=0,6 DO BEGIN
    t = p[*,*,ib] & t[bad] = 1.0 & p[*,*,ib] = t
    t = q[*,*,ib] & t[bad] = 1.0 & q[*,*,ib] = t
  ENDFOR
  SA = bs_single(p) & SB = bs_single(q)
  water = valid AND ((bs_nd(p[*,*,1], p[*,*,5]) GT 0.3) OR (bs_nd(q[*,*,1], q[*,*,5]) GT 0.3))
  IF nbad GT 0 THEN FOR i=0, N_TAGS(SA)-1 DO BEGIN
    t = SA.(i) & t[bad] = 0.0 & SA.(i) = t
    t = SB.(i) & t[bad] = 0.0 & SB.(i) = t
  ENDFOR
  p = 0 & q = 0
  land = valid AND (water EQ 0)
  cn = bs_zr_change_names()
  nc = N_ELEMENTS(cn)
  raw = FLTARR(nx, ny, nc)
  FOR k=0, nc-1 DO BEGIN
    r = bs_raw_feature(cn[k], SA, SB, 0, 0, valid)
    IF nbad GT 0 THEN r[bad] = 0.0
    raw[*,*,k] = r
  ENDFOR
  raw3 = raw[*,*,[0,2,3]]
  ring = bs_zr_ring(raw[*,*,2], raw[*,*,3], land, PX=px, COMBO=combo)
  IF STRLOWCASE(norm) EQ 'ring' THEN BEGIN
    ir = WHERE(ring, nr)
    IF nr LT 1000 THEN MESSAGE, 'Ring around the burn is too small (' + STRTRIM(nr,2) + ' px); check the inputs.'
  ENDIF ELSE BEGIN
    ir = WHERE(land, nr)                    ; Zc: all valid, non-water land in the scene
    IF nr LT 1000 THEN MESSAGE, 'Too little valid land (' + STRTRIM(nr,2) + ' px); check the inputs.'
  ENDELSE
  stats = FLTARR(2, nc)
  names = bs_zr_names()
  out = FLTARR(nx, ny, N_ELEMENTS(names))
  z = FLTARR(nx, ny, nc)
  FOR k=0, nc-1 DO BEGIN
    r = raw[*,*,k]
    stats[*,k] = bs_zr_robust(r[ir])
    z[*,*,k] = (r - stats[0,k]) / stats[1,k]
  ENDFOR
  raw = 0
  w = SMOOTH(FLOAT(valid), 5, /EDGE_TRUNCATE)
  ok = WHERE(w GT 0, nok)
  ictx = [0, 2, 3, 6]                       ; dnbr, rbr, dnbr2, dndmi
  ; map z in [-5, 25] onto [0.01, 1]: never exactly 0 (ENVI ML treats 0 as no data)
  FOR k=0, nc-1 DO out[*,*,k] = 0.01 + 0.99 * (((z[*,*,k] + 5.0) / 30.0 > 0.0) < 1.0)
  FOR j=0, 3 DO BEGIN
    m = SMOOTH(z[*,*,ictx[j]] * valid, 5, /EDGE_TRUNCATE)
    c = FLTARR(nx, ny)
    IF nok GT 0 THEN c[ok] = m[ok] / w[ok]
    out[*,*,nc+j] = 0.01 + 0.99 * (((c + 5.0) / 30.0 > 0.0) < 1.0)
  ENDFOR
  IF nbad GT 0 THEN FOR k=0, N_ELEMENTS(names)-1 DO BEGIN
    t = out[*,*,k] & t[bad] = -9999.0 & out[*,*,k] = t
  ENDFOR
  RETURN, out
END

; ----------------------------------------------------------------------------- ENVI wrapper
; Reads a pre and a post image (7 bands B2,B3,B4,B8,B8A,B11,B12 on the same grid), works out whether
; they are 0-1 reflectance or 0-10000 integers, and writes into out_dir:
;   features_Zc.dat  (or features_Zr.dat with NORM='ring'; 14 bands, [0.01,1], -9999 = no data)
;   mask.dat         (0 no data, 1 land, 2 water)
;   dnbr_rbr.dat     (raw dNBR, RBR, dNBR2 - for the self-calibrating second opinion)
;   zscore_combo.dat (self-calibrating combo score; finish with bs_finish, CORE=5, LOW=2)
;   features_Zc_info.txt (inputs, scaling, ring size and the normalisation statistics)
; BOA_OFFSET: 1000 only for raw, non-harmonised Sentinel-2 L2A from processing baseline 04.00+.
PRO bs_make_features_zr, pre_file, post_file, out_dir, BOA_OFFSET=off, NORM=norm, FEATURE_FILE=ffile
  COMPILE_OPT IDL2
  IF N_ELEMENTS(off) EQ 0 THEN off = 0.0
  IF N_ELEMENTS(norm) EQ 0 THEN norm = 'scene'
  tag = (STRLOWCASE(norm) EQ 'ring') ? 'Zr' : 'Zc'
  e = bs_env()
  pr = e.OpenRaster(pre_file) & po = e.OpenRaster(post_file)
  nx = pr.NCOLUMNS & ny = pr.NROWS
  IF (po.NCOLUMNS NE nx) OR (po.NROWS NE ny) THEN MESSAGE, 'Pre and post grids differ; resample first.'
  IF (pr.NBANDS NE 7) OR (po.NBANDS NE 7) THEN MESSAGE, 'Expected 7 bands: B2,B3,B4,B8,B8A,B11,B12.'
  IF ~bs_same_grid(pr, po) THEN MESSAGE, 'Pre and post differ in CRS, origin or pixel size.'
  px = ABS((pr.SPATIALREF).PIXEL_SIZE[0])
  pre = FLTARR(nx, ny, 7, /NOZERO) & post = FLTARR(nx, ny, 7, /NOZERO)
  FOR b=0,6 DO BEGIN
    pre[*,*,b] = FLOAT(bs_read_band(pr, b))
    post[*,*,b] = FLOAT(bs_read_band(po, b))
  ENDFOR
  ; 0-1 reflectance (Planetary Computer composites) or 0-10000 integers (GEE exports)?
  nir = pre[*,*,4]
  iv = WHERE(FINITE(nir) AND (nir GT 0), niv)
  IF niv EQ 0 THEN MESSAGE, 'Pre image has no valid pixels.'
  scale = (MEDIAN(nir[iv]) GT 2.0) ? 10000.0 : 1.0
  IF scale EQ 1.0 AND off NE 0 THEN MESSAGE, 'BOA_OFFSET applies to 0-10000 data only.'
  pre = (pre - off) / scale & post = (post - off) / scale
  feat = bs_zr_features(pre, post, PX=px, VALID=valid, WATER=water, RING=ring, STATS=stats, $
    NAMES=names, RAW3=raw3, COMBO=combo, NORM=norm)
  pre = 0 & post = 0
  FILE_MKDIR, out_dir
  ffile = FILEPATH('features_' + tag + '.dat', ROOT_DIR=out_dir)
  bs_save, feat, ffile, pr, NAMES=names, IGNORE=-9999.0
  feat = 0
  mask = BYTE(valid) + BYTE(water)
  bs_save, mask, FILEPATH('mask.dat', ROOT_DIR=out_dir), pr, NAMES=['0 nodata 1 land 2 water']
  bs_save, raw3, FILEPATH('dnbr_rbr.dat', ROOT_DIR=out_dir), pr, NAMES=['dNBR','RBR','dNBR2']
  combo[WHERE(mask EQ 0, /NULL)] = -9999.0
  bs_save, combo, FILEPATH('zscore_combo.dat', ROOT_DIR=out_dir), pr, NAMES=['z-score combo'], IGNORE=-9999.0
  OPENW, u, FILEPATH('features_' + tag + '_info.txt', ROOT_DIR=out_dir), /GET_LUN
  PRINTF, u, 'normalisation: ' + norm + ' (' + tag + ')'
  PRINTF, u, 'pre:  ' + pre_file
  PRINTF, u, 'post: ' + post_file
  PRINTF, u, 'pixel size (m): ', px, '   input scale: ', scale, '   BOA offset: ', off
  PRINTF, u, 'valid share: ', MEAN(valid), '   water share of valid: ', TOTAL(water) / (TOTAL(valid) > 1)
  PRINTF, u, 'ring pixels: ', TOTAL(ring, /INT), '  (', TOTAL(ring) * px^2 / 1e4, ' ha)'
  cn = bs_zr_change_names()
  FOR k=0, N_ELEMENTS(cn)-1 DO PRINTF, u, tag + ' median / sigma  ', cn[k], stats[0,k], stats[1,k], $
    FORMAT='(A,A-8,2F11.5)'
  FREE_LUN, u
  PRINT, tag, ' features (14 bands) saved in ', out_dir, '  ring ', TOTAL(ring) * px^2 / 1e4, ' ha'
  ; no bs_close here: OpenRaster returns the caller's own object when the file is already open in ENVI,
  ; so closing pr / po would destroy the caller's input rasters (it did, in burnperimeter)
END
