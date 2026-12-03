# AGENTS.md — 本 fork 的维护说明

这是 [fanxeon/mi-ao](https://github.com/fanxeon/mi-ao) 的个人 fork（`eocene317/mi-ao`），
在 macOS 上把小米蓝牙遥控器 2 Pro 用作 Codex / T3 Code 的语音输入设备。

**目标链路**：遥控器 BLE 语音 → 米遥 → 云端 ASR（失败回退本地 whisper）→ 粘贴到前台应用。

## 本 fork 相对上游的改动

| 改动 | 文件 |
| --- | --- |
| 默认增益 `20 dB` → `0 dB`（原值会削波） | `Sources/MiAo/Configuration.swift` |
| 静音拦截：去直流后交流 RMS `< 200` 的录音直接丢弃 | `Sources/MiAo/BLEVoiceBridge.swift`、`AudioPipeline.swift` |
| 识别后端 base → small | `Configuration.swift`、`scripts/lib/project.sh`、`Resources/WhisperModel.sha256` |
| 粘贴到前台应用；Codex / T3 Code 自动回车，其他应用只粘贴 | `Sources/MiAo/CodexSubmitter.swift` |
| 中文提示词补术语（会话、终端、T3 Code、遥控器） | `WhisperTranscriber.swift` |
| 可选云端识别后端（阿里云百炼，默认 `fun-asr-flash`） | `Sources/MiAo/CloudASR.swift` |
| 费用估算脚本 | `scripts/asr-cost.py` |

## 配置：`~/Library/Application Support/mi-ao/asr.json`

存在即走云端，删除即回本地。权限 `0600`，Key 不要提交进仓库。

```json
{
  "api": "dashscope-multimodal",
  "baseURL": "https://dashscope.aliyuncs.com/api/v1",
  "apiKey": "sk-...",
  "model": "fun-asr-flash-2026-06-15",
  "context": "T3 Code Codex 米遥 会话 终端 遥控器。",
  "replacements": { "米聊": "米遥", "T 三 Code": "T3 Code" }
}
```

注意：

- `api: "dashscope-multimodal"` 走百炼原生多模态接口（`fun-asr-flash` 系列），
  中英混说明显好于 `qwen3-asr-flash`，价格同为 `¥0.00022/秒`。
- 不写 `api` 时走 OpenAI 兼容的 `/chat/completions`（`qwen3-asr-flash`）：
  那条路径必须显式 `language: zh`，否则"会话"会变"绘画"；system 消息必须是数组
  `[{ "type": "text", "text": "..." }]`，纯字符串返回 400。
- `fun-asr-flash` 的 `context` 用 `input_text` 消息，限 400 字符；`language_hints` 只收 1 个值，通常留空。
- `replacements` 在识别结果上按顺序做字符串替换，适合修固定错词。
- 云端失败（网络 / 额度 / 超时）会自动回退本地 whisper。

## 常见修改

| 需求 | 做法 | 需要重新编译？ |
| --- | --- | --- |
| 修正固定错词 | 改 `asr.json` 的 `replacements` | 否 |
| 换模型 / API Key | 改 `asr.json` | 否 |
| 完全回到本地识别 | 删除 `asr.json` | 否 |
| 调静音阈值 200 | 改 `BLEVoiceBridge.swift` 的 `acRms >= 200` | 是 |
| 调自动回车白名单 | 改 `CodexSubmitter.autoSubmitBundleIdentifiers` | 是 |
| 换本地模型 | 改 `Configuration.swift`、`scripts/lib/project.sh`、`Resources/WhisperModel.sha256` | 是 |

阈值参考：静音约 100–130，正常说话 700–1500，小声约 500+。调低会引入幻觉，调高会漏掉小声。

## 编译与安装

```bash
cd mi-ao
HOMEBREW_NO_AUTO_UPDATE=1 \
HOMEBREW_BOTTLE_DOMAIN=https://mirrors.tuna.tsinghua.edu.cn/homebrew-bottles \
MI_AO_SKIP_SETUP_GUIDE=1 ./scripts/setup.sh
```

- 国内必须用清华镜像，`ghcr.io` 直连只有几十 KB/s。
- 安装到 `~/Applications/米遥.app`。
- **ad-hoc 签名：每次重新编译后，辅助功能授权都会失效**，需要在
  「系统设置 → 隐私与安全性 → 辅助功能」里移除并重新添加 `米遥.app`，否则启动时报
  `实体按键动作需要辅助功能权限`。
- 可用 `tccutil reset Accessibility com.fanx.miao` 清掉失效记录。

验证与启停：

```bash
./scripts/verify-install.sh
./scripts/start.sh     # 后台启动（含按键映射）
./scripts/stop.sh      # 停止并恢复遥控器映射
```

## 费用

`qwen3-asr-flash` 华北·北京 **¥0.00022/秒**。查本机累计用量：

```bash
python3 scripts/asr-cost.py
python3 scripts/asr-cost.py 2026-12-03   # 某天之后
```

## 仓库

- upstream：`fanxeon/mi-ao`
- origin（本 fork）：`eocene317/mi-ao`
- 工作分支：`feat/cloud-asr-frontmost-paste`

同步上游：

```bash
git fetch upstream
git rebase upstream/main
```

## 已知问题

- 遥控器闲置约 2 分钟自动休眠断开，按任意键唤醒后米遥会自动重连。
- 英文词（T3 Code、Codex）识别仍不稳定，优先用 `replacements` 兜底。
- Codex 桌面版在新消息后不会自动滚到底部，用米遥的 HOME 键（Page Down）翻页。