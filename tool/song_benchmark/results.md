# Měření na telefonech

Benchmark 1.0, ONNX modely `9a1be79`, výchozí CPU. Každá buňka uvádí medián / nejpomalejší čas ze tří průchodů v sekundách. Všechny telefony na stejném syntetickém WAV rozpoznaly postupně 1, 5 a 15 zpěvů.

| Zařízení | Systém | 4 s zvuku | 20 s zvuku | 60 s zvuku |
|---|---|---:|---:|---:|
| iPhone18,3 | iOS 27.2.1 | 0,07 / 0,17 | 0,62 / 0,63 | 2,15 / 2,18 |
| Nothing A065, 1. měření | Android 16 | 0,15 / 0,18 | 1,19 / 1,22 | 3,89 / 3,91 |
| Nothing A065, 2. měření | Android 16 | 0,15 / 0,15 | 1,16 / 1,16 | 3,83 / 3,85 |
| Nothing A065, 3. měření | Android 16 | 0,15 / 0,16 | 1,19 / 1,20 | 3,83 / 3,88 |
| Google Pixel 8 | Android 17 | 0,21 / 0,26 | 1,98 / 2,00 | 6,35 / 6,42 |
| Xiaomi 2201117SY | Android 13 | 0,49 / 0,55 | 2,90 / 3,33 | 9,90 / 11,93 |
| onyx Palma2 | Android 13 | 2,23 / 2,65 | 8,41 / 9,24 | 28,19 / 28,96 |
| Xiaomi M2006C3LVG | Android 10, 32 bitů | 1,97 / 2,19 | 20,73 / 21,22 | 69,20 / 69,31 |

První měření na Nothing A065 podle majitele proběhlo v úsporném režimu. Benchmark 1.0 stav tohoto režimu nezaznamenával.

## Benchmark 1.1 na iPhonu

iPhone18,3, iOS 27.2.1, ONNX modely `9a1be79`. Mediány tří průchodů pro každou délku syntetické nahrávky.

| Délka nahrávky | CPU | CPU + Neural Engine | CPU + GPU |
|---|---:|---:|---:|
| 4 s | 0,08 s | 0,15 s | 0,12 s |
| 20 s | 0,75 s | 0,78 s | 0,80 s |
| 60 s | 2,51 s | 2,32 s | 2,51 s |

CPU rozpoznalo postupně 1, 5 a 15 zpěvů. Oba režimy Core ML se shodly s CPU v označení zpěvů a slabik i v jejich časových hranicích s tolerancí 40 ms.
