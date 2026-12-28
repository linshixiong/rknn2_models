@echo off
setlocal

REM Push Emdoor AI voice models (ASR + TTS + optional KWS) to RK3576 /model/
REM
REM Supports two directory layouts:
REM   1. Standalone bundle mode (asr\, tts_rknn2\, or kws\ next to this script)
REM   2. SDK repository mode (auto-locates rknn\work\ and external\rknn3-model-zoo\)
REM
REM Usage:
REM   push.bat                         Push ASR + all 3 TTS models + KWS (if present) and restart
REM   push.bat 10.15.11.147:5556       Specify adb device serial
REM   push.bat --melo-only             Push ASR + MeloTTS (+ KWS if enabled)
REM   push.bat --asr-only              Push ASR only
REM   push.bat --tts-only              Push TTS only
REM   push.bat --no-kws                Skip KWS model and sherpa-onnx libs
REM   push.bat --no-restart            Do not stop/restart containers or em-voiced
REM
REM Environment:
REM   ADB=C:\path\to\adb.exe           Override adb executable path

set "SCRIPT_DIR=%~dp0"
if "%SCRIPT_DIR:~-1%"=="\" set "SCRIPT_DIR=%SCRIPT_DIR:~0,-1%"
for %%I in ("%SCRIPT_DIR%\..\..\..") do set "SDK_ROOT=%%~fI"

if defined ADB goto check_explicit_adb
set "ADB=adb"
where adb >nul 2>&1
if not errorlevel 1 goto adb_ready
if exist "C:\platform-tools\adb.exe" (
    set "ADB=C:\platform-tools\adb.exe"
    goto adb_ready
)
echo [ERROR] adb not found. Add adb to PATH or set ADB=C:\path\to\adb.exe
exit /b 1

:check_explicit_adb
if exist "%ADB%" goto adb_ready
where "%ADB%" >nul 2>&1
if not errorlevel 1 goto adb_ready
echo [ERROR] Explicit ADB does not exist or is not executable: %ADB%
exit /b 1

:adb_ready
set "SERIAL="
set "DO_ASR=1"
set "DO_TTS=1"
set "DO_MATCHA=1"
set "DO_KOKORO=1"
set "DO_KWS=1"
set "DO_RESTART=1"

:parse_args
if "%~1"=="" goto args_done
if /i "%~1"=="-s" goto parse_serial
if /i "%~1"=="--serial" goto parse_serial
if /i "%~1"=="--asr-only" (
    set "DO_ASR=1"
    set "DO_TTS=0"
    set "DO_KWS=0"
    shift
    goto parse_args
)
if /i "%~1"=="--tts-only" (
    set "DO_ASR=0"
    set "DO_TTS=1"
    set "DO_KWS=0"
    shift
    goto parse_args
)
if /i "%~1"=="--melo-only" (
    set "DO_MATCHA=0"
    set "DO_KOKORO=0"
    shift
    goto parse_args
)
if /i "%~1"=="--no-kws" (
    set "DO_KWS=0"
    shift
    goto parse_args
)
if /i "%~1"=="--no-restart" (
    set "DO_RESTART=0"
    shift
    goto parse_args
)
if /i "%~1"=="-h" goto usage
if /i "%~1"=="--help" goto usage
set "CUR_ARG=%~1"
if "%CUR_ARG:~0,1%"=="-" goto bad_arg
if defined SERIAL goto bad_arg
set "SERIAL=%~1"
shift
goto parse_args

:parse_serial
if "%~2"=="" (
    echo [ERROR] Missing serial argument for %~1
    exit /b 1
)
set "SERIAL=%~2"
shift
shift
goto parse_args

:bad_arg
echo [ERROR] Unknown argument: %~1
goto usage

:usage
echo Usage: push.bat [adb_serial] [-s serial] [--melo-only] [--asr-only] [--tts-only] [--no-kws] [--no-restart]
exit /b 1

:args_done
if defined SERIAL (
    set "ADB_CMD="%ADB%" -s %SERIAL%"
) else (
    set "ADB_CMD="%ADB%""
)

