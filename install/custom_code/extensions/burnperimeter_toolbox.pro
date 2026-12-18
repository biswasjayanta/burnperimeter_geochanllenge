;+
; burnperimeter_toolbox.pro - ENVI Toolbox entries for the Burn Perimeter tool.
;
; Burn Perimeter for ENVI, developed by the ASPRS UNC Charlotte Student Chapter for the
; ASPRS 2026 GeoChallenge (NV5 Geospatial). https://community.asprs.org/chapter-charlotte
;
; Deployment: copy this file into ENVI's extensions folder (for example
; C:\Program Files\NV5\ENVI63\extensions). At start-up ENVI compiles <name>.pro from that folder
; and calls <name>_extensions_init, so the file name, burnperimeter_toolbox_extensions_init and
; the final procedure burnperimeter_toolbox must keep matching names. The processing routines and
; task files are in ENVI's custom_code folder (burnperimeter.sav, *.task).
;-

PRO burnperimeter_extensions_init
  COMPILE_OPT IDL2
  e = ENVI(/CURRENT)
  e.AddExtension, 'Burn Perimeter (random forest)', 'burnperimeter_ui', PATH='Burn Perimeter'
  ; no '/' in Toolbox names: ENVI reads it as a folder separator
  e.AddExtension, 'Download Sentinel-2 pre- and post-fire images', 'burnperimeter_download_ui', PATH='Burn Perimeter'
END

; Finds the BurnPerimeter task: ENVI's task catalog first; otherwise BurnPerimeter.task in ENVI's
; custom_code folder, in ENVI_CUSTOM_CODE, or next to / beside this extension. Restores
; burnperimeter.sav from the same folder if the routine is not loaded yet.
FUNCTION burnperimeter_find_task, name
  COMPILE_OPT IDL2
  IF N_ELEMENTS(name) EQ 0 THEN name = 'BurnPerimeter'
  e = ENVI(/CURRENT)
  CATCH, err
  IF err EQ 0 THEN RETURN, ENVITask(name)
  CATCH, /CANCEL
  here = FILE_DIRNAME(ROUTINE_FILEPATH('burnperimeter_find_task', /EITHER))
  dirs = [FILEPATH('', ROOT_DIR=e.ROOT_DIR, SUBDIRECTORY='custom_code'), GETENV('ENVI_CUSTOM_CODE'), here, $
    FILEPATH('', ROOT_DIR=FILE_DIRNAME(here), SUBDIRECTORY='custom_code')]
  FOREACH d, dirs DO BEGIN
    IF d EQ '' THEN CONTINUE
    tf = FILEPATH(name + '.task', ROOT_DIR=d)
    IF ~FILE_TEST(tf) THEN CONTINUE
    sv = FILEPATH('burnperimeter.sav', ROOT_DIR=d)
    IF FILE_TEST(sv) AND (TOTAL(ROUTINE_INFO() EQ 'BURNPERIMETER') EQ 0) THEN RESTORE, sv
    RETURN, ENVITask(tf)
  ENDFOREACH
  MESSAGE, name + '.task not found. Looked in: ' + STRJOIN(dirs[WHERE(dirs NE '', /NULL)], ' ; ') + $
    '. Copy the custom_code files there (see envi_tool\README.md).'
END

; Runs a prepared BurnPerimeter task: dialog, execute, show the result.
PRO burnperimeter_run_show, task
  COMPILE_OPT IDL2
  e = ENVI(/CURRENT)
  IF e.UI.SelectTaskParameters(task) NE 'OK' THEN RETURN
  post_uri = (task.INPUT_POST_RASTER).URI
  task.Execute
  ; show the result: post-fire image with the perimeter on top (CreateLayer is a function method)
  view = e.GetView()
  rlayer = view.CreateLayer(e.OpenRaster(post_uri))
  acc = task.OUTPUT_ACCURACY
  IF ISA(acc, 'STRING') THEN IF acc NE '' THEN BEGIN           ; agreement map when a reference was given
    agree = FILEPATH('accuracy_agreement.dat', ROOT_DIR=FILE_DIRNAME(acc))
    IF FILE_TEST(agree) THEN alayer = view.CreateLayer(e.OpenRaster(agree))
  ENDIF
  IF FILE_TEST(task.OUTPUT_PERIMETER_SHP) THEN vlayer = view.CreateLayer(e.OpenVector(task.OUTPUT_PERIMETER_SHP))
  IF FILE_TEST(task.OUTPUT_SUMMARY) THEN XDISPLAYFILE, task.OUTPUT_SUMMARY, TITLE='Burn perimeter summary'
END

; Toolbox: Burn Perimeter
PRO burnperimeter_ui, event
  COMPILE_OPT IDL2
  CATCH, err
  IF err NE 0 THEN BEGIN
    CATCH, /CANCEL
    void = DIALOG_MESSAGE('Burn Perimeter: ' + !ERROR_STATE.MSG, /ERROR, TITLE='Burn Perimeter')
    RETURN
  ENDIF
  burnperimeter_run_show, burnperimeter_find_task('BurnPerimeter')
END

; Toolbox: download pre/post Sentinel-2, show the post-fire image (SWIR false colour), then offer
; Burn Perimeter with the images and fire location filled in.
PRO burnperimeter_download_ui, event
  COMPILE_OPT IDL2
  CATCH, err
  IF err NE 0 THEN BEGIN
    CATCH, /CANCEL
    void = DIALOG_MESSAGE('Sentinel-2 download: ' + !ERROR_STATE.MSG, /ERROR, TITLE='Burn Perimeter')
    RETURN
  ENDIF
  e = ENVI(/CURRENT)
  dl = burnperimeter_find_task('BurnPerimeterDownloadS2')
  IF e.UI.SelectTaskParameters(dl) NE 'OK' THEN RETURN
  dl.Execute
  pre = e.OpenRaster(dl.OUTPUT_PRE_URI) & post = e.OpenRaster(dl.OUTPUT_POST_URI)
  view = e.GetView()
  layer = view.CreateLayer(post, BANDS=[6, 4, 2])          ; B12 / B8A / B4: burned = dark red-brown
  IF FILE_TEST(dl.OUTPUT_SUMMARY) THEN XDISPLAYFILE, dl.OUTPUT_SUMMARY, TITLE='Download summary'
  IF DIALOG_MESSAGE('Download finished. Run Burn Perimeter on these images now?', /QUESTION, $
    TITLE='Burn Perimeter') NE 'Yes' THEN RETURN
  bp = burnperimeter_find_task('BurnPerimeter')
  bp.INPUT_PRE_RASTER = pre
  bp.INPUT_POST_RASTER = post
  lon = dl.FIRE_LON & lat = dl.FIRE_LAT
  IF N_ELEMENTS(lon) GT 0 && N_ELEMENTS(lat) GT 0 && FINITE(lon) && FINITE(lat) THEN BEGIN
    bp.SEED_LON = lon & bp.SEED_LAT = lat
  ENDIF
  burnperimeter_run_show, bp
END

; Called by ENVI at start-up: adds both tools under Toolbox > Extensions > Burn Perimeter.
PRO burnperimeter_toolbox_extensions_init
  COMPILE_OPT IDL2
  burnperimeter_extensions_init
END

; The extension procedure named after the file (must be the last routine in the file).
PRO burnperimeter_toolbox, event
  COMPILE_OPT IDL2
  burnperimeter_ui, event
END
