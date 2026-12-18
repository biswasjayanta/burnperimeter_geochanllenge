; train_final_hnm.pro -- the ENVI random forest for the Burn Perimeter tool, trained on the 81 WFIGS
; training fires with mined hard negatives (HNM-1500), and its validation on 19 + 2 unseen fires.
; ASPRS UNC Charlotte Student Chapter - ASPRS 2026 GeoChallenge (15 Dec 2026).
;
; Same recipe as the Python twin that was tuned on the validation fires (rf100_model\experiments\):
;   features  14 Zc features (bs_make_features_zr, NORM='scene'), [0.01, 1]
;   samples   per fire: 10,000 burned + 10,000 unburned random pixels  +  ALL hard-negative pixels
;             (up to 1,500 per fire, 118,747 in total) as extra unburned examples
;   labels    fire_dataset\labels_hnm1500\<fire>_labels_hnm1500_20m.tif
;             1 burned, 0 unburned (calm land), 2 hard negative, 255 unused   (write_labels_hnm1500.py)
;   forest    ENVI TrainRandomForest, 100 trees, balanced classes
;   tool      threshold = the forest's class map (0.5), grouping gap 200 m (burnperimeter.pro GROUP_GAP_M)
; Python twin on the validation fires: mean perimeter IoU 0.771 (current tool 0.746); Pine Gulch 0.935,
; First Point 0.743. validate_hnm checks that the ENVI model gives about the same.
;
; Compile (ENVI 6.3 + ENVI Machine Learning), then run:
;   CD, 'C:\Users\jbiswas\UNC Charlotte Dropbox\Jayanta Biswas\GEE_Pine_Gulch'
;   .compile 'model_comparison\idl\bs_core.pro'
;   .compile 'model_comparison\idl\bs_envi.pro'
;   .compile 'envi_tool\idl\bs_zr.pro'
;   .compile 'envi_tool\idl\burnperimeter.pro'
;   .compile 'envi_tool\idl\train_final_hnm.pro'
;   train_final_hnm            ; ~1-2 h: features + training samples for 81 fires, then the forest
;   validate_hnm               ; ~30-60 min: the tool on 19 validation fires + Pine Gulch + First Point
; Both resume where they stopped (finished fires are skipped) unless /REBUILD is set.
;
; Outputs (envi_tool\model_HNM1500\):
;   model_RF.json        the model (build_burnperimeter copies it into install\custom_code\)
;   model_report.txt     samples per fire, training time
;   training\            one ENVI training raster per fire (kept so the forest can be retrained quickly)
;   validation\<fire>\   tool outputs; validation\validation_summary.csv (ENVI vs Python per fire)

; ----------------------------------------------------------------------------- helpers
FUNCTION bs_hnm_fire_id, label_file
  COMPILE_OPT IDL2
  b = FILE_BASENAME(label_file)
  RETURN, STRMID(b, 0, STRPOS(b, '_labels_hnm1500'))
END

; random sample of n indices from w (seed changes per fire so resumed runs draw the same pixels)
FUNCTION bs_hnm_sample, w, n, seed
  COMPILE_OPT IDL2
  s = seed
  nw = N_ELEMENTS(w)
  IF n GE nw THEN RETURN, w
  r = w[(SORT(RANDOMU(s, nw)))[0:n-1]]
  RETURN, r[SORT(r)]
END