echo ^>^>^> Checking adb connection ...
%ADB_CMD% get-state >nul
if errorlevel 1 (
    echo [ERROR] No connected adb device detected.
    exit /b 1
)

set "MODE=sdk"
if exist "%SCRIPT_DIR%\asr" set "MODE=standalone"
if exist "%SCRIPT_DIR%\tts_rknn2" set "MODE=standalone"
if exist "%SCRIPT_DIR%\kws" set "MODE=standalone"

if "%MODE%"=="standalone" goto mode_standalone
echo ^>^>^> Mode: SDK repository ^(%SDK_ROOT%^)
set "ASR_ENC=%SDK_ROOT%\rknn\work\step0_rk3576\out_rk3576\asr_encoder_offline_fp16.rknn"
set "ASR_LLM=%SDK_ROOT%\rknn\work\step0_rk3576\out_rk3576\asr_thinker_w8a8.rkllm"
set "ASR_EMB=%SDK_ROOT%\rknn\work\step0_rk3576\models\Qwen3-ASR-0.6B-thinker-hf\embed_tokens.fp16.bin"
set "ASR_MEL=%SDK_ROOT%\external\rknn3-model-zoo\examples\whisper\model\mel_128_filters.txt"
set "ASR_VOC=%SDK_ROOT%\rknn\work\step0_rk3576\models\Qwen3-ASR-0.6B-thinker-hf\vocab.json"

set "MELO_DEC=%SDK_ROOT%\rknn\work\tts_rknn2\out_rk3576\melotts_decoder_fp16.rknn"
set "MELO_DIR=%SDK_ROOT%\rknn\work\tts_rknn2\models\melotts_rknn2"
set "MATCHA_VOC=%SDK_ROOT%\rknn\work\tts_rknn2\out_rk3576\vocos_16khz_t256_fp16.rknn"
set "MATCHA_DIR=%SDK_ROOT%\rknn\work\tts_rknn2\models\matcha-icefall-zh-en"
set "KOKORO_DEC=%SDK_ROOT%\rknn\work\tts_rknn2\out_rk3576\kokoro_decoder_t50_fp16.rknn"
set "KOKORO_DIR=%SDK_ROOT%\rknn\work\tts_rknn2\models\kokoro-multi-lang-v1_1"
set "KOKORO_ONNX=%SDK_ROOT%\rknn\work\tts_rknn2\onnx"

set "KWS_DIR=%SDK_ROOT%\rknn\work\kws_sherpa\deploy_kws"
set "KWS_LIB_DIR=%SDK_ROOT%\rknn\work\kws_sherpa\sherpa-onnx-v2.0.4-linux-aarch64-shared-cpu-lib\lib"
goto start_push

:mode_standalone
echo ^>^>^> Mode: standalone bundle ^(%SCRIPT_DIR%^)
set "ASR_ENC=%SCRIPT_DIR%\asr\asr_encoder_offline_fp16.rknn"
set "ASR_LLM=%SCRIPT_DIR%\asr\asr_thinker_w8a8.rkllm"
set "ASR_EMB=%SCRIPT_DIR%\asr\embed_tokens.fp16.bin"
set "ASR_MEL=%SCRIPT_DIR%\asr\mel_128_filters.txt"
set "ASR_VOC=%SCRIPT_DIR%\asr\vocab.json"

set "MELO_DEC=%SCRIPT_DIR%\tts_rknn2\melotts_decoder_fp16.rknn"
set "MELO_DIR=%SCRIPT_DIR%\tts_rknn2\melo"
set "MATCHA_VOC=%SCRIPT_DIR%\tts_rknn2\vocos_16khz_t256_fp16.rknn"
set "MATCHA_DIR=%SCRIPT_DIR%\tts_rknn2\matcha"
set "KOKORO_DEC=%SCRIPT_DIR%\tts_rknn2\kokoro_decoder_t50_fp16.rknn"
set "KOKORO_DIR=%SCRIPT_DIR%\tts_rknn2\kokoro"
set "KOKORO_ONNX=%SCRIPT_DIR%\tts_rknn2\kokoro"

set "KWS_DIR=%SCRIPT_DIR%\kws"
set "KWS_LIB_DIR=%SCRIPT_DIR%\sherpa-kws"

