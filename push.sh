#!/usr/bin/env bash
# 一键推送 Emdoor AI 语音模型（ASR + TTS + 可选 KWS）到 RK3576 板端 /model/
#
# 同时支持两种目录结构：
#   1. SDK 仓库模式（自动定位 rknn/work/ 与 external/rknn3-model-zoo/）
#   2. 独立分发包模式（脚本同级存在 asr/、tts_rknn2/、kws/）
#
# 用法：
#   ./push.sh                        # 默认推送 ASR + 全部 3 套 TTS + KWS（若存在），并重启容器与 em-voiced
#   ./push.sh -s 10.15.11.147:5556   # 指定 adb 设备序列号
#   ./push.sh --melo-only            # 仅推送 ASR + MeloTTS（省空间/快）
#   ./push.sh --asr-only             # 仅推送 ASR
#   ./push.sh --tts-only             # 仅推送 TTS
#   ./push.sh --no-kws               # 跳过 KWS 唤醒模型与运行库
#   ./push.sh --no-restart           # 推送后不重启容器/服务
#
# 环境变量：
#   ADB=/path/to/adb   覆盖 adb 路径

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SDK_ROOT="$(cd "${SCRIPT_DIR}/../../.." 2>/dev/null && pwd || pwd)"

ADB_BIN="${ADB:-}"
if [ -z "${ADB_BIN}" ]; then
    if [ -x /mnt/disk1/platform-tools/adb ]; then
        ADB_BIN="/mnt/disk1/platform-tools/adb"
    elif command -v adb >/dev/null 2>&1; then
        ADB_BIN="$(command -v adb)"
    else
        echo "错误：未找到 adb，请通过 ADB=/path/to/adb 指定。" >&2
        exit 1
    fi
fi

SERIAL=""
DO_ASR=1
DO_TTS=1
DO_MATCHA=1
DO_KOKORO=1
DO_KWS=1
DO_RESTART=1

while [ $# -gt 0 ]; do
    case "$1" in
        -s|--serial)
            if [ $# -lt 2 ] || [ -z "${2:-}" ]; then
                echo "错误：$1 缺少设备序列号参数" >&2
                exit 1
            fi
            SERIAL="$2"; shift 2 ;;
        --asr-only)
            DO_ASR=1; DO_TTS=0; DO_KWS=0; shift ;;
        --tts-only)
            DO_ASR=0; DO_TTS=1; DO_KWS=0; shift ;;
        --melo-only)
            DO_MATCHA=0; DO_KOKORO=0; shift ;;
        --no-kws)
            DO_KWS=0; shift ;;
        --no-restart)
            DO_RESTART=0; shift ;;
        -h|--help)
            sed -n '2,18p' "${BASH_SOURCE[0]}"; exit 0 ;;
        *)
            echo "未知参数：$1（使用 --help 查看用法）" >&2
            exit 1 ;;
    esac
done

ADB_CMD=("${ADB_BIN}")
if [ -n "${SERIAL}" ]; then
    ADB_CMD+=(-s "${SERIAL}")
fi

# 检查设备连接
echo ">>> 检查 adb 连接 (${ADB_BIN}${SERIAL:+ -s ${SERIAL}}) ..."
"${ADB_CMD[@]}" get-state >/dev/null

