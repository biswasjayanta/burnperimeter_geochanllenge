; run_examples.pro -- runs the tool on both competition fires (the StoryMap's reproducible example).
; Uses the procedure directly, so nothing has to be installed first. Needs bs_core.pro, bs_envi.pro,
; bs_zr.pro and burnperimeter.pro compiled, and the model from train_final_hnm (model_HNM1500\model_RF.json;
; falls back to the two-fire model_Zc). Grouping gap: burnperimeter's default, 200 m.
;   run_examples
; Results: envi_tool\examples\PineGulch\ and ...\FirstPoint\ (summary.txt, perimeter.shp, burn_scar.shp ...)

PRO run_examples, root
  COMPILE_OPT IDL2
  IF N_ELEMENTS(root) EQ 0 THEN root = 'C:\Users\jbiswas\UNC Charlotte Dropbox\Jayanta Biswas\GEE_Pine_Gulch'
  e = bs_env()
  data = FILEPATH('', ROOT_DIR=root, SUBDIRECTORY=['Codes', 'Data'])
  model = FILEPATH('model_RF.json', ROOT_DIR=root, SUBDIRECTORY=['envi_tool', 'model_HNM1500'])   ; train_final_hnm
  IF ~FILE_TEST(model) THEN model = FILEPATH('model_RF.json', ROOT_DIR=root, SUBDIRECTORY=['envi_tool', 'model_Zc'])
  IF ~FILE_TEST(model) THEN MESSAGE, 'Train first (train_final_hnm): ' + model
  PRINT, 'Model: ', model
  fires = ['PineGulch', 'FirstPoint']
  pre = ['PineGulch_pre_S2L2A_20200601_20200725_median_20m.tif', 'FirstPoint_pre_S2L2A_20260122_20260211_median_20m.tif']
  post = ['PineGulch_post_S2L2A_20200925_20201031_median_20m.tif', 'FirstPoint_post_S2L2A_20260214_20260331_median_20m.tif']
  ; fire locations: Pine Gulch = a burned point inside the WFIGS perimeter; First Point = reported
  ; origin (NWS report: 3 SSE Buckhead Ridge, 27.09 N 80.87 W)
  lon = [-108.55422D, -80.87D] & lat = [39.40963D, 27.09D]
  FOR k=0, 1 DO BEGIN
    PRINT, '=== ', fires[k]
    a = e.OpenRaster(FILEPATH(pre[k], ROOT_DIR=data, SUBDIRECTORY=fires[k]))
    b = e.OpenRaster(FILEPATH(post[k], ROOT_DIR=data, SUBDIRECTORY=fires[k]))
    burnperimeter, INPUT_PRE_RASTER=a, INPUT_POST_RASTER=b, SEED_LON=lon[k], SEED_LAT=lat[k], MODEL_URI=model, $
      OUTPUT_DIRECTORY=FILEPATH('', ROOT_DIR=root, SUBDIRECTORY=['envi_tool', 'examples', fires[k]])
    a.Close & b.Close
  ENDFOR
END