:start_push
if "%DO_RESTART%"=="1" (
    echo ^>^>^> Stopping running voice containers and em-voiced ...
    %ADB_CMD% shell "systemctl stop em-voiced 2>/dev/null || true; if command -v emdoor-voice-containers >/dev/null 2>&1; then emdoor-voice-containers down; fi" || exit /b 1
)

if "%DO_ASR%"=="1" (
    echo ^>^>^> Pushing ASR model ^(Qwen3-ASR-0.6B, ~1.56 GB^) -^> /model/asr/
    %ADB_CMD% shell "mkdir -p /model/asr" || exit /b 1
    call :push_file "%ASR_ENC%" "/model/asr/asr_encoder_offline_fp16.rknn" || exit /b 1
    call :push_file "%ASR_LLM%" "/model/asr/asr_thinker_w8a8.rkllm" || exit /b 1
    call :push_file "%ASR_EMB%" "/model/asr/embed_tokens.fp16.bin" || exit /b 1
    call :push_file "%ASR_MEL%" "/model/asr/mel_128_filters.txt" || exit /b 1
    call :push_file "%ASR_VOC%" "/model/asr/vocab.json" || exit /b 1
)

if "%DO_TTS%"=="1" (
    echo ^>^>^> Pushing MeloTTS model ^(~112 MB^) -^> /model/tts_rknn2/
    %ADB_CMD% shell "mkdir -p /model/tts_rknn2/melo" || exit /b 1
    call :push_file "%MELO_DEC%" "/model/tts_rknn2/melotts_decoder_fp16.rknn" || exit /b 1
    call :push_file "%MELO_DIR%\encoder.onnx" "/model/tts_rknn2/melo/encoder.onnx" || exit /b 1
    call :push_file "%MELO_DIR%\lexicon.txt" "/model/tts_rknn2/melo/lexicon.txt" || exit /b 1
    call :push_file "%MELO_DIR%\tokens.txt" "/model/tts_rknn2/melo/tokens.txt" || exit /b 1
    call :push_file "%MELO_DIR%\g.bin" "/model/tts_rknn2/melo/g.bin" || exit /b 1

    if "%DO_MATCHA%"=="1" if exist "%MATCHA_VOC%" (
        echo ^>^>^> Pushing Matcha-TTS model ^(~102 MB^) -^> /model/tts_rknn2/
        %ADB_CMD% shell "mkdir -p /model/tts_rknn2/matcha" || exit /b 1
        call :push_file "%MATCHA_VOC%" "/model/tts_rknn2/vocos_16khz_t256_fp16.rknn" || exit /b 1
        call :push_file "%MATCHA_DIR%\model-steps-3.onnx" "/model/tts_rknn2/matcha/model-steps-3.onnx" || exit /b 1
        call :push_file "%MATCHA_DIR%\lexicon.txt" "/model/tts_rknn2/matcha/lexicon.txt" || exit /b 1
        call :push_file "%MATCHA_DIR%\tokens.txt" "/model/tts_rknn2/matcha/tokens.txt" || exit /b 1
    )

    if "%DO_KOKORO%"=="1" if exist "%KOKORO_DEC%" (
        echo ^>^>^> Pushing Kokoro-82M v1.1-zh model ^(~292 MB^) -^> /model/tts_rknn2/
        %ADB_CMD% shell "mkdir -p /model/tts_rknn2/kokoro" || exit /b 1
        call :push_file "%KOKORO_DEC%" "/model/tts_rknn2/kokoro_decoder_t50_fp16.rknn" || exit /b 1
        call :push_file "%KOKORO_ONNX%\kokoro_encoder.onnx" "/model/tts_rknn2/kokoro/kokoro_encoder.onnx" || exit /b 1
        call :push_file "%KOKORO_ONNX%\kokoro_har_gen.onnx" "/model/tts_rknn2/kokoro/kokoro_har_gen.onnx" || exit /b 1
        call :push_file "%KOKORO_ONNX%\istft_cos_w.bin" "/model/tts_rknn2/kokoro/istft_cos_w.bin" || exit /b 1
        call :push_file "%KOKORO_ONNX%\istft_sin_w.bin" "/model/tts_rknn2/kokoro/istft_sin_w.bin" || exit /b 1
        call :push_file "%KOKORO_DIR%\voices.bin" "/model/tts_rknn2/kokoro/voices.bin" || exit /b 1
        call :push_file "%KOKORO_DIR%\lexicon-zh.txt" "/model/tts_rknn2/kokoro/lexicon-zh.txt" || exit /b 1
        call :push_file "%KOKORO_DIR%\lexicon-us-en.txt" "/model/tts_rknn2/kokoro/lexicon-us-en.txt" || exit /b 1
        call :push_file "%KOKORO_DIR%\tokens.txt" "/model/tts_rknn2/kokoro/tokens.txt" || exit /b 1
    )
)