# 检测目录模式（独立包 vs SDK 仓库）
if [ -d "${SCRIPT_DIR}/asr" ] || [ -d "${SCRIPT_DIR}/tts_rknn2" ] || [ -d "${SCRIPT_DIR}/kws" ]; then
    MODE="standalone"
    echo ">>> 模式：独立分发包 (${SCRIPT_DIR})"
    ASR_ENC="${SCRIPT_DIR}/asr/asr_encoder_offline_fp16.rknn"
    ASR_LLM="${SCRIPT_DIR}/asr/asr_thinker_w8a8.rkllm"
    ASR_EMB="${SCRIPT_DIR}/asr/embed_tokens.fp16.bin"
    ASR_MEL="${SCRIPT_DIR}/asr/mel_128_filters.txt"
    ASR_VOC="${SCRIPT_DIR}/asr/vocab.json"

    MELO_DEC="${SCRIPT_DIR}/tts_rknn2/melotts_decoder_fp16.rknn"
    MELO_DIR="${SCRIPT_DIR}/tts_rknn2/melo"
    MATCHA_VOC="${SCRIPT_DIR}/tts_rknn2/vocos_16khz_t256_fp16.rknn"
    MATCHA_DIR="${SCRIPT_DIR}/tts_rknn2/matcha"
    KOKORO_DEC="${SCRIPT_DIR}/tts_rknn2/kokoro_decoder_t50_fp16.rknn"
    KOKORO_DIR="${SCRIPT_DIR}/tts_rknn2/kokoro"

    KWS_DIR="${SCRIPT_DIR}/kws"
    KWS_LIB_DIR="${SCRIPT_DIR}/sherpa-kws"
else
    MODE="sdk"
    echo ">>> 模式：SDK 仓库 (${SDK_ROOT})"
    ASR_OUT="${SDK_ROOT}/rknn/work/step0_rk3576/out_rk3576"
    ASR_MOD="${SDK_ROOT}/rknn/work/step0_rk3576/models/Qwen3-ASR-0.6B-thinker-hf"
    ASR_ENC="${ASR_OUT}/asr_encoder_offline_fp16.rknn"
    ASR_LLM="${ASR_OUT}/asr_thinker_w8a8.rkllm"
    ASR_EMB="${ASR_MOD}/embed_tokens.fp16.bin"
    ASR_MEL="${SDK_ROOT}/external/rknn3-model-zoo/examples/whisper/model/mel_128_filters.txt"
    ASR_VOC="${ASR_MOD}/vocab.json"

    TTS_OUT="${SDK_ROOT}/rknn/work/tts_rknn2/out_rk3576"
    TTS_MOD="${SDK_ROOT}/rknn/work/tts_rknn2/models"
    TTS_ONNX="${SDK_ROOT}/rknn/work/tts_rknn2/onnx"
    MELO_DEC="${TTS_OUT}/melotts_decoder_fp16.rknn"
    MELO_DIR="${TTS_MOD}/melotts_rknn2"
    MATCHA_VOC="${TTS_OUT}/vocos_16khz_t256_fp16.rknn"
    MATCHA_DIR="${TTS_MOD}/matcha-icefall-zh-en"
    KOKORO_DEC="${TTS_OUT}/kokoro_decoder_t50_fp16.rknn"
    KOKORO_DIR="${TTS_MOD}/kokoro-multi-lang-v1_1"

    KWS_DIR="${SDK_ROOT}/rknn/work/kws_sherpa/deploy_kws"
    KWS_LIB_DIR="${SDK_ROOT}/rknn/work/kws_sherpa/sherpa-onnx-v2.0.4-linux-aarch64-shared-cpu-lib/lib"
fi

push_file() {
    local src="$1"
    local dst="$2"
    if [ ! -f "${src}" ]; then
        echo "错误：缺少文件 ${src}" >&2
        exit 1
    fi
    echo "  -> ${dst}"
    "${ADB_CMD[@]}" push "${src}" "${dst}" >/dev/null
}

# 若需重启，先停止在运行的容器与 em-voiced，避免覆盖正在映射的模型/库文件
if [ "${DO_RESTART}" -eq 1 ]; then
    echo ">>> 预先停止在运行的语音容器与 em-voiced ..."
    "${ADB_CMD[@]}" shell "systemctl stop em-voiced 2>/dev/null || true; if command -v emdoor-voice-containers >/dev/null 2>&1; then emdoor-voice-containers down; fi"
fi

