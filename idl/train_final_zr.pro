; train_final_zr.pro -- trains the final ENVI random forest on Pine Gulch and First Point, and checks it on
; the training labels. Default since 10 Dec late: scene-normalised (Zc) features and First Point labels
; from NV5's kickoff-slide boundary. NORM='ring' + /PROVISIONAL reproduces the earlier Zr model.
;
; Needs: ENVI 6.3 (or 6.2) with ENVI Machine Learning, and in the same IDL session
;   .compile '<root>\model_comparison\idl\bs_core.pro'
;   .compile '<root>\model_comparison\idl\bs_envi.pro'
;   .compile '<root>\envi_tool\idl\bs_zr.pro'
;   .compile '<root>\envi_tool\idl\train_final_zr.pro'
;   train_final_zr          ; Zc + NV5 labels, GEE_Pine_Gulch folder by default (or: train_final_zr, root)
;
; Inputs (already in the folder):
;   Codes\Data\PineGulch\  and  Codes\Data\FirstPoint\   20 m Sentinel-2 L2A median composites
;   envi_tool\training_data\PineGulch_labels_20m.tif               (MTBS 2-4 vs 0/1)
;   envi_tool\training_data\FirstPoint_labels_20m_provisional.tif  (self-calibrated, provisional)
; Outputs in envi_tool\:
;   training\<fire>\features_Zr.dat, mask.dat, dnbr_rbr.dat, zscore_combo.dat, features_Zr_info.txt
;   model_Zr\model_RF.json      the trained model (ENVI Machine Learning)
;   model_Zr\model_report.txt   settings and agreement with the training labels
;
; N_PER_CLASS: pixels sampled per class per fire (default 10000, as in every experiment; First Point
; has 6,808 burned label pixels, so it contributes all of them). Re-runs reuse existing feature files
; unless /REBUILD is set.

