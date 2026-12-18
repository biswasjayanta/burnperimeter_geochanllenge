; burnperimeter.pro -- the ENVI tool: pre- and post-fire image (+ fire location) -> burn scar and fire
; perimeter (rasters + shapefiles + summary). Wrapped as the ENVI task 'BurnPerimeter'
; (BurnPerimeter.task) and added to the Toolbox by burnperimeter_extensions_init.pro.
; Needs bs_core.pro, bs_envi.pro and bs_zr.pro (compiled, or in the same .sav).
;
; Method (validated in lofo_experiment):
;   1. 14 scene-normalised (Zc) burn-change features from the two images        (bs_zr.pro)
;   2. ENVI random forest trained on 81 WFIGS fires (perimeter labels) + 1,500 mined hard negatives
;      per fire (HNM-1500, train_final_hnm.pro)                                  -> burned / not
;   3. clean-up: 3x3 majority, 20 m closing, patches < 0.5 ha removed, water removed; the FIRE is the
;      group of patches (bridged across GROUP_GAP_M gaps, default 200 m) touching a 1 km circle around the
;      fire location (200 m chosen on 19 validation fires, 15 Dec: rf100_model\experiments\results\hnm1500_grid);
;      unburned islands < 2 ha filled; outer perimeter = scar with all holes filled
;   4. second opinion, no training: self-calibrating combo index (RBR + dNBR2 z-scores), 5 / 1.5 sigma,
;      same clean-up. Large disagreement -> the summary asks for a visual check.
; Optional: REFERENCE_PERIMETER (shapefile / ENVI vector) -> accuracy.txt + accuracy_agreement.dat.
; Without a fire location the largest burned group in the scene is used (with a warning: near farmland
; that can be a harvested field - it was, on First Point).

; Same chain as bs_postprocess (bs_core), but the main event is chosen by the fire location.
; SEED_CR: [column, row] of the fire location (omit -> largest group). SEED_M: search radius (m).
; GAP_M: patches closer than this belong to the same fire (default 60 m; the RF result uses 200 m).
; SEED_STATUS (out): 'location', 'location (nearest)', or 'largest'.
FUNCTION bs_postprocess_seed, score, land, water, CORE=core_t, LOW=low_t, PX=px, SEED_CR=seed, $
  SEED_M=seed_m, OUTER=outer, PERIMETER=per, SEED_STATUS=status, GAP_M=gap_m
  COMPILE_OPT IDL2
  IF N_ELEMENTS(core_t) EQ 0 THEN core_t = 0.5
  IF N_ELEMENTS(low_t) EQ 0 THEN low_t = core_t
  IF N_ELEMENTS(px) EQ 0 THEN px = 20.0
  IF N_ELEMENTS(seed_m) EQ 0 THEN seed_m = 1000.0
  IF N_ELEMENTS(gap_m) EQ 0 THEN gap_m = 60.0
  close_px = 20.0 / px & gap_px = gap_m / px
  min_patch = ROUND(5000.0 / px^2) & min_island = ROUND(20000.0 / px^2)
  d = SIZE(score, /DIMENSIONS)
  notw = water EQ 0
  b = bs_hysteresis(score, core_t, low_t, land)
  b = SMOOTH(FLOAT(b), 3, /EDGE_TRUNCATE) GT 0.5
  b = bs_morph_close(b, close_px) AND notw
  b = bs_remove_small(b, min_patch)
  status = 'largest'
  IF TOTAL(b) GT 0 THEN BEGIN
    glab = bs_label(bs_dilate(b, gap_px / 2.0), /EIGHT)
    keep = !NULL
    IF N_ELEMENTS(seed) EQ 2 THEN BEGIN
      col = LINDGEN(d[0], d[1]) MOD d[0] & row = LINDGEN(d[0], d[1]) / d[0]
      dist = SQRT((col - seed[0])^2.0 + (row - seed[1])^2.0) * px
      ih = WHERE((dist LE seed_m) AND (glab GT 0), nh)
      IF nh GT 0 THEN BEGIN
        keep = glab[ih] & status = 'location'
      ENDIF ELSE BEGIN                      ; nothing within the radius: take the nearest group
        ib = WHERE(glab GT 0) & mn = MIN(dist[ib], j)
        keep = glab[ib[j]] & status = 'location (nearest, ' + STRTRIM(ROUND(mn), 2) + ' m away)'
      ENDELSE
    ENDIF ELSE BEGIN
      area = HISTOGRAM(glab[WHERE(b)], MIN=0, MAX=MAX(glab))
      area[0] = 0 & mx = MAX(area, best) & keep = best
    ENDELSE
    hit = BYTARR(MAX(glab) + 1) & hit[keep] = 1B & hit[0] = 0B
    b = b AND hit[glab]
  ENDIF
  scar = bs_fill_holes(b, min_island) AND notw
  per = bs_morph_close(scar, gap_px / 2.0) OR scar
  per = bs_remove_small(bs_fill_holes(per, min_island), min_patch)
  outer = bs_fill_holes(per, 2147483647L)
  RETURN, scar
