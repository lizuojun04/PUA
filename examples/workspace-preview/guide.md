# 潮汐手记 · 望灯岬

> 海水先漫过最矮的礁石，再一点点向灯塔靠近。

![灯塔和暮色中的海湾](media/cape.png)

## 从日落到入夜

**18:00**　岸边的石阶还露着三层。  
**19:30**　最后一层也沉到了水下，潮位来到 **2.48 米**。  
**21:00**　远处的灯光再次照见石阶，水位已回落 56 厘米。

| 观测项 | 数值 |
| --- | ---: |
| 最高水位 | 2.48 m |
| 最低水位 | 1.84 m |
| 观测次数 | 7 |

## 找出最高点

```python
peak = max(records, key=lambda row: float(row["height_m"]))
print(peak["time"], peak["height_m"])
```

从 [原始表格](data/tide.csv) 到 [完整代码](data/peak.py)，再看 [修改前后](data/peak.diff)。

## 延伸阅读

- [图文网页](index.html)
- [双页观测图册](tide.pdf)
- [矢量灯塔](media/cape.svg)
- [灯塔短片](media/beacon.mp4)

*地点、画面和数据均为预览示例。*
