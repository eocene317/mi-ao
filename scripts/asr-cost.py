#!/usr/bin/env python3
"""统计米遥录音总时长，并按阿里云百炼 qwen3-asr-flash 单价估算费用。

用法：
  python3 scripts/asr-cost.py               # 全部录音
  python3 scripts/asr-cost.py 2026-12-03    # 只看某天之后
"""
import os
import sys
import glob
import wave
from datetime import datetime, timezone

PRICE_PER_SECOND = 0.00022  # 元/秒，华北2（北京）
RECORDINGS = os.path.expanduser("~/Library/Application Support/mi-ao/recordings")


def wav_seconds(path: str) -> float:
    try:
        with wave.open(path, "rb") as w:
            return w.getnframes() / float(w.getframerate() or 16000)
    except Exception:
        return 0.0


def main() -> None:
    since = None
    if len(sys.argv) > 1:
        since = datetime.strptime(sys.argv[1], "%Y-%m-%d").replace(tzinfo=timezone.utc)

    total = 0.0
    count = 0
    files = sorted(glob.glob(os.path.join(RECORDINGS, "voice-*.wav")))
    for path in files:
        if since and datetime.fromtimestamp(os.path.getmtime(path), timezone.utc) < since:
            continue
        total += wav_seconds(path)
        count += 1

    cost = total * PRICE_PER_SECOND
    print(f"录音段数：{count}")
    print(f"总时长：{total:.1f} 秒（{total/60:.1f} 分钟）")
    print(f"估算费用：¥{cost:.3f}（按 ¥{PRICE_PER_SECOND}/秒）")
    if count:
        print(f"平均每段：{total/count:.1f} 秒，¥{cost/count:.4f}")


if __name__ == "__main__":
    main()