# 1. ASR 模型 (/model/asr/)
if [ "${DO_ASR}" -eq 1 ]; then
    echo ">>> 推送 ASR 模型 (Qwen3-ASR-0.6B, ~1.56 GB) -> /model/asr/"
    "${ADB_CMD[@]}" shell "mkdir -p /model/asr"
    push_file "${ASR_ENC}" "/model/asr/asr_encoder_offline_fp16.rknn"
    push_file "${ASR_LLM}" "/model/asr/asr_thinker_w8a8.rkllm"
    push_file "${ASR_EMB}" "/model/asr/embed_tokens.fp16.bin"
    push_file "${ASR_MEL}" "/model/asr/mel_128_filters.txt"
    push_file "${ASR_VOC}" "/model/asr/vocab.json"
fi

# 2. TTS 模型 (/model/tts_rknn2/)
if [ "${DO_TTS}" -eq 1 ]; then
    echo ">>> 推送 MeloTTS 模型 (~112 MB) -> /model/tts_rknn2/"
    "${ADB_CMD[@]}" shell "mkdir -p /model/tts_rknn2/melo"
    push_file "${MELO_DEC}" "/model/tts_rknn2/melotts_decoder_fp16.rknn"
    push_file "${MELO_DIR}/encoder.onnx" "/model/tts_rknn2/melo/encoder.onnx"
    push_file "${MELO_DIR}/lexicon.txt"  "/model/tts_rknn2/melo/lexicon.txt"
    push_file "${MELO_DIR}/tokens.txt"   "/model/tts_rknn2/melo/tokens.txt"
    push_file "${MELO_DIR}/g.bin"        "/model/tts_rknn2/melo/g.bin"

    if [ "${DO_MATCHA}" -eq 1 ] && [ -f "${MATCHA_VOC}" ]; then
        echo ">>> 推送 Matcha-TTS 模型 (~102 MB) -> /model/tts_rknn2/"
        "${ADB_CMD[@]}" shell "mkdir -p /model/tts_rknn2/matcha"
        push_file "${MATCHA_VOC}" "/model/tts_rknn2/vocos_16khz_t256_fp16.rknn"
        push_file "${MATCHA_DIR}/model-steps-3.onnx" "/model/tts_rknn2/matcha/model-steps-3.onnx"
        push_file "${MATCHA_DIR}/lexicon.txt"        "/model/tts_rknn2/matcha/lexicon.txt"
        push_file "${MATCHA_DIR}/tokens.txt"         "/model/tts_rknn2/matcha/tokens.txt"
    fi

    if [ "${DO_KOKORO}" -eq 1 ] && [ -f "${KOKORO_DEC}" ]; then
        echo ">>> 推送 Kokoro-82M v1.1-zh 模型 (~292 MB) -> /model/tts_rknn2/"
        "${ADB_CMD[@]}" shell "mkdir -p /model/tts_rknn2/kokoro"
        push_file "${KOKORO_DEC}" "/model/tts_rknn2/kokoro_decoder_t50_fp16.rknn"
        if [ "${MODE}" = "sdk" ]; then
            push_file "${TTS_ONNX}/kokoro_encoder.onnx" "/model/tts_rknn2/kokoro/kokoro_encoder.onnx"
            push_file "${TTS_ONNX}/kokoro_har_gen.onnx" "/model/tts_rknn2/kokoro/kokoro_har_gen.onnx"
            push_file "${TTS_ONNX}/istft_cos_w.bin"     "/model/tts_rknn2/kokoro/istft_cos_w.bin"
            push_file "${TTS_ONNX}/istft_sin_w.bin"     "/model/tts_rknn2/kokoro/istft_sin_w.bin"
        else
            push_file "${KOKORO_DIR}/kokoro_encoder.onnx" "/model/tts_rknn2/kokoro/kokoro_encoder.onnx"
            push_file "${KOKORO_DIR}/kokoro_har_gen.onnx" "/model/tts_rknn2/kokoro/kokoro_har_gen.onnx"
            push_file "${KOKORO_DIR}/istft_cos_w.bin"     "/model/tts_rknn2/kokoro/istft_cos_w.bin"
            push_file "${KOKORO_DIR}/istft_sin_w.bin"     "/model/tts_rknn2/kokoro/istft_sin_w.bin"
        fi
        push_file "${KOKORO_DIR}/voices.bin"        "/model/tts_rknn2/kokoro/voices.bin"
        push_file "${KOKORO_DIR}/lexicon-zh.txt"    "/model/tts_rknn2/kokoro/lexicon-zh.txt"
        push_file "${KOKORO_DIR}/lexicon-us-en.txt" "/model/tts_rknn2/kokoro/lexicon-us-en.txt"
        push_file "${KOKORO_DIR}/tokens.txt"        "/model/tts_rknn2/kokoro/tokens.txt"
    fi
