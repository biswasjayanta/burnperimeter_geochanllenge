; diag_classify.pro -- finds why MachineLearningClassification misses most burned pixels.
; Feeds the model its OWN training samples (training_0_RF.dat, Pine Gulch, labels known) arranged as a
; small 14-band raster, under several input settings, and reports how many it gets right. Then it
; classifies the Pine Gulch feature raster and counts every output class (including Background).
; Needs bs_core.pro, bs_envi.pro, bs_zr.pro compiled.  Run:  diag_classify
; Paste the console output back.

PRO diag_one, e, model, X, lab, nx, ny, label, scale, set_norm, norm
  COMPILE_OPT IDL2
  n = N_ELEMENTS(lab)
  cube = REFORM(X * scale, nx, ny, 14)
  r = ENVIRaster(cube, URI=e.GetTemporaryFilename(), INTERLEAVE='bsq')
  r.Save
  t = ENVITask('MachineLearningClassification')
  t.INPUT_RASTER = r
  t.INPUT_MODEL = model
  IF set_norm THEN t.NORMALIZE_MIN_MAX = norm
  t.OUTPUT_RASTER_URI = e.GetTemporaryFilename()
  t.Execute
  c = t.OUTPUT_RASTER
  cls = REFORM(bs_read_band(c, 0), n)
  cn = STRTRIM((c.METADATA)['class names'], 2)
  code = bs_class_code(c, 'burned')
  pred = cls EQ code
  isb = lab EQ 2
  sat = TOTAL(X GE 0.999, 2) GT 0
  h = HISTOGRAM(cls, MIN=0, MAX=N_ELEMENTS(cn)-1)
  PRINT, label, FORMAT='(/,A)'
  PRINT, '  classes: ', STRJOIN(cn + '=' + STRTRIM(h, 2), '  ')
  PRINT, '  burned samples called burned:   ', MEAN(pred[WHERE(isb)]), FORMAT='(A,F7.3)'
  PRINT, '  unburned samples called unburned:', MEAN(~pred[WHERE(~isb)]), FORMAT='(A,F7.3)'
  i1 = WHERE(isb AND sat, n1) & i2 = WHERE(isb AND ~sat, n2)
  IF n1 GT 0 THEN PRINT, '  burned, some feature = 1.0:     ', MEAN(pred[i1]), '  (n=', n1, ')', FORMAT='(A,F7.3,A,I6,A)'
  IF n2 GT 0 THEN PRINT, '  burned, no feature at 1.0:      ', MEAN(pred[i2]), '  (n=', n2, ')', FORMAT='(A,F7.3,A,I6,A)'
  c.Close & r.Close
END

PRO diag_classify, root
  COMPILE_OPT IDL2
  IF N_ELEMENTS(root) EQ 0 THEN root = 'C:\Users\jbiswas\UNC Charlotte Dropbox\Jayanta Biswas\GEE_Pine_Gulch'
  e = bs_env()
  mdir = FILEPATH('', ROOT_DIR=root, SUBDIRECTORY=['envi_tool', 'model_Zr'])
  model = ENVIMachineLearningModel(FILEPATH('model_RF.json', ROOT_DIR=mdir))
  tr = e.OpenRaster(FILEPATH('training_0_RF.dat', ROOT_DIR=mdir))
  n = tr.NCOLUMNS * tr.NROWS
  X = FLTARR(n, 14)
  FOR b=0, 13 DO X[*, b] = REFORM(bs_read_band(tr, b), n)
  lab = REFORM(bs_read_band(tr, 14), n)          ; 1 = unburned, 2 = burned
  tr.Close
  nx = 200L & ny = n / nx
  PRINT, 'Training samples: ', n, '   burned: ', TOTAL(lab EQ 2, /INT), '   with a feature at 1.0: ', $
    TOTAL(TOTAL(X GE 0.999, 2) GT 0, /INT)
  diag_one, e, model, X, lab, nx, ny, 'A) as in bs_classify: NORMALIZE_MIN_MAX = [0, 1]', 1.0, 1, [0.0, 1.0]
  diag_one, e, model, X, lab, nx, ny, 'B) NORMALIZE_MIN_MAX not set', 1.0, 0, 0
  diag_one, e, model, X, lab, nx, ny, 'C) inputs x 0.99, NORMALIZE_MIN_MAX = [0, 1]', 0.99, 1, [0.0, 1.0]
  diag_one, e, model, X, lab, nx, ny, 'D) inputs x 0.5,  NORMALIZE_MIN_MAX = [0, 1]', 0.5, 1, [0.0, 1.0]
  diag_one, e, model, X, lab, nx, ny, 'E) NORMALIZE_MIN_MAX = [0, 2]', 1.0, 1, [0.0, 2.0]
  ; the full Pine Gulch feature raster: which classes come out?
  fr = e.OpenRaster(FILEPATH('features_Zr.dat', ROOT_DIR=root, SUBDIRECTORY=['envi_tool', 'training', 'PineGulch']))
  t = ENVITask('MachineLearningClassification')
  t.INPUT_RASTER = fr
  t.INPUT_MODEL = model
  t.NORMALIZE_MIN_MAX = [0.0, 1.0]
  t.OUTPUT_RASTER_URI = e.GetTemporaryFilename()
  t.Execute
  c = t.OUTPUT_RASTER
  cls = bs_read_band(c, 0)
  cn = STRTRIM((c.METADATA)['class names'], 2)
  h = HISTOGRAM(cls, MIN=0, MAX=N_ELEMENTS(cn)-1)
  PRINT, 'F) Pine Gulch scene, NORMALIZE_MIN_MAX = [0, 1]', FORMAT='(/,A)'
  PRINT, '  classes: ', STRJOIN(cn + '=' + STRTRIM(h, 2), '  '), '   (python twin: about 1.31 M burned)'
  PRINT, '  output data type: ', SIZE(cls, /TNAME), '   ignore value: ', c.METADATA.HasTag('data ignore value') ? (c.METADATA)['data ignore value'] : 'none'
  c.Close & fr.Close
END