if "%DO_KWS%"=="1" if exist "%KWS_DIR%" (
    echo ^>^>^> Pushing sherpa-onnx KWS model ^(~4.6 MB^) -^> /model/kws/
    %ADB_CMD% shell "mkdir -p /model/kws" || exit /b 1
    call :push_file "%KWS_DIR%\encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx" "/model/kws/encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx" || exit /b 1
    if exist "%KWS_DIR%\encoder-epoch-12-avg-2-chunk-16-left-64.onnx" call :push_file "%KWS_DIR%\encoder-epoch-12-avg-2-chunk-16-left-64.onnx" "/model/kws/encoder-epoch-12-avg-2-chunk-16-left-64.onnx" || exit /b 1
    call :push_file "%KWS_DIR%\decoder-epoch-12-avg-2-chunk-16-left-64.onnx" "/model/kws/decoder-epoch-12-avg-2-chunk-16-left-64.onnx" || exit /b 1
    call :push_file "%KWS_DIR%\joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx" "/model/kws/joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx" || exit /b 1
    call :push_file "%KWS_DIR%\tokens.txt" "/model/kws/tokens.txt" || exit /b 1
    call :push_kws_keywords || exit /b 1
    if exist "%KWS_DIR%\commands.txt" call :push_file "%KWS_DIR%\commands.txt" "/model/kws/commands.txt"
    %ADB_CMD% shell "chmod 644 /model/kws/*.onnx /model/kws/*.txt" || exit /b 1
    if exist "%KWS_LIB_DIR%" (
        echo ^>^>^> Pushing sherpa-onnx runtime libs ^(~41 MB^) -^> /model/kws/lib/ ^(OTA-safe^)
        %ADB_CMD% shell "mkdir -p /model/kws/lib" || exit /b 1
        call :push_file "%KWS_LIB_DIR%\libonnxruntime.so" "/model/kws/lib/libonnxruntime.so" || exit /b 1
        call :push_file "%KWS_LIB_DIR%\libsherpa-onnx-c-api.so" "/model/kws/lib/libsherpa-onnx-c-api.so" || exit /b 1
        %ADB_CMD% shell "chmod 755 /model/kws/lib/*.so" || exit /b 1
    )
)

%ADB_CMD% shell "sync && df -h /model" || exit /b 1

if "%DO_RESTART%"=="1" (
    echo ^>^>^> Starting voice containers and restarting em-voiced ...
    %ADB_CMD% shell "set -e; if command -v emdoor-voice-containers >/dev/null 2>&1; then emdoor-voice-containers up; fi; if systemctl cat em-voiced.service >/dev/null 2>&1; then systemctl restart em-voiced; sleep 6; em-voicectl caps; fi" || exit /b 1
)

echo ^>^>^> Done!
exit /b 0

:push_file
if not exist "%~1" (
    echo [ERROR] Missing file: %~1
    exit /b 1
)
echo   -^> %~2
%ADB_CMD% push "%~1" "%~2" >nul
exit /b %errorlevel%

:push_kws_keywords
set "KWS_KEYWORDS=%KWS_DIR%\keywords.txt"
if "%MODE%"=="sdk" if exist "%SCRIPT_DIR%\keywords.txt" set "KWS_KEYWORDS=%SCRIPT_DIR%\keywords.txt"
call :push_file "%KWS_KEYWORDS%" "/model/kws/keywords.txt"
exit /b %errorlevel%