PRO train_final_zr, root, N_PER_CLASS=nper, SEED=seed, REBUILD=rebuild, NORM=norm, PROVISIONAL=prov
  COMPILE_OPT IDL2
  IF N_ELEMENTS(norm) EQ 0 THEN norm = 'scene'
  tag = (STRLOWCASE(norm) EQ 'ring') ? 'Zr' : 'Zc'
  IF N_ELEMENTS(nper) EQ 0 THEN nper = 10000L
  IF N_ELEMENTS(seed) EQ 0 THEN seed = 20261210L
  ; default project folder, so "train_final_zr" with no argument also works
  IF N_ELEMENTS(root) EQ 0 THEN root = 'C:\Users\jbiswas\UNC Charlotte Dropbox\Jayanta Biswas\GEE_Pine_Gulch'
  IF ~FILE_TEST(root, /DIRECTORY) THEN MESSAGE, 'Project folder not found: ' + root
  PRINT, 'Project folder: ', root
  e = bs_env()
  data = FILEPATH('', ROOT_DIR=root, SUBDIRECTORY=['Codes', 'Data'])
  tool = FILEPATH('', ROOT_DIR=root, SUBDIRECTORY=['envi_tool'])
  fires = ['PineGulch', 'FirstPoint']
  pre = [FILEPATH('PineGulch_pre_S2L2A_20200601_20200725_median_20m.tif', ROOT_DIR=data, SUBDIRECTORY='PineGulch'), $
         FILEPATH('FirstPoint_pre_S2L2A_20260122_20260211_median_20m.tif', ROOT_DIR=data, SUBDIRECTORY='FirstPoint')]
  post = [FILEPATH('PineGulch_post_S2L2A_20200925_20201031_median_20m.tif', ROOT_DIR=data, SUBDIRECTORY='PineGulch'), $
          FILEPATH('FirstPoint_post_S2L2A_20260214_20260331_median_20m.tif', ROOT_DIR=data, SUBDIRECTORY='FirstPoint')]
  labs = [FILEPATH('PineGulch_labels_20m.tif', ROOT_DIR=tool, SUBDIRECTORY='training_data'), $
          FILEPATH(KEYWORD_SET(prov) ? 'FirstPoint_labels_20m_provisional.tif' : 'FirstPoint_labels_20m_nv5.tif', $
            ROOT_DIR=tool, SUBDIRECTORY='training_data')]
  FOREACH f, [pre, post, labs] DO IF ~FILE_TEST(f) THEN MESSAGE, 'Missing input: ' + f

  ; 1) Zr features for each training fire
  feats = STRARR(2) & masks = STRARR(2)
  FOR k=0, 1 DO BEGIN
    odir = FILEPATH('', ROOT_DIR=tool, SUBDIRECTORY=['training', fires[k]])
    feats[k] = FILEPATH('features_' + tag + '.dat', ROOT_DIR=odir)
    masks[k] = FILEPATH('mask.dat', ROOT_DIR=odir)
    IF KEYWORD_SET(rebuild) OR ~FILE_TEST(feats[k]) THEN bs_make_features_zr, pre[k], post[k], odir, NORM=norm $
    ELSE PRINT, 'Reusing ', feats[k]
  ENDFOR

  ; 2) one random forest on both fires (100 trees, sqrt features, balanced classes; see bs_train)
  mdir = FILEPATH('', ROOT_DIR=tool, SUBDIRECTORY='model_' + tag)
  t0 = SYSTIME(/SECONDS)
  seed_used = seed
  s = seed            ; bs_train's RANDOMU overwrites its SEED argument with the generator state
  bs_train, feats, labs, mdir, CLASSIFIER='RF', N_PER_CLASS=nper, SEED=s, MODEL_FILE=model_file
  ttrain = SYSTIME(/SECONDS) - t0

  ; 3) check: classify each training scene and compare with its labels (resubstitution - this shows
  ;    the model loads and behaves, not how it transfers; the transfer numbers are in lofo_experiment)
  OPENW, u, FILEPATH('model_report.txt', ROOT_DIR=mdir), /GET_LUN
  PRINTF, u, 'Final ' + tag + ' random forest - trained ' + SYSTIME()
  PRINTF, u, 'model: ' + model_file
  PRINTF, u, 'features (14, [0.01,1]): ' + STRJOIN(bs_zr_names(), ', ')
  PRINTF, u, 'normalisation: ' + ((tag EQ 'Zc') ? 'robust z against all valid land in the scene' : 'robust z against a 1-6 km ring around the provisional burn') + $
    '; z range [-5, 25] -> [0.01, 1] (no zeros: ENVI ML treats 0 as no data)'
  PRINTF, u, 'classifier: ENVI TrainRandomForest, 100 trees, balanced classes; ', nper, ' px per class per fire, seed ', seed_used
  PRINTF, u, 'training time (s): ', ttrain
  PRINTF, u, 'training labels: ' + STRJOIN(labs, ' | ')
  PRINTF, u, KEYWORD_SET(prov) ? 'NOTE: First Point labels are provisional (self-calibrated).' : $
    'First Point labels: NV5 kickoff-slide boundary (3,527 ha), all land >= 40 m inside; unburned = calm land > 500 m outside.'
  PRINTF, u, ''
  PRINTF, u, 'fire, labelled burned px, labelled unburned px, precision, recall, F1 (against the labels)'
  FOR k=0, 1 DO BEGIN
    bin = FILEPATH('binary_' + tag + '_RF.dat', ROOT_DIR=FILE_DIRNAME(feats[k]))
    bs_classify, feats[k], masks[k], model_file, bin
    b = bs_read_file(bin, 0) & l = bs_read_file(labs[k], 0)
    m = bs_metrics(b EQ 1, l EQ 1, l NE 255)
    line = STRING(fires[k], TOTAL(l EQ 1, /INT), TOTAL(l EQ 0, /INT), m[0], m[1], m[2], $
      FORMAT='(A-11, 2I10, 3F8.4)')
    PRINTF, u, line & PRINT, line
  ENDFOR
  FREE_LUN, u
  PRINT, 'Model: ', model_file
  PRINT, 'Report: ', FILEPATH('model_report.txt', ROOT_DIR=mdir)
END