END

; Optional accuracy check: rasterises a reference perimeter (shapefile / any ENVI vector) on the tool's grid.
; REF: ENVIVector object or file path. GRID: an ENVIRaster on the output grid. NOTE (out): what was done.
FUNCTION bs_reference_mask, ref, grid, NOTE=note
  COMPILE_OPT IDL2
  e = ENVI(/CURRENT)
  vec = ISA(ref, 'ENVIVector') ? ref : e.OpenVector(ISA(ref, 'ENVIURI') ? ref.URI : STRING(ref))
  note = 'reference: ' + vec.URI
  ; bring the reference into the image's coordinate system (GenerateMaskFromVector's documentation does
  ; not say that it reprojects); if that fails, use it as it is
  CATCH, err
  IF err EQ 0 THEN BEGIN
    t = ENVITask('ReprojectVector')
    t.INPUT_VECTOR = vec
    t.COORD_SYS = ENVICoordSys(COORD_SYS_STR=(grid.SPATIALREF).COORD_SYS_STR)
    t.OUTPUT_VECTOR_URI = e.GetTemporaryFilename('shp')
    t.Execute
    vec = t.OUTPUT_VECTOR
    note = note + ' (reprojected to the image coordinate system)'
  ENDIF ELSE note = note + ' (not reprojected: ' + !ERROR_STATE.MSG + ')'
  CATCH, /CANCEL
  m = ENVITask('GenerateMaskFromVector')
  m.INPUT_RASTER = grid
  m.INPUT_VECTOR = vec
  m.Execute
  RETURN, bs_read_band(m.OUTPUT_RASTER, 0) NE 0
END

; classification raster with its own colours (lut: 3 x nclasses bytes)
PRO bs_save_classes, data, uri, ref, names, lut
  COMPILE_OPT IDL2
  IF FILE_TEST(uri) THEN FILE_DELETE, uri, /QUIET
  hdr = FILE_DIRNAME(uri) + PATH_SEP() + FILE_BASENAME(uri, '.dat') + '.hdr'
  IF FILE_TEST(hdr) THEN FILE_DELETE, hdr, /QUIET
  md = ENVIRasterMetadata()
  md.AddItem, 'classes', N_ELEMENTS(names)
  md.AddItem, 'class names', names
  md.AddItem, 'class lookup', lut
  r = ENVIRaster(BYTE(data), URI=uri, SPATIALREF=ref.SPATIALREF, METADATA=md, INTERLEAVE='bsq')
  r.Save
  r.Close
END

