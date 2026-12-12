#!/usr/bin/env python3
"""probe.sh 결과(CSV)를 요약한다: 실패 요청 수, 가장 긴 연속 실패 구간(=체감 페일오버 시간), 가용성.

사용:
  python3 scripts/summarize_probe.py evidence/measure/failover.csv
  python3 scripts/summarize_probe.py evidence/measure/failover.csv evidence/measure/timeline.csv
"""

from __future__ import annotations

import csv
import sys
from collections import Counter
from datetime import datetime, timezone


def load(path: str) -> list[dict]:
    with open(path, newline="", encoding="utf-8") as f:
        return [r for r in csv.DictReader(f) if r.get("epoch_ms", "").isdigit()]


def fmt(ms: int) -> str:
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc).strftime("%H:%M:%S")


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    rows = load(sys.argv[1])
    if not rows:
        print("데이터가 없다")
        return 1

    ok = [r for r in rows if r["http_code"].startswith("2")]
    bad = [r for r in rows if not r["http_code"].startswith("2")]
    print(f"구간       {fmt(int(rows[0]['epoch_ms']))} ~ {fmt(int(rows[-1]['epoch_ms']))} UTC ({len(rows)} 요청)")
    print(f"성공       {len(ok)}")
    print(f"실패       {len(bad)}  코드별 {dict(Counter(r['http_code'] for r in bad))}")
    print(f"가용성     {len(ok) / len(rows) * 100:.2f}%")
    lat = sorted(float(r["time_total_s"]) for r in ok)
    if lat:
        p95 = lat[min(len(lat) - 1, int(len(lat) * 0.95))]
        print(f"응답시간   p50 {lat[len(lat) // 2] * 1000:.0f}ms  p95 {p95 * 1000:.0f}ms (성공 요청 기준)")

    # 연속 실패 구간
    windows, start, last = [], None, None
    for r in rows:
        t = int(r["epoch_ms"])
        if not r["http_code"].startswith("2"):
            if start is None:
                start = t
            last = t
        elif start is not None:
            windows.append((start, last, t))
            start = None
    if start is not None:
        windows.append((start, last, None))

    if windows:
        print("\n연속 실패 구간")
        longest = 0.0
        for s, e, recovered in windows:
            dur = ((recovered or e) - s) / 1000
            longest = max(longest, dur)
            rec = fmt(recovered) if recovered else "복구 안 됨"
            print(f"  {fmt(s)} ~ {fmt(e)}  → 첫 성공 {rec}  ({dur:.1f}s)")
        print(f"\n가장 긴 중단(첫 실패 → 첫 성공)  {longest:.1f}s")
    else:
        print("\n실패 구간 없음(사용자 입장에서 중단 0초)")

    inst = Counter(r["instance"] for r in ok)
    print(f"\n응답한 인스턴스 {dict(inst)}")

    if len(sys.argv) > 2:
        print("\n타임라인")
        with open(sys.argv[2], newline="", encoding="utf-8") as f:
            for r in csv.DictReader(f):
                print(f"  {r['utc']}  {r['label']:<14} {r.get('note', '')}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