; ----------------------------------------------------------------------------- training
PRO train_final_hnm, root, N_PER_CLASS=nper, SEED=seed, REBUILD=rebuild, NUM_TREES=ntrees
  COMPILE_OPT IDL2
  IF N_ELEMENTS(root) EQ 0 THEN root = 'C:\Users\jbiswas\UNC Charlotte Dropbox\Jayanta Biswas\GEE_Pine_Gulch'
  IF N_ELEMENTS(nper) EQ 0 THEN nper = 10000L
  IF N_ELEMENTS(seed) EQ 0 THEN seed = 20261210L
  IF N_ELEMENTS(ntrees) EQ 0 THEN ntrees = 100
  IF ~FILE_TEST(root, /DIRECTORY) THEN MESSAGE, 'Project folder not found: ' + root
  e = bs_env()
  ldir = FILEPATH('', ROOT_DIR=root, SUBDIRECTORY=['fire_dataset', 'labels_hnm1500'])
  idir = FILEPATH('', ROOT_DIR=root, SUBDIRECTORY=['fire_dataset', 'imagery', 'train'])
  mdir = FILEPATH('', ROOT_DIR=root, SUBDIRECTORY=['envi_tool', 'model_HNM1500'])
  tdir = FILEPATH('', ROOT_DIR=mdir, SUBDIRECTORY='training')
  tmp = FILEPATH('', ROOT_DIR=mdir, SUBDIRECTORY='tmp_features')
  FILE_MKDIR, mdir, tdir
  labs = FILE_SEARCH(ldir, '*_labels_hnm1500_20m.tif', COUNT=nf)
  IF nf EQ 0 THEN MESSAGE, 'No label rasters in ' + ldir
  labs = labs[SORT(labs)]
  PRINT, 'Training fires: ', nf
  rasters = OBJARR(nf)
  log = LIST()
  t0 = SYSTIME(/SECONDS)
  FOR k=0, nf-1 DO BEGIN
    fid = bs_hnm_fire_id(labs[k])
    turi = FILEPATH('training_' + fid + '.dat', ROOT_DIR=tdir)
    IF FILE_TEST(turi) AND ~KEYWORD_SET(rebuild) THEN BEGIN
      rasters[k] = e.OpenRaster(turi)
      log.Add, fid + ',reused,,,'
      CONTINUE
    ENDIF
    pre = FILE_SEARCH(FILEPATH('', ROOT_DIR=idir, SUBDIRECTORY=fid), '*_pre_*median_20m.tif', COUNT=np1)
    post = FILE_SEARCH(FILEPATH('', ROOT_DIR=idir, SUBDIRECTORY=fid), '*_post_*median_20m.tif', COUNT=np2)
    IF np1 NE 1 OR np2 NE 1 THEN MESSAGE, 'Expected one pre and one post composite for ' + fid
    FILE_DELETE, tmp, /RECURSIVE, /QUIET, /ALLOW_NONEXISTENT
    bs_make_features_zr, pre[0], post[0], tmp, NORM='scene', FEATURE_FILE=ffile
    a = e.OpenRaster(pre[0]) & a.Close           ; opened by bs_make_features_zr; not needed any more
    b = e.OpenRaster(post[0]) & b.Close
    fr = e.OpenRaster(ffile) & lr = e.OpenRaster(labs[k])
    IF ~bs_same_grid(fr, lr) THEN MESSAGE, 'Labels and features are on different grids: ' + fid
    lab = bs_read_band(lr, 0)
    nx = fr.NCOLUMNS
    w1 = WHERE(lab EQ 1, n1) & w0 = WHERE(lab EQ 0, n0) & wh = WHERE(lab EQ 2, nh)
    IF n1 LT 100 OR n0 LT 100 THEN MESSAGE, 'Too few labelled pixels in ' + labs[k]
    s1 = bs_hnm_sample(w1, nper, seed + 2L * k)
    s0 = bs_hnm_sample(w0, nper, seed + 2L * k + 1L)
    unb = (nh GT 0) ? [s0, wh] : s0
    unb = unb[SORT(unb)]
    rois = OBJARR(2)
    sel = LIST(unb, s1) & cname = ['unburned', 'burned']
    FOR c=0, 1 DO BEGIN
      roi = ENVIROI(NAME=cname[c], COLOR=(c ? [255,0,0] : [0,160,0]))
      roi.AddPixels, TRANSPOSE([[sel[c] MOD nx], [sel[c] / nx]]), SPATIALREF=fr.SPATIALREF
      rois[c] = roi
    ENDFOR
    t = ENVITask('MLTrainingDataFromROIs')
    t.INPUT_RASTER = fr
    t.INPUT_ROI = rois
    t.NORMALIZE_MIN_MAX = [0.0, 1.0]
    FILE_DELETE, turi, FILE_DIRNAME(turi) + PATH_SEP() + FILE_BASENAME(turi, '.dat') + '.hdr', /QUIET, /ALLOW_NONEXISTENT
    t.OUTPUT_RASTER_URI = turi
    t.Execute
    rasters[k] = t.OUTPUT_RASTER
    FOREACH r, rois DO r.Close
    fr.Close & lr.Close
    FILE_DELETE, tmp, /RECURSIVE, /QUIET, /ALLOW_NONEXISTENT
    log.Add, STRJOIN([fid, STRTRIM([N_ELEMENTS(s1), N_ELEMENTS(s0), nh, N_ELEMENTS(s1) + N_ELEMENTS(unb)], 2)], ',')
    PRINT, STRING(k + 1, nf, FORMAT='(I3, "/", I3)'), '  ', fid, ':  burned ', N_ELEMENTS(s1), $
      '  unburned ', N_ELEMENTS(s0), '  hard negatives ', nh, STRING(SYSTIME(/SECONDS) - t0, FORMAT='("   (", I6, " s)")')
  ENDFOR
  tprep = SYSTIME(/SECONDS) - t0
  ; one forest on all fires
  t1 = SYSTIME(/SECONDS)
  tr = ENVITask('TrainRandomForest')
  tr.INPUT_RASTERS = rasters
  bs_set_param, tr, 'NUM_ESTIMATORS', ntrees
  bs_set_param, tr, 'BALANCE_CLASSES', 1B
  bs_set_param, tr, 'REMOVE_OUTLIERS', 0B
  model_file = FILEPATH('model_RF.json', ROOT_DIR=mdir)
  IF FILE_TEST(model_file) THEN FILE_DELETE, model_file, /QUIET
  tr.OUTPUT_MODEL_URI = model_file
  tr.Execute
  ttrain = SYSTIME(/SECONDS) - t1
  FOREACH r, rasters DO IF OBJ_VALID(r) THEN r.Close
  OPENW, u, FILEPATH('model_report.txt', ROOT_DIR=mdir), /GET_LUN
  PRINTF, u, 'HNM-1500 Zc random forest - trained ' + SYSTIME()
  PRINTF, u, 'model: ' + model_file + STRING((FILE_INFO(model_file)).SIZE / 1e6, FORMAT='("  (", F8.1, " MB)")')
  PRINTF, u, 'features (14, [0.01,1]): ' + STRJOIN(bs_zr_names(), ', ')
  PRINTF, u, 'labels: ' + ldir + '  (1 burned, 0 unburned, 2 hard negative -> unburned, all taken)'
  PRINTF, u, 'classifier: ENVI TrainRandomForest, ' + STRTRIM(ntrees, 2) + ' trees, balanced classes; ' + $
    STRTRIM(nper, 2) + ' px per class per fire + all hard negatives; seed ' + STRTRIM(seed, 2)
  PRINTF, u, 'time (s): samples ', tprep, '   forest ', ttrain
  PRINTF, u, 'tool settings: class map (threshold 0.5), grouping gap 200 m (burnperimeter GROUP_GAP_M)'
  PRINTF, u, ''
  PRINTF, u, 'fire_id,burned_sampled,unburned_sampled,hard_negatives,total'
  FOREACH l, log DO PRINTF, u, l
  FREE_LUN, u
  PRINT, 'Model:  ', model_file
  PRINT, 'Report: ', FILEPATH('model_report.txt', ROOT_DIR=mdir)
