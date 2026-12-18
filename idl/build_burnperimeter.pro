; build_burnperimeter.pro - packs the Burn Perimeter tool into envi_tool\install\.
; Burn Perimeter for ENVI - ASPRS UNC Charlotte Student Chapter, ASPRS 2026 GeoChallenge.
; Compile first in the same session: bs_core.pro, bs_envi.pro, bs_zr.pro, burnperimeter.pro,
; bs_s2download.pro; then run:  build_burnperimeter
;   install\custom_code\  burnperimeter.sav, both .task files, s2_burn_composite.py, the model
;   install\extensions\   burnperimeter_toolbox.pro (ENVI compiles it at start-up)

PRO build_burnperimeter, root
  COMPILE_OPT IDL2
  IF N_ELEMENTS(root) EQ 0 THEN root = 'C:\Users\jbiswas\UNC Charlotte Dropbox\Jayanta Biswas\GEE_Pine_Gulch'
  tool = FILEPATH('', ROOT_DIR=root, SUBDIRECTORY='envi_tool')
  cc = FILEPATH('', ROOT_DIR=tool, SUBDIRECTORY=['install', 'custom_code'])
  ex = FILEPATH('', ROOT_DIR=tool, SUBDIRECTORY=['install', 'extensions'])
  FILE_MKDIR, cc, ex
  pr = ROUTINE_INFO() & fn = ROUTINE_INFO(/FUNCTIONS)
  IF TOTAL(pr EQ 'BURNPERIMETER') EQ 0 THEN MESSAGE, 'Compile burnperimeter.pro (and bs_core, bs_envi, bs_zr) first.'
  IF TOTAL(pr EQ 'BS_S2_DOWNLOAD') EQ 0 THEN MESSAGE, 'Compile bs_s2download.pro first.'
  keep = [pr[WHERE(STRPOS(pr, 'BS_') EQ 0 OR pr EQ 'BURNPERIMETER', /NULL)], fn[WHERE(STRPOS(fn, 'BS_') EQ 0, /NULL)]]
  ok = EXECUTE("SAVE, /ROUTINES, " + STRJOIN("'" + keep + "'", ', ') + ", FILENAME='" + cc + "burnperimeter.sav', /COMPRESS")
  IF ~ok THEN MESSAGE, 'SAVE failed for burnperimeter.sav'
  FILE_COPY, FILEPATH('burnperimeter_toolbox.pro', ROOT_DIR=tool, SUBDIRECTORY='idl'), ex, /OVERWRITE
  old = FILEPATH('burnperimeter_extensions_init.sav', ROOT_DIR=ex)
  IF FILE_TEST(old) THEN FILE_DELETE, old
  old = FILEPATH('burnperimeter_toolbox.sav', ROOT_DIR=ex)
  IF FILE_TEST(old) THEN FILE_DELETE, old
  FILE_COPY, FILEPATH('BurnPerimeter.task', ROOT_DIR=tool, SUBDIRECTORY='idl'), cc, /OVERWRITE
  FILE_COPY, FILEPATH('BurnPerimeterDownloadS2.task', ROOT_DIR=tool, SUBDIRECTORY='idl'), cc, /OVERWRITE
  FILE_COPY, FILEPATH('s2_burn_composite.py', ROOT_DIR=root, SUBDIRECTORY='Codes'), cc, /OVERWRITE
  ; model: the 100-fire HNM-1500 forest (train_final_hnm) if it exists, else the earlier two-fire model
  model = FILEPATH('model_RF.json', ROOT_DIR=tool, SUBDIRECTORY='model_HNM1500')
  IF ~FILE_TEST(model) THEN BEGIN
    model = FILEPATH('model_RF.json', ROOT_DIR=tool, SUBDIRECTORY='model_Zc')
    PRINT, 'NOTE: model_HNM1500\model_RF.json not found - packing the two-fire model_Zc model.'
  ENDIF
  FILE_COPY, model, cc + 'burnperimeter_model_RF.json', /OVERWRITE
  PRINT, 'Model packed: ', model
  PRINT, 'Saved ', N_ELEMENTS(keep), ' routines to ', cc + 'burnperimeter.sav'
  PRINT, 'Install folder: ', FILE_DIRNAME(cc)
END
