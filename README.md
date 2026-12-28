# Emdoor RK3576 语音模型独立分发包

适用平台：Rockchip **RK3576**（ZENKI Home / AIP05 / R7608，Yocto 5.0.14 + Qt 6.8.3 + Docker 24.0.7）

本目录为可独立拷贝分发的语音模型与推送脚本包（除本说明外共 **32 个文件，约 `2.1 GB`**），用于部署到板端**非 A/B 的 `/model/` 分区**（包括 OTA 安全的 `/model/kws/lib/` 运行库目录），系统升级与双槽回滚不会覆盖该分区。

> **架构约定**：无论 SKU 是否预装 RK1828 算力卡，**ASR、TTS 与 KWS 均在 RK3576 本机运行**；Pro SKU 的 RK1828 仅用于本地 LLM。

---

## 1. 目录结构与板端映射

```text
models/
├── push.sh                # Linux / macOS 一键推送脚本（0755）
├── push.bat               # Windows 一键推送脚本（CRLF，0644）
├── asr/                   # Qwen3-ASR-0.6B（1.6G -> /model/asr/）
│   ├── asr_encoder_offline_fp16.rknn   (372M)
│   ├── asr_thinker_w8a8.rkllm          (895M)
│   ├── embed_tokens.fp16.bin           (297M)
│   ├── mel_128_filters.txt             (654K)
│   └── vocab.json                      (2.7M)
├── tts_rknn2/             # 三套 RKNN2/ORT TTS 模型（502M -> /model/tts_rknn2/）
│   ├── melotts_decoder_fp16.rknn       (75M)   # 默认：MeloTTS-ZH+EN（44.1 kHz）
│   ├── melo/                           # encoder.onnx, lexicon.txt, tokens.txt, g.bin
│   ├── vocos_16khz_t256_fp16.rknn      (27M)   # Matcha-TTS+Vocos（16 kHz）
│   ├── matcha/                         # model-steps-3.onnx, lexicon.txt, tokens.txt
│   ├── kokoro_decoder_t50_fp16.rknn    (125M)  # Kokoro-82M v1.1-zh（24 kHz，103 音色）
│   └── kokoro/                         # kokoro_encoder.onnx, kokoro_har_gen.onnx,
│                                       # istft_{cos,sin}_w.bin, voices.bin, lexicon-*.txt, tokens.txt
├── kws/                   # sherpa-onnx Zipformer KWS（4.6M -> /model/kws/）
│   ├── encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx  (3.9M)
│   ├── decoder-epoch-12-avg-2-chunk-16-left-64.onnx       (660K)
│   ├── joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx   (64K)
│   ├── tokens.txt                                         (1.6K)
│   └── keywords.txt       # 6 条「你好奥拉」声调变体（0644）
└── sherpa-kws/            # sherpa-onnx 运行库（41M -> /model/kws/lib/，OTA 安全）
    ├── libonnxruntime.so               (34M, 0755)
    └── libsherpa-onnx-c-api.so         (7.1M, 0755)
```

| 子目录 / 文件 | 大小 | 板端目标路径 | 权限 | 说明 |
| --- | --- | --- | --- | --- |
| `asr/` | `1.6G` | `/model/asr/` | `0644` | `emdoor-asr-engine:1.0.0` 挂载读取 |
| `tts_rknn2/`（MeloTTS） | `~112M` | `/model/tts_rknn2/`、`melo/` | `0644` | 默认 TTS 引擎，中英混读均衡 |
| `tts_rknn2/`（Matcha-TTS） | `~102M` | `/model/tts_rknn2/`、`matcha/` | `0644` | 合成最快，英文 OOV 能力较弱 |
| `tts_rknn2/`（Kokoro） | `~292M` | `/model/tts_rknn2/`、`kokoro/` | `0644` | 多音色（`103` 个中英文音色） |
| `kws/` | `4.6M` | `/model/kws/` | `0644` | `em-voiced` 离线唤醒「你好奥拉」 |
| `sherpa-kws/` | `41M` | `/model/kws/lib/` | `0755` | `em-voiced` 动态加载，置于 `/model/` 免受 OTA 覆盖 |

---

## 2. 一键推送用法

`push.sh` 与 `push.bat` 检测到同级存在 `asr/`、`tts_rknn2/` 或 `kws/` 时，会自动进入**独立分发包模式**。

### Linux / macOS

```bash
# 默认推送 ASR + 全部 3 套 TTS + KWS 与运行库，并重启容器与 em-voiced
./push.sh
./push.sh -s 10.15.11.147:5556

# 仅推送 ASR + MeloTTS（省空间/更快）
./push.sh -s 10.15.11.147:5556 --melo-only

# 仅推送 ASR 或 TTS，或跳过 KWS / 重启
./push.sh -s 10.15.11.147:5556 --asr-only
./push.sh -s 10.15.11.147:5556 --tts-only
./push.sh -s 10.15.11.147:5556 --no-kws
./push.sh -s 10.15.11.147:5556 --no-restart

# 自定义 adb 路径
ADB=/path/to/adb ./push.sh -s <ADB_SERIAL>
```