END

; ----------------------------------------------------------------------------- validation
; value after the last ':' of the first line in lines that contains key (NaN if none)
FUNCTION bs_hnm_value, lines, key, SECOND=second
  COMPILE_OPT IDL2
  i = WHERE(STRPOS(lines, key) GE 0, n)
  IF n EQ 0 THEN RETURN, !VALUES.F_NAN
  s = STRMID(lines[i[0]], STRPOS(lines[i[0]], ':', /REVERSE_SEARCH) + 1)
  IF STRPOS(s, '/') GE 0 THEN BEGIN                      ; "a / b"
    p = STRSPLIT(s, '/', /EXTRACT)
    RETURN, FLOAT(p[KEYWORD_SET(second) ? 1 : 0])
  ENDIF
  IF STRPOS(s, '(') GE 0 THEN BEGIN                      ; "area  ( ratio x)"
    IF ~KEYWORD_SET(second) THEN RETURN, FLOAT(STRMID(s, 0, STRPOS(s, '(')))
    v = STRMID(s, STRPOS(s, '(') + 1)
    IF STRPOS(v, 'x') GE 0 THEN v = STRMID(v, 0, STRPOS(v, 'x'))
    RETURN, FLOAT(v)
  ENDIF
  RETURN, FLOAT(s)
END