; Accuracy of a perimeter against a reference mask (both on the same grid). Returns summary lines.
FUNCTION bs_accuracy_lines, outer, refm, valid, px, outer2
  COMPILE_OPT IDL2
  ha = px^2 / 1e4
  m = bs_metrics(outer, refm, valid)
  m2 = bs_metrics(outer2, refm, valid)
  b60 = bs_boundary_f(outer, refm, valid, 60.0 / px)
  b150 = bs_boundary_f(outer, refm, valid, 150.0 / px)
  ar = TOTAL(refm) * ha & at = TOTAL(outer) * ha
  RETURN, ['ACCURACY AGAINST THE REFERENCE PERIMETER (holes in both filled; valid pixels only)', $
    STRING('  reference area (ha):                    ', ar, FORMAT='(A, F12.1)'), $
    STRING('  tool area (ha) / ratio to reference:    ', at, at / (ar > 1e-6), FORMAT='(A, F12.1, "  (", F5.2, "x)")'), $
    STRING('  IoU (area overlap / area union):        ', m[3], FORMAT='(A, F12.3)'), $
    STRING('  F1 (Dice):                              ', m[2], FORMAT='(A, F12.3)'), $
    STRING('  precision (share of tool area in ref):  ', m[0], FORMAT='(A, F12.3)'), $
    STRING('  recall (share of ref area found):       ', m[1], FORMAT='(A, F12.3)'), $
    STRING('  boundary F-score within 60 m / 150 m:   ', b60, b150, FORMAT='(A, F12.3, " /", F6.3)'), $
    STRING('  self-calibrating second opinion IoU:    ', m2[3], FORMAT='(A, F12.3)'), $
    '  agreement map: accuracy_agreement.dat (green both, red tool only, blue reference only)']
END

PRO bs_write_summary, file, lines
  COMPILE_OPT IDL2
  OPENW, u, file, /GET_LUN
  FOREACH l, lines DO PRINTF, u, l
  FREE_LUN, u
END