fi

# 3. KWS 唤醒词模型与运行库（可选，存在即推送）
if [ "${DO_KWS}" -eq 1 ] && [ -d "${KWS_DIR}" ]; then
    echo ">>> 推送 sherpa-onnx KWS 模型 (你好奥拉, ~4.6 MB) -> /model/kws/"
    "${ADB_CMD[@]}" shell "mkdir -p /model/kws"
    push_file "${KWS_DIR}/encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx" "/model/kws/encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx"
    if [ -f "${KWS_DIR}/encoder-epoch-12-avg-2-chunk-16-left-64.onnx" ]; then
        push_file "${KWS_DIR}/encoder-epoch-12-avg-2-chunk-16-left-64.onnx" "/model/kws/encoder-epoch-12-avg-2-chunk-16-left-64.onnx"
    fi
    push_file "${KWS_DIR}/decoder-epoch-12-avg-2-chunk-16-left-64.onnx"      "/model/kws/decoder-epoch-12-avg-2-chunk-16-left-64.onnx"
    push_file "${KWS_DIR}/joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx"  "/model/kws/joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx"
    push_file "${KWS_DIR}/tokens.txt"                                        "/model/kws/tokens.txt"
    if [ "${MODE}" = "sdk" ] && [ -f "${SCRIPT_DIR}/keywords.txt" ]; then
        push_file "${SCRIPT_DIR}/keywords.txt"                               "/model/kws/keywords.txt"
    else
        push_file "${KWS_DIR}/keywords.txt"                                  "/model/kws/keywords.txt"
    fi
    if [ -f "${KWS_DIR}/commands.txt" ]; then
        push_file "${KWS_DIR}/commands.txt"                                  "/model/kws/commands.txt"
    elif [ -f "${SCRIPT_DIR}/kws/commands.txt" ]; then
        push_file "${SCRIPT_DIR}/kws/commands.txt"                           "/model/kws/commands.txt"
    fi
    "${ADB_CMD[@]}" shell "chmod 644 /model/kws/*.onnx /model/kws/*.txt"
    if [ -d "${KWS_LIB_DIR}" ]; then
        echo ">>> 推送 sherpa-onnx 运行库 (~41 MB) -> /model/kws/lib/ (OTA 安全)"
        "${ADB_CMD[@]}" shell "mkdir -p /model/kws/lib"
        push_file "${KWS_LIB_DIR}/libonnxruntime.so"        "/model/kws/lib/libonnxruntime.so"
        push_file "${KWS_LIB_DIR}/libsherpa-onnx-c-api.so"  "/model/kws/lib/libsherpa-onnx-c-api.so"
        "${ADB_CMD[@]}" shell "chmod 755 /model/kws/lib/*.so"
    fi
fi

# 同步磁盘并核验
"${ADB_CMD[@]}" shell "sync && df -h /model"

if [ "${DO_RESTART}" -eq 1 ]; then
    echo ">>> 重启语音容器与 em-voiced ..."
    "${ADB_CMD[@]}" shell "set -e; if command -v emdoor-voice-containers >/dev/null 2>&1; then emdoor-voice-containers up; fi; if systemctl cat em-voiced.service >/dev/null 2>&1; then systemctl restart em-voiced; sleep 6; em-voicectl caps; fi"
fi

echo ">>> 完成！"