### Windows

```bat
:: 默认推送全部模型并重启容器与 em-voiced
push.bat
push.bat 10.15.11.147:5556

:: 常用选项（也支持 -s <serial> / --serial <serial>）
push.bat 10.15.11.147:5556 --melo-only
push.bat 10.15.11.147:5556 --asr-only
push.bat 10.15.11.147:5556 --tts-only
push.bat 10.15.11.147:5556 --no-kws
push.bat 10.15.11.147:5556 --no-restart

:: 自定义 adb 路径（默认查找 PATH 与 C:\platform-tools\adb.exe）
set ADB=D:\platform-tools\adb.exe
push.bat 10.15.11.147:5556
```

### 脚本默认行为（未加 `--no-restart`）

1. 预先执行 `systemctl stop em-voiced` 与 `emdoor-voice-containers down`，避免覆盖运行中映射的模型或 `.so` 文件。
2. 推送选定模型并设置权限（模型与词典 `0644`，`/model/kws/lib/*.so` `0755`）。
3. 执行 `sync && df -h /model`。
4. 若板端存在 `emdoor-voice-containers` 则执行 `emdoor-voice-containers up`；若已安装 `em-voiced.service` 则重启并等待 `6 s` 后输出 `em-voicectl caps`。

> 仅更新单个模型或暂不启动服务时，可追加 `--no-restart`。

---

## 3. 首次启用与验收

### 前置条件

1. **Docker 离线镜像已导入**：固件默认开启 `ZENKI_HOME_VOICE=1`（含离线镜像预置），`docker-preload.service` 会在首启自动导入 `emdoor-asr-engine:1.0.0` 与 `emdoor-tts-engine:1.0.0`（可通过 `docker images` 确认）。
2. **`rkaudio-vqe` 授权就绪**：`/userdata/rkaudio/license.lic`（软链至 `/usr/share/rkaudio/license.lic`）已激活。
3. **LLM Key 已配置**（标准版 DeepSeek 云端 API，写入 `/userdata/aura/voice.json`，权限 `0600`）：
   ```bash
   em-voicectl set-key deepseek <YOUR_DEEPSEEK_API_KEY>
   # 或从 stdin 读取，避免出现在 shell 历史记录中：
   echo -n '<YOUR_DEEPSEEK_API_KEY>' | em-voicectl set-key deepseek --stdin
   ```

### 启用与验收命令

```bash
# 首次启用（推送脚本若未自动 enable）
emdoor-voice-containers up
systemctl enable --now em-voiced

# 1. 核验能力矩阵（期望 rk3576Npu / rkaudioLicenseReady / asrModel* / ttsModel* / kwsReady 均为 true）
em-voicectl caps

# 2. 查看状态与脱敏配置（期望 wakeWord="你好奥拉"、state="idle"、llmConfigured=true）
em-voicectl status

# 3. 端到端语音链路验证（LLM SSE -> TTS 播报）
em-voicectl ask "你好，请用一句话介绍自己。"
```

### 切换 TTS 模型与调整唤醒词

- **切换 TTS 模型**：启动时可通过 `TTS_ENGINE=melo|matcha|kokoro emdoor-voice-containers restart` 指定；运行时可调用：
  ```bash
  curl -sS -X POST http://127.0.0.1:8092/v1/engine/switch \
    -H 'Content-Type: application/json' -d '{"engine":"kokoro"}'
  ```
- **调整唤醒词与灵敏度**：编辑 `kws/keywords.txt`（重推后重启 `em-voiced`），或在板端 `/etc/default/em-voice` 中修改 `EMVOICE_KWS_THRESHOLD`（默认 `0.10`，越低越灵敏、误唤醒率越高）。

---

## 4. 存储与内存提示

- **分区空间（`/model/`）**：全量推送约需 **`2.1 GB`**；使用 `--melo-only` 约需 **`1.7 GB`**（板端默认 `/model/` 分区为 `10 GiB`）。
- **内存占用与 SKU 建议**：
  - **8 GB SKU**：双容器常驻（ASR `~1.43 GiB`、MeloTTS `~207 MiB` / Kokoro `~772 MiB`）叠加 `em-voiced`（含 KWS `~54 MiB`），整机可用内存约 **`5.4 GiB`**。
  - **4 GB SKU**：双容器常驻余量较紧；建议优先仅部署 **MeloTTS**（`TTS_MEM_LIMIT=1280m`），并在叠加其它大型容器时按需加载/卸载 ASR。

更多架构设计、容器加固与构建说明见 [Emdoor_AI语音全链路方案与构建测试说明.md](../docs/Emdoor_AI语音全链路方案与构建测试说明.md)。
