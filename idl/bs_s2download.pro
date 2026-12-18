; bs_s2download.pro -- ENVI task 'BurnPerimeterDownloadS2': downloads the pre- and post-fire Sentinel-2 L2A
; composites the Burn Perimeter tool needs, from Microsoft Planetary Computer, by running
; s2_burn_composite.py (the project's download script) in Python.
;
; Output: two cloud-masked median composites on one 20 m UTM grid, 7 bands B2,B3,B4,B8,B8A,B11,B12,
; 0-1 reflectance with the post-2022 +1000 offset removed - exactly the Burn Perimeter input.
;
; Needs Python with: pystac-client planetary-computer odc-stac rioxarray geopandas dask rasterio
; Keyword names: no name may be the start of another (IDL abbreviation rule - 'AOI' clashed with AOI_SIZE_KM).
; Python is found from PYTHON_EXE, else the BURNPERIMETER_PYTHON environment variable, else 'python'.
; The script is found from SCRIPT_PATH, else next to this code / in ENVI's custom_code folder.

; 'YYYY-MM-DD' <-> Julian day
FUNCTION bs_s2_jd, s
  COMPILE_OPT IDL2
  p = STRSPLIT(STRTRIM(s, 2), '-', /EXTRACT)
  IF N_ELEMENTS(p) NE 3 THEN MESSAGE, 'Dates must be YYYY-MM-DD, got: ' + STRING(s)
  RETURN, JULDAY(LONG(p[1]), LONG(p[2]), LONG(p[0]))
END

FUNCTION bs_s2_date, jd
  COMPILE_OPT IDL2
  CALDAT, jd, m, d, y
  RETURN, STRING(y, m, d, FORMAT='(I4.4, "-", I2.2, "-", I2.2)')
END

; first existing file among candidates ('' if none)
FUNCTION bs_s2_first, cands
  COMPILE_OPT IDL2
  FOREACH c, cands DO IF c NE '' THEN IF FILE_TEST(c) THEN RETURN, c
  RETURN, ''
END

; Runs "python <args>" through a .bat file (handles spaces in paths and sets up a conda Python's DLL /
; GDAL / PROJ paths the way activation would); everything it prints goes to LOGF. Returns the exit status.
FUNCTION bs_s2_exec, python, args, logf, TAG=tag
  COMPILE_OPT IDL2
  e = ENVI(/CURRENT)
  IF N_ELEMENTS(tag) EQ 0 THEN tag = 'run'
  q = '"'
  bat = FILEPATH('bp_' + tag + '.bat', ROOT_DIR=FILE_DIRNAME(e.GetTemporaryFilename()))
  lines = ['@echo off', $
    'set "PYROOT=' + FILE_DIRNAME(python) + '"', $
    'set "PATH=%PYROOT%;%PYROOT%\Library\mingw-w64\bin;%PYROOT%\Library\usr\bin;%PYROOT%\Library\bin;%PYROOT%\Scripts;%PYROOT%\bin;%PATH%"', $
    'if exist "%PYROOT%\Library\share\gdal" set "GDAL_DATA=%PYROOT%\Library\share\gdal"', $
    'if exist "%PYROOT%\Library\share\proj" set "PROJ_DATA=%PYROOT%\Library\share\proj"', $
    'set "PYTHONIOENCODING=utf-8"', $
    q + python + q + ' ' + args + ' > ' + q + logf + q + ' 2>&1', $
    'exit /b %ERRORLEVEL%']
  OPENW, u, bat, /GET_LUN
  FOREACH l, lines DO PRINTF, u, l
  FREE_LUN, u
  SPAWN, 'cmd /c call ' + q + bat + q, EXIT_STATUS=st, /HIDE
  RETURN, st
END

; Runs s2_burn_composite.py once. Returns the exit status; LOG (out).
FUNCTION bs_s2_run, python, script, area_args, start, stop, prefix, out_dir, max_cloud, mask_snow, LOG=logf
  COMPILE_OPT IDL2
  q = '"'
  logf = FILEPATH('download_' + prefix + '.log', ROOT_DIR=out_dir)
  od = out_dir
  WHILE STRLEN(od) GT 3 AND (STRMID(od, 0, 1, /REVERSE_OFFSET) EQ '\' OR STRMID(od, 0, 1, /REVERSE_OFFSET) EQ '/') DO $
    od = STRMID(od, 0, STRLEN(od) - 1)   ; a trailing \ before the closing quote would escape it on Windows
  args = q + script + q + ' ' + area_args + ' --start ' + start + ' --end ' + stop + ' --prefix ' + prefix + $
    ' --out-dir ' + q + od + q + ' --resolution 20 --max-cloud ' + STRTRIM(STRING(max_cloud, FORMAT='(F6.1)'), 2) + $
    ' --min-scenes 3'
  IF mask_snow THEN args = args + ' --mask-classes 0 1 8 9 10 11'
  PRINT, 'Downloading ' + prefix + ' ' + start + ' .. ' + stop + '  (log: ' + logf + ')'
  RETURN, bs_s2_exec(python, args, logf, TAG='download_' + prefix)
END

; ------------------------------------------------------------------------------- finding Python
; Packages the download script needs (import name list / pip name list)
FUNCTION bs_s2_imports
  RETURN, 'pystac_client, planetary_computer, odc.stac, rioxarray, geopandas, dask, rasterio'
END
FUNCTION bs_s2_pip_packages
  RETURN, 'pystac-client planetary-computer odc-stac rioxarray geopandas dask rasterio'
END

; Folder for the tool's own Python environment and its remembered settings
FUNCTION bs_s2_home
  COMPILE_OPT IDL2
  d = GETENV('LOCALAPPDATA')
  IF d EQ '' THEN d = FILE_DIRNAME((ENVI(/CURRENT)).GetTemporaryFilename())
  d = FILEPATH('', ROOT_DIR=d, SUBDIRECTORY='BurnPerimeter')
  FILE_MKDIR, d
  RETURN, d
END

FUNCTION bs_s2_readall, f
  COMPILE_OPT IDL2
  n = FILE_LINES(f)
  IF n EQ 0 THEN RETURN, ['']
  t = STRARR(n)
  OPENR, u, f, /GET_LUN & READF, u, t & FREE_LUN, u
  RETURN, t
END

; 1 = this Python runs and has every package; 0 = runs but packages missing; -1 = does not run
FUNCTION bs_s2_test_python, python, logdir
  COMPILE_OPT IDL2
  IF python EQ '' THEN RETURN, -1
  IF ~FILE_TEST(python) THEN RETURN, -1
  IF STRPOS(STRLOWCASE(python), 'windowsapps') GE 0 THEN RETURN, -1     ; Microsoft Store shortcut
  logf = FILEPATH('python_check.log', ROOT_DIR=logdir)
  st = bs_s2_exec(python, '-c "import sys; print(''BP_PY'', sys.version_info[0], sys.version_info[1]); ' + $
    'import ' + bs_s2_imports() + '; print(''BP_OK'')"', logf, TAG='pycheck')
  txt = FILE_TEST(logf) ? STRJOIN(bs_s2_readall(logf), ' ') : ''
  IF STRPOS(txt, 'BP_OK') GE 0 THEN RETURN, 1
  IF STRPOS(txt, 'BP_PY 3') GE 0 THEN RETURN, 0
  RETURN, -1
END

; Every python.exe worth trying, most specific first
FUNCTION bs_s2_candidates, explicit
  COMPILE_OPT IDL2
  c = LIST()
  IF explicit NE '' THEN c.Add, explicit
  c.Add, GETENV('BURNPERIMETER_PYTHON')
  cfg = FILEPATH('python_path.txt', ROOT_DIR=bs_s2_home())
  IF FILE_TEST(cfg) THEN c.Add, STRTRIM((bs_s2_readall(cfg))[0], 2)
  c.Add, FILEPATH('python.exe', ROOT_DIR=bs_s2_home(), SUBDIRECTORY=['pyenv', 'Scripts'])
  homes = [GETENV('USERPROFILE'), GETENV('LOCALAPPDATA'), GETENV('PROGRAMDATA'), 'C:\']
  FOREACH h, homes DO BEGIN
    IF h EQ '' THEN CONTINUE
    FOREACH d, ['anaconda3', 'miniconda3', 'miniforge3', 'mambaforge', 'Anaconda3', 'Miniconda3'] DO BEGIN
      base = FILEPATH('', ROOT_DIR=h, SUBDIRECTORY=d)
      IF ~FILE_TEST(base, /DIRECTORY) THEN CONTINUE
      envs = FILE_SEARCH(base + 'envs\*\python.exe', COUNT=nenv)          ; conda environments, one level down
      IF nenv GT 0 THEN FOREACH x, envs DO c.Add, x
      c.Add, base + 'python.exe'
    ENDFOREACH
  ENDFOREACH
  pys = FILE_SEARCH(FILEPATH('Python3*', ROOT_DIR=GETENV('LOCALAPPDATA'), SUBDIRECTORY=['Programs', 'Python']), 'python.exe', COUNT=np)
  IF np GT 0 THEN FOREACH x, REVERSE(pys) DO c.Add, x
  SPAWN, 'where python', w, /HIDE
  FOREACH x, w DO IF STRPOS(STRLOWCASE(x), 'windowsapps') LT 0 AND STRPOS(x, '.exe') GT 0 THEN c.Add, STRTRIM(x, 2)
  SPAWN, 'py -3 -c "import sys; print(sys.executable)"', w, /HIDE
  FOREACH x, w DO IF STRPOS(x, 'python') GE 0 AND STRPOS(x, '.exe') GT 0 THEN c.Add, STRTRIM(x, 2)
  ; unique, existing, in order
  out = LIST()
  FOREACH x, c DO IF x NE '' THEN IF FILE_TEST(x) AND (N_ELEMENTS(out.Where(x)) EQ 0) THEN out.Add, x
  RETURN, out
END

; Finds a Python with the download packages. If none has them and AUTO_INSTALL is set, creates the
; tool's own environment (%LOCALAPPDATA%\BurnPerimeter\pyenv) from any working Python 3 and installs
; the packages there with pip. NOTE (out): what happened, for the summary.
FUNCTION bs_s2_find_python, explicit, out_dir, AUTO_INSTALL=auto, NOTE=note
  COMPILE_OPT IDL2
  home = bs_s2_home()
  cands = bs_s2_candidates(explicit)
  base = ''
  FOREACH x, cands DO BEGIN
    r = bs_s2_test_python(x, out_dir)
    IF r EQ 1 THEN BEGIN
      bs_write_summary, FILEPATH('python_path.txt', ROOT_DIR=home), [x]
      note = 'Python: ' + x
      RETURN, x
    ENDIF
    IF r EQ 0 AND base EQ '' THEN base = x
  ENDFOREACH
  IF base EQ '' THEN MESSAGE, 'This computer has no working Python 3 (checked ' + STRTRIM(cands.Count(), 2) + $
    ' locations). Install Python 3.10 or newer from https://www.python.org/downloads/ (tick "Add python.exe to PATH") ' + $
    'or Anaconda, then run the tool again. The download packages are then installed automatically.'
  IF ~KEYWORD_SET(auto) THEN MESSAGE, 'Python was found (' + base + ') but without the download packages. ' + $
    'Tick "Install missing Python packages", or install them yourself: pip install ' + bs_s2_pip_packages()
  ; create the tool's own environment and install the packages (needs internet; a few minutes)
  venv = FILEPATH('', ROOT_DIR=home, SUBDIRECTORY='pyenv')
  vpy = FILEPATH('python.exe', ROOT_DIR=venv, SUBDIRECTORY='Scripts')
  ilog = FILEPATH('python_install.log', ROOT_DIR=out_dir)
  PRINT, 'Installing the download packages into ' + venv + ' (one time, a few minutes; log: ' + ilog + ')'
  IF ~FILE_TEST(vpy) THEN BEGIN
    st = bs_s2_exec(base, '-m venv "' + STRMID(venv, 0, STRLEN(venv) - 1) + '"', ilog, TAG='mkvenv')
    IF ~FILE_TEST(vpy) THEN MESSAGE, 'Could not create a Python environment from ' + base + '. End of ' + ilog + ':' + $
      STRING(10B) + bs_s2_tail(ilog, 8)
  ENDIF
  st = bs_s2_exec(vpy, '-m pip install --upgrade pip ' + bs_s2_pip_packages(), ilog, TAG='pipinstall')
  IF bs_s2_test_python(vpy, out_dir) NE 1 THEN MESSAGE, 'Installing the Python packages failed (internet or proxy?). ' + $
    'End of ' + ilog + ':' + STRING(10B) + bs_s2_tail(ilog, 10)
  bs_write_summary, FILEPATH('python_path.txt', ROOT_DIR=home), [vpy]
  note = 'Python: ' + vpy + ' (created by the tool from ' + base + ', packages installed)'
  RETURN, vpy
END

; last lines of a log, for error messages
FUNCTION bs_s2_tail, logf, n
  COMPILE_OPT IDL2
  IF ~FILE_TEST(logf) THEN RETURN, '(no log written - is the Python path right?)'
  nl = FILE_LINES(logf)
  IF nl EQ 0 THEN RETURN, '(empty log)'
  t = STRARR(nl)
  OPENR, u, logf, /GET_LUN & READF, u, t & FREE_LUN, u
  RETURN, STRJOIN(t[(nl - n) > 0:*], STRING(10B))
END

; One composite with automatic widening: if no usable scenes, move the far end of the window out by
; WIDEN days, up to 2 times (pre: earlier start; post: later end). Returns the composite path.
FUNCTION bs_s2_composite, python, script, area_args, jd0, jd1, prefix, out_dir, max_cloud, mask_snow, $
  WIDEN=widen, PRE=is_pre, USED=used
  COMPILE_OPT IDL2
  IF N_ELEMENTS(widen) EQ 0 THEN widen = 30
  FOR k=0, 2 DO BEGIN
    a = bs_s2_date(jd0) & b = bs_s2_date(jd1)
    want = FILEPATH(prefix + '_S2L2A_' + STRJOIN(STRSPLIT(a, '-', /EXTRACT)) + '_' + $
      STRJOIN(STRSPLIT(b, '-', /EXTRACT)) + '_median_20m.tif', ROOT_DIR=out_dir)
    IF FILE_TEST(want) THEN BEGIN
      used = a + ' .. ' + b + ' (existing file reused)'
      RETURN, want
    ENDIF
    st = bs_s2_run(python, script, area_args, a, b, prefix, out_dir, max_cloud, mask_snow, LOG=logf)
    IF FILE_TEST(want) THEN BEGIN
      used = a + ' .. ' + b
      RETURN, want
    ENDIF
    tail = bs_s2_tail(logf, 8)
    ; the script raises "RuntimeError: No ... scenes ... Widen the date range" when a window is empty;
    ; any other failure (Python or a package missing, no internet) stops here with the log
    IF STRPOS(tail, 'Widen the date range') LT 0 THEN $
      MESSAGE, 'Download failed (' + prefix + ', exit status ' + STRTRIM(st, 2) + '). End of ' + logf + ':' + STRING(10B) + tail
    IF k LT 2 THEN BEGIN
      IF KEYWORD_SET(is_pre) THEN jd0 = jd0 - widen ELSE jd1 = jd1 + widen
      PRINT, 'No usable scenes; widening the ' + prefix + ' window by ', widen, ' days'
    ENDIF
  ENDFOR
  MESSAGE, 'No usable Sentinel-2 scenes for ' + prefix + ' even after widening to ' + bs_s2_date(jd0) + ' .. ' + $
    bs_s2_date(jd1) + '. Try a higher MAX_CLOUD or other dates. End of log:' + STRING(10B) + bs_s2_tail(logf, 8)
END

PRO bs_s2_download, INPUT_AOI=aoi, FIRE_LON=lon, FIRE_LAT=lat, AOI_SIZE_KM=size_km, $
  FIRE_START_DATE=fstart, FIRE_END_DATE=fend, PRE_DAYS=pre_days, POST_DAYS=post_days, $
  PRE_START=pre_s, PRE_END=pre_e, POST_START=post_s, POST_END=post_e, $
  MAX_CLOUD=max_cloud, MASK_SNOW=mask_snow, PYTHON_EXE=python, INSTALL_PACKAGES=auto_install, SCRIPT_PATH=script, $
  OUTPUT_DIRECTORY=out_dir, $
  OUTPUT_PRE_URI=pre_uri, OUTPUT_POST_URI=post_uri, OUTPUT_SUMMARY=summary_file
  COMPILE_OPT IDL2
  e = ENVI(/CURRENT)
  q = '"'
  IF N_ELEMENTS(size_km) EQ 0 THEN size_km = 30.0
  IF N_ELEMENTS(pre_days) EQ 0 THEN pre_days = 30
  IF N_ELEMENTS(post_days) EQ 0 THEN post_days = 30
  IF N_ELEMENTS(max_cloud) EQ 0 THEN max_cloud = 10.0
  mask_snow = KEYWORD_SET(mask_snow)
  ; output folder
  IF N_ELEMENTS(out_dir) EQ 0 THEN out_dir = ''
  IF ISA(out_dir, 'ENVIURI') THEN out_dir = out_dir.URI
  IF out_dir EQ '' THEN out_dir = FILEPATH('s2_download_' + STRJOIN(STRSPLIT(SYSTIME(), ' :', /EXTRACT), '_'), $
    ROOT_DIR=FILE_DIRNAME(e.GetTemporaryFilename()))
  FILE_MKDIR, out_dir
  ; Python and the download script
  IF N_ELEMENTS(python) EQ 0 THEN python = ''
  IF N_ELEMENTS(auto_install) EQ 0 THEN auto_install = 1
  IF python NE '' AND ~FILE_TEST(python) THEN MESSAGE, 'Python not found at the given path: ' + python
  python = bs_s2_find_python(python, out_dir, AUTO_INSTALL=auto_install, NOTE=py_note)
  PRINT, py_note
  IF N_ELEMENTS(script) EQ 0 THEN script = ''
  IF script EQ '' THEN script = bs_s2_first([ $
    FILEPATH('s2_burn_composite.py', ROOT_DIR=FILE_DIRNAME(ROUTINE_FILEPATH('bs_s2_download'))), $
    FILEPATH('s2_burn_composite.py', ROOT_DIR=e.ROOT_DIR, SUBDIRECTORY='custom_code')])
  IF script EQ '' OR ~FILE_TEST(script) THEN MESSAGE, 's2_burn_composite.py not found; set SCRIPT_PATH.'
  ; area: AOI vector, else a square of AOI_SIZE_KM around the fire location
  IF ISA(aoi, 'ENVIVector') THEN BEGIN
    area_args = '--aoi ' + q + aoi.URI + q & area_note = 'AOI: ' + aoi.URI
  ENDIF ELSE IF ISA(aoi, 'STRING') && STRTRIM(aoi, 2) NE '' THEN BEGIN
    area_args = '--aoi ' + q + aoi + q & area_note = 'AOI: ' + aoi
  ENDIF ELSE BEGIN
    IF N_ELEMENTS(lon) EQ 0 OR N_ELEMENTS(lat) EQ 0 THEN MESSAGE, 'Give an area of interest (INPUT_AOI), or FIRE_LON and FIRE_LAT.'
    h = size_km / 2.0
    dlat = h / 111.32D & dlon = h / (111.32D * COS(lat * !DPI / 180D))
    w = lon - dlon & s = lat - dlat & ee = lon + dlon & n = lat + dlat
    area_args = '--bbox ' + STRJOIN(STRTRIM(STRING([w, s, ee, n], FORMAT='(F12.6)'), 2), ' ')
    area_note = STRING(size_km, size_km, lon, lat, FORMAT='("AOI: ", F5.1, " x ", F5.1, " km around ", F11.5, ", ", F10.5)')
  ENDELSE
  ; date windows
  IF N_ELEMENTS(fstart) EQ 0 THEN fstart = ''
  IF N_ELEMENTS(fend) EQ 0 THEN fend = ''
  IF N_ELEMENTS(pre_s) EQ 0 THEN pre_s = ''
  IF N_ELEMENTS(pre_e) EQ 0 THEN pre_e = ''
  IF N_ELEMENTS(post_s) EQ 0 THEN post_s = ''
  IF N_ELEMENTS(post_e) EQ 0 THEN post_e = ''
  IF fstart EQ '' AND (pre_s EQ '' OR pre_e EQ '' OR post_s EQ '' OR post_e EQ '') THEN $
    MESSAGE, 'Give FIRE_START_DATE (YYYY-MM-DD), or all four window dates.'
  IF fstart NE '' THEN BEGIN
    js = bs_s2_jd(fstart) & je = (fend NE '') ? bs_s2_jd(fend) : js
    IF je LT js THEN MESSAGE, 'FIRE_END_DATE is before FIRE_START_DATE.'
  ENDIF
  p0 = (pre_s NE '') ? bs_s2_jd(pre_s) : js - pre_days
  p1 = (pre_e NE '') ? bs_s2_jd(pre_e) : js - 1
  q0 = (post_s NE '') ? bs_s2_jd(post_s) : je + 1
  q1 = (post_e NE '') ? bs_s2_jd(post_e) : je + post_days
  IF p1 LE p0 OR q1 LE q0 THEN MESSAGE, 'Each window must end after it starts.'
  IF q1 GT SYSTIME(/JULIAN) THEN PRINT, 'Note: the post-fire window runs into the future; only scenes acquired so far are used.'

  t0 = SYSTIME(/SECONDS)
  pre_uri = bs_s2_composite(python, script, area_args, p0, p1, 'pre', out_dir, max_cloud, mask_snow, /PRE, USED=pre_used)
  post_uri = bs_s2_composite(python, script, area_args, q0, q1, 'post', out_dir, max_cloud, mask_snow, USED=post_used)
  ; the two must share a grid (same AOI -> same snapped UTM grid)
  a = e.OpenRaster(pre_uri) & b = e.OpenRaster(post_uri)
  same = bs_same_grid(a, b)
  info = STRING(a.NCOLUMNS, a.NROWS, a.NBANDS, FORMAT='(I0, " x ", I0, " pixels, ", I0, " bands")')
  summary_file = FILEPATH('download_summary.txt', ROOT_DIR=out_dir)
  lines = ['Sentinel-2 L2A download (Microsoft Planetary Computer) - ' + SYSTIME(), area_note, $
    'pre-fire window:  ' + pre_used, 'post-fire window: ' + post_used, $
    'pre:  ' + pre_uri, 'post: ' + post_uri, 'grid: ' + info + (same ? ', identical for pre and post' : ', DIFFERENT - resample before Burn Perimeter'), $
    'cloud limit (%): ' + STRTRIM(max_cloud, 2) + (mask_snow ? ', snow masked' : ''), py_note, $
    STRING('time (s): ', SYSTIME(/SECONDS) - t0, FORMAT='(A, F8.1)'), $
    'Next: Burn Perimeter with these two images' + ((N_ELEMENTS(lon) GT 0) ? STRING(lon, lat, FORMAT='(" and the fire location ", F11.5, ", ", F10.5)') : '.')]
  bs_write_summary, summary_file, lines
  PRINT, lines, FORMAT='(A)'
  IF ~same THEN MESSAGE, 'Pre and post composites are on different grids.', /INFORMATIONAL
END