; Runs the tool (burnperimeter, with its accuracy check) on the fires in envi_tool\validation\validation_fires.csv
; (19 validation fires + Pine Gulch + First Point; none used in training) and compares the perimeter IoU with
; the Python twin. KEEP_FEATURES: keep features_Zc.dat of each run (large); by default it is deleted.
PRO validate_hnm, root, MODEL_URI=model, GROUP_GAP_M=gap, REBUILD=rebuild, KEEP_FEATURES=keep
  COMPILE_OPT IDL2
  IF N_ELEMENTS(root) EQ 0 THEN root = 'C:\Users\jbiswas\UNC Charlotte Dropbox\Jayanta Biswas\GEE_Pine_Gulch'
  IF N_ELEMENTS(gap) EQ 0 THEN gap = 200.0
  mdir = FILEPATH('', ROOT_DIR=root, SUBDIRECTORY=['envi_tool', 'model_HNM1500'])
  IF N_ELEMENTS(model) EQ 0 THEN model = FILEPATH('model_RF.json', ROOT_DIR=mdir)
  IF ~FILE_TEST(model) THEN MESSAGE, 'Model not found (run train_final_hnm first): ' + model
  vdir = FILEPATH('', ROOT_DIR=mdir, SUBDIRECTORY='validation')
  FILE_MKDIR, vdir
  e = bs_env()
  csv = READ_CSV(FILEPATH('validation_fires.csv', ROOT_DIR=root, SUBDIRECTORY=['envi_tool', 'validation']), $
    HEADER=hdr)
  col = HASH()
  FOR i=0, N_ELEMENTS(hdr)-1 DO col[STRLOWCASE(hdr[i])] = csv.(i)
  fid = col['fire_id'] & n = N_ELEMENTS(fid)
  res = LIST()
  FOR k=0, n-1 DO BEGIN
    odir = FILEPATH('', ROOT_DIR=vdir, SUBDIRECTORY=fid[k])
    acc = FILEPATH('accuracy.txt', ROOT_DIR=odir)
    IF ~FILE_TEST(acc) OR KEYWORD_SET(rebuild) THEN BEGIN
      PRINT, '=== ', STRTRIM(k + 1, 2), '/', STRTRIM(n, 2), '  ', fid[k]
      CATCH, err
      IF err NE 0 THEN BEGIN
        CATCH, /CANCEL
        PRINT, 'FAILED: ', fid[k], ': ', !ERROR_STATE.MSG
        res.Add, STRJOIN([fid[k], (col['split'])[k], 'failed'], ',')
        CONTINUE
      ENDIF
      a = e.OpenRaster(FILEPATH((col['pre'])[k], ROOT_DIR=root))
      b = e.OpenRaster(FILEPATH((col['post'])[k], ROOT_DIR=root))
      burnperimeter, INPUT_PRE_RASTER=a, INPUT_POST_RASTER=b, SEED_LON=DOUBLE((col['lon'])[k]), $
        SEED_LAT=DOUBLE((col['lat'])[k]), MODEL_URI=model, OUTPUT_DIRECTORY=odir, GROUP_GAP_M=gap, $
        REFERENCE_PERIMETER=FILEPATH((col['reference'])[k], ROOT_DIR=root)
      a.Close & b.Close
      CATCH, /CANCEL
      IF ~KEYWORD_SET(keep) THEN FILE_DELETE, FILEPATH('features_Zc.dat', ROOT_DIR=odir), $
        FILEPATH('features_Zc.hdr', ROOT_DIR=odir), /QUIET, /ALLOW_NONEXISTENT
    ENDIF
    IF ~FILE_TEST(acc) THEN CONTINUE
    lines = STRARR(FILE_LINES(acc))
    OPENR, u, acc, /GET_LUN & READF, u, lines & FREE_LUN, u
    iou = bs_hnm_value(lines, 'IoU (area overlap')
    vals = [iou, bs_hnm_value(lines, 'F1 (Dice)'), bs_hnm_value(lines, 'precision (share'), $
      bs_hnm_value(lines, 'recall (share'), bs_hnm_value(lines, 'tool area (ha)', /SECOND), $
      bs_hnm_value(lines, 'boundary F-score', /SECOND)]
    py = FLOAT((col['python_iou'])[k])
    res.Add, STRJOIN([fid[k], (col['split'])[k], STRTRIM(STRING([vals, py, iou - py], FORMAT='(F8.4)'), 2)], ',')
    PRINT, fid[k], STRING(iou, py, FORMAT='("   ENVI IoU ", F6.3, "   Python ", F6.3)')
  ENDFOR
  out = FILEPATH('validation_summary.csv', ROOT_DIR=vdir)
  OPENW, u, out, /GET_LUN
  PRINTF, u, 'fire_id,split,iou,f1,precision,recall,area_ratio,bf150,python_iou,envi_minus_python'
  FOREACH l, res DO PRINTF, u, l
  FREE_LUN, u
  ; validation means
  ie = !NULL & ip = !NULL
  FOREACH l, res DO BEGIN
    p = STRSPLIT(l, ',', /EXTRACT, /PRESERVE_NULL)
    IF N_ELEMENTS(p) GE 10 AND p[1] EQ 'val' THEN BEGIN
      ie = [ie, FLOAT(p[2])] & ip = [ip, FLOAT(p[8])]
    ENDIF
  ENDFOREACH
  IF N_ELEMENTS(ie) GT 0 THEN PRINT, N_ELEMENTS(ie), MEAN(ie), MEAN(ip), $
    FORMAT='("Validation fires scored: ", I3, "   mean perimeter IoU  ENVI ", F6.3, "   Python twin ", F6.3)'
  PRINT, 'Summary: ', out
END