PRO burnperimeter, INPUT_PRE_RASTER=pre_r, INPUT_POST_RASTER=post_r, SEED_LON=lon, SEED_LAT=lat, $
  OUTPUT_DIRECTORY=out_dir, MODEL_URI=model_uri, BOA_OFFSET=off, REFERENCE_PERIMETER=ref_in, $
  OUTPUT_PERIMETER_SHP=per_shp, OUTPUT_SCAR_SHP=scar_shp, OUTPUT_SUMMARY=summary_file, OUTPUT_ACCURACY=acc_file, $
  OUTPUT_SCAR_URI=scar_uri, OUTPUT_PERIMETER_URI=per_uri, GROUP_GAP_M=group_gap
  COMPILE_OPT IDL2
  e = bs_env()
  IF ~ISA(pre_r, 'ENVIRaster') OR ~ISA(post_r, 'ENVIRaster') THEN MESSAGE, 'Give INPUT_PRE_RASTER and INPUT_POST_RASTER.'
  IF N_ELEMENTS(out_dir) EQ 0 THEN out_dir = ''
  IF ISA(out_dir, 'ENVIURI') THEN out_dir = out_dir.URI      ; just in case the dialog hands back an object
  IF out_dir EQ '' THEN out_dir = FILEPATH('burn_perimeter_' + STRJOIN(STRSPLIT(SYSTIME(), ' :', /EXTRACT), '_'), $
    ROOT_DIR=FILE_DIRNAME(e.GetTemporaryFilename()))
  IF N_ELEMENTS(off) EQ 0 THEN off = 0.0
  IF N_ELEMENTS(group_gap) EQ 0 THEN group_gap = 200.0
  IF N_ELEMENTS(model_uri) EQ 0 THEN model_uri = ''
  IF model_uri EQ '' THEN BEGIN            ; next to this code, else in ENVI's custom_code folder
    model_uri = FILEPATH('burnperimeter_model_RF.json', ROOT_DIR=FILE_DIRNAME(ROUTINE_FILEPATH('burnperimeter')))
    IF ~FILE_TEST(model_uri) THEN model_uri = FILEPATH('burnperimeter_model_RF.json', ROOT_DIR=e.ROOT_DIR, SUBDIRECTORY='custom_code')
  ENDIF
  IF ~FILE_TEST(model_uri) THEN MESSAGE, 'Model file not found: ' + model_uri
  FILE_MKDIR, out_dir
  t0 = SYSTIME(/SECONDS)
  pre_uri = pre_r.URI & post_uri = post_r.URI      ; keep the paths; never touch the input objects again

  ; 1) features (scene-normalised), mask, raw indices, self-calibrating score
  bs_make_features_zr, pre_uri, post_uri, out_dir, BOA_OFFSET=off, NORM='scene', FEATURE_FILE=ffile
  mask_file = FILEPATH('mask.dat', ROOT_DIR=out_dir)
  ; 2) random forest
  bin = FILEPATH('rf_burned.dat', ROOT_DIR=out_dir)
  bs_classify, ffile, mask_file, model_uri, bin

  mr = e.OpenRaster(mask_file)
  m = bs_read_band(mr, 0)
  px = ABS((mr.SPATIALREF).PIXEL_SIZE[0])
  land = m EQ 1 & water = m EQ 2
  ; fire location -> pixel
  seed_note = 'none given'
  IF N_ELEMENTS(lon) GT 0 AND N_ELEMENTS(lat) GT 0 THEN BEGIN
    sr = mr.SPATIALREF
    sr.ConvertLonLatToMap, DOUBLE(lon), DOUBLE(lat), mx, my
    sr.ConvertMapToFile, mx, my, fx, fy
    IF fx LT 0 OR fy LT 0 OR fx GE mr.NCOLUMNS OR fy GE mr.NROWS THEN $
      MESSAGE, 'The fire location (' + STRTRIM(lon,2) + ', ' + STRTRIM(lat,2) + ') is outside the images.'
    seed = [fx, fy]
    seed_note = STRING(lon, lat, FORMAT='(F11.5, ", ", F10.5)') + '  -> pixel ' + STRJOIN(STRTRIM(ROUND(seed), 2), ', ')
  ENDIF

  ; 3) clean-up, main event at the fire location
  rf = bs_read_file(bin, 0)
  sc = FLOAT(rf EQ 1) & sc[WHERE((m EQ 0) OR (rf EQ 255), /NULL)] = -9999.0
  scar = bs_postprocess_seed(sc, land, water, CORE=0.5, LOW=0.5, PX=px, SEED_CR=seed, OUTER=outer, $
    PERIMETER=per, SEED_STATUS=status, GAP_M=group_gap)
  ; 4) second opinion (self-calibrating combo, 5 / 1.5: at 5 / 2 it maps only 0.05x of First Point's marsh burn)
  z = bs_read_file(FILEPATH('zscore_combo.dat', ROOT_DIR=out_dir), 0)
  scar2 = bs_postprocess_seed(z, land, water, CORE=5.0, LOW=1.5, PX=px, SEED_CR=seed, OUTER=outer2, $
    PERIMETER=per2, SEED_STATUS=status2)

  ; outputs
  scar_uri = FILEPATH('burn_scar.dat', ROOT_DIR=out_dir)
  per_uri = FILEPATH('perimeter.dat', ROOT_DIR=out_dir)
  bs_save, BYTE(scar), scar_uri, mr, CLASS_NAMES=['Unburned', 'Burned']
  bs_save, BYTE(per), per_uri, mr, CLASS_NAMES=['Outside', 'Inside perimeter']
  bs_save, BYTE(per2), FILEPATH('selfcal_perimeter.dat', ROOT_DIR=out_dir), mr, CLASS_NAMES=['Outside', 'Inside perimeter']
  ; optional accuracy check against a reference perimeter
  acc_lines = !NULL & acc_file = ''
  have_ref = N_ELEMENTS(ref_in) GT 0
  IF have_ref THEN have_ref = ISA(ref_in, 'ENVIVector') OR ISA(ref_in, 'ENVIURI') OR (ISA(ref_in, 'STRING') ? STRTRIM(ref_in, 2) NE '' : 0)
  IF have_ref THEN BEGIN
    CATCH, aerr
    IF aerr EQ 0 THEN BEGIN
      refm = bs_reference_mask(ref_in, mr, NOTE=rnote)
      refm = bs_fill_holes(refm, 2147483647L)
      valid = m NE 0
      acc_lines = [rnote, bs_accuracy_lines(outer, refm, valid, px, outer2)]
      agree = BYTE(outer AND refm) + 2B * BYTE(outer AND ~refm) + 3B * BYTE(~outer AND refm)
      bs_save_classes, agree, FILEPATH('accuracy_agreement.dat', ROOT_DIR=out_dir), mr, $
        ['Neither', 'Both (agree)', 'Tool only (commission)', 'Reference only (omission)'], $
        [[0B, 0B, 0B], [0B, 200B, 0B], [230B, 0B, 0B], [0B, 90B, 255B]]
      acc_file = FILEPATH('accuracy.txt', ROOT_DIR=out_dir)
      bs_write_summary, acc_file, acc_lines
    ENDIF ELSE acc_lines = ['ACCURACY CHECK FAILED: ' + !ERROR_STATE.MSG]
    CATCH, /CANCEL
  ENDIF
  mr.Close
  bs_to_shapefile, scar_uri, 'Burned'
  bs_to_shapefile, per_uri, 'Inside perimeter'
  scar_shp = FILEPATH('burn_scar.shp', ROOT_DIR=out_dir)
  per_shp = FILEPATH('perimeter.shp', ROOT_DIR=out_dir)

  ha = px^2 / 1e4
  inter = TOTAL(outer AND outer2) & uni = TOTAL(outer OR outer2)
  iou = uni GT 0 ? inter / uni : 0.0
  a1 = TOTAL(outer) * ha & a2 = TOTAL(outer2) * ha
  flags = LIST()
  IF seed_note EQ 'none given' THEN flags.Add, 'No fire location given: the largest burned area in the scene was used. Near farmland this can be a harvested field - give SEED_LON / SEED_LAT.'
  IF STRPOS(status, 'nearest') GE 0 THEN flags.Add, 'No burned area within 1 km of the fire location; the nearest one was used (' + status + ').'
  IF a1 EQ 0 THEN flags.Add, 'No burned area was found.'
  IF iou LT 0.5 THEN flags.Add, 'The random forest and the self-calibrating index disagree (perimeter IoU ' + $
    STRING(iou, FORMAT='(F4.2)') + '). Check the result against the images before releasing it.'
  summary_file = FILEPATH('summary.txt', ROOT_DIR=out_dir)
  lines = ['Burn perimeter - ' + SYSTIME(), $
    'pre:   ' + pre_uri, 'post:  ' + post_uri, 'model: ' + model_uri, $
    'fire location: ' + seed_note + '   main event chosen by: ' + status, $
    'pixel size (m): ' + STRTRIM(px, 2) + '   grouping gap (m): ' + STRTRIM(ROUND(group_gap), 2), '', $
    'RANDOM FOREST (main result)', $
    STRING('  burned ground (ha):                   ', TOTAL(scar) * ha, FORMAT='(A, F12.1)'), $
    STRING('  area inside perimeter (ha):           ', a1, FORMAT='(A, F12.1)'), $
    STRING('  unburned islands >= 2 ha inside (ha):  ', TOTAL(outer AND ~per) * ha, FORMAT='(A, F12.1)'), $
    '', 'SELF-CALIBRATING INDEX (second opinion, no training, 5 / 1.5 sigma)', $
    STRING('  area inside perimeter (ha):           ', a2, FORMAT='(A, F12.1)'), $
    STRING('  perimeter agreement with the RF (IoU): ', iou, FORMAT='(A, F12.2)'), '', $
    'files: burn_scar.dat/.shp, perimeter.dat/.shp, selfcal_perimeter.dat, features_Zc.dat, mask.dat', $
    'note: the shapefiles come from ENVI raster-to-vector; a ring can touch itself at a pixel corner - run Repair Geometry (ArcGIS) or make_valid before analysis.', $
    STRING('run time (s): ', SYSTIME(/SECONDS) - t0, FORMAT='(A, F8.1)'), '']
  IF flags.Count() EQ 0 THEN lines = [lines, 'No warnings.'] ELSE lines = [lines, 'WARNINGS:', '  - ' + flags.ToArray()]
  IF N_ELEMENTS(acc_lines) GT 0 THEN lines = [lines, '', acc_lines] ELSE lines = [lines, '', 'Accuracy check: skipped (no reference perimeter given).']
  bs_write_summary, summary_file, lines
  PRINT, lines, FORMAT='(A)'
END
