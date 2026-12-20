"""从望灯岬的模拟潮位记录里找出最高水位。"""

import csv
from pathlib import Path


def peak_tide(source: Path) -> tuple[str, float]:
    with source.open(encoding="utf-8", newline="") as stream:
        records = csv.DictReader(stream)
        # CSV 的字段是字符串，比较水位前先转成数字。
        peak = max(records, key=lambda row: float(row["height_m"]))
    return peak["time"], float(peak["height_m"])


if __name__ == "__main__":
    time, height = peak_tide(Path(__file__).with_name("tide.csv"))
    print(f"{time} · 最高水位 {height:.2f} m")
