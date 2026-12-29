# ECS update results

This run used an Intel Core i7-12700KF, opC++ 0.11.0 and the prototype from `7a3cdbd`. I ran the [benchmark](README.md) on Windows with MSVC 19.41 and under WSL with Clang 16.0.6 and GCC 14.1. Each process requested affinity to logical CPU 2 in its own OS. WSL schedules virtual CPUs, so compare implementations within a table. These are single-machine measurements taken under normal workstation load.

Each time below is the **median milliseconds per simulated frame** over eight trials. After two warm-up frames per sample, I timed 64 frames at 65,536 entities and six at 1,048,576. All 1,536 samples passed the scalar-by-scalar comparison. The last column is the median paired generated/chunks time ratio followed by the middle 50% of trial ratios. A ratio of 1.05 means 5% longer than the handwritten pass over the same memory.

The ordinary object vectors hold the same reflected value types that seed the ECS. The mover and particle have 24 and 80 bytes of component values. Their C++ object strides were 24 and 80 bytes with MSVC and 28 and 84 bytes with Linux Clang. The inherited reflection base can add padding. The ECS uses 2,048 mover chunks, 5,638 particle chunks or 4,521 mixed bubble chunks for the large population.

## What stood out

- **Narrow updates on wide particles benefited most.** At 1,048,576 rows, moving only position and velocity took 2.73–3.17 times as long in the object arrays as in the generated systems. One flat array per component was faster still. The handwritten chunk time sat between flat and generated on all three compilers for this workload.
- **The full particle simulation narrowed the gap.** With nearly every field active, the generated fused pass took 9.20 ms on MSVC, compared with 10.24 ms for objects and 8.87 ms for a hand loop over the same chunks. Keeping simulation and shading together was faster in all three large runs.
- **Pass count mattered for bubbles.** At the larger size, combining the seven linked passes into two reduced the generated median by about 10% on MSVC, 22% on Clang and 23% on GCC. The final neighbor pass still needs a complete snapshot. At 65,536 rows MSVC instead took longer with the fused version.
- **Binding overhead alone does not explain the object comparison.** For the two-pass linked workload at the larger size, the paired generated/chunks ratios were 0.998, 0.974 and 1.047. Relative to the fused object loop, the generated code took 13% longer on Windows and 8–11% less time under WSL. Neighbor access and the underlying layout deserve investigation before changing dispatch.
- **The order of cases matters when interpreting differences.** The same object algorithm runs in both particle cases and in each pair of bubble cases. Its timings drifted between cases, particularly for GCC. The per-trial ratios within a case are stronger evidence than small changes between cases.

The next experiment I'd run is varying the 16 KiB chunk budget for the wide movement and linked cases. The flat and chunked hand loops use the same C++ code, so their gap gives a target for layout changes. Another useful comparison would process a chain of independent systems once per chunk while retaining a barrier before neighbor reads.

### MSVC 19.41 (Windows), 1,048,576 entities

| Workload | Objects | Flat | Chunks | Generated | ECS / chunks (paired IQR) |
|---|---:|---:|---:|---:|---:|
| move | 2.5733 | 2.0756 | 1.9325 | 2.0470 | 1.079 (0.981–1.371) |
| wide | 9.2242 | 1.9092 | 2.8425 | 2.9405 | 1.048 (0.960–1.105) |
| sparks | 10.2434 | 9.5068 | 8.8666 | 9.1961 | 1.043 (0.996–1.065) |
| split | 10.1290 | 12.5208 | 10.6188 | 10.7432 | 1.028 (1.021–1.047) |
| bubbles | 12.4336 | 13.1718 | 14.8676 | 15.2779 | 1.003 (0.974–1.032) |
| fused | 12.2683 | 13.2519 | 14.1134 | 14.5567 | 1.039 (1.029–1.049) |
| linked | 27.4700 | 30.8816 | 33.4659 | 33.5250 | 1.002 (0.974–1.014) |
| joined | 26.7991 | 29.1199 | 29.8820 | 30.2046 | 0.998 (0.969–1.058) |

### MSVC 19.41 (Windows), 65,536 entities

| Workload | Objects | Flat | Chunks | Generated | ECS / chunks (paired IQR) |
|---|---:|---:|---:|---:|---:|
| move | 0.0753 | 0.0654 | 0.0686 | 0.0603 | 0.884 (0.842–0.980) |
| wide | 0.1686 | 0.0618 | 0.0678 | 0.0655 | 0.979 (0.874–1.070) |
| sparks | 0.3809 | 0.3226 | 0.3210 | 0.3596 | 1.131 (1.065–1.147) |
| split | 0.3794 | 0.3404 | 0.3471 | 0.3983 | 1.109 (1.102–1.199) |
| bubbles | 0.5512 | 0.5469 | 0.5819 | 0.6258 | 1.047 (1.031–1.071) |
| fused | 0.5375 | 0.7316 | 0.7434 | 0.7624 | 1.028 (0.990–1.052) |
| linked | 0.9411 | 1.0599 | 1.0900 | 1.0805 | 1.002 (0.979–1.017) |
| joined | 0.9578 | 1.1646 | 1.1584 | 1.2158 | 1.048 (1.008–1.070) |

### Clang 16.0.6 (WSL), 1,048,576 entities

| Workload | Objects | Flat | Chunks | Generated | ECS / chunks (paired IQR) |
|---|---:|---:|---:|---:|---:|
| move | 3.5181 | 2.1278 | 2.5314 | 2.6825 | 1.025 (0.987–1.143) |
| wide | 9.8850 | 1.9889 | 3.3852 | 3.6188 | 1.163 (1.041–1.266) |
| sparks | 13.0381 | 10.4187 | 12.6871 | 12.5221 | 1.011 (0.947–1.039) |
| split | 13.3963 | 11.9173 | 15.8900 | 16.2050 | 1.040 (0.982–1.058) |
| bubbles | 9.5038 | 9.0946 | 11.8989 | 13.0025 | 1.099 (1.070–1.129) |
| fused | 9.3834 | 6.7287 | 8.5930 | 8.3727 | 0.977 (0.954–0.992) |
| linked | 27.3975 | 27.4167 | 31.3086 | 33.4459 | 1.061 (1.047–1.073) |
| joined | 28.1950 | 22.8455 | 26.3872 | 25.9262 | 0.974 (0.949–1.020) |

### Clang 16.0.6 (WSL), 65,536 entities

| Workload | Objects | Flat | Chunks | Generated | ECS / chunks (paired IQR) |
|---|---:|---:|---:|---:|---:|
| move | 0.0597 | 0.0743 | 0.0715 | 0.0745 | 1.046 (1.014–1.085) |
| wide | 0.1754 | 0.0718 | 0.0744 | 0.0799 | 1.065 (1.035–1.111) |
| sparks | 0.2934 | 0.2453 | 0.2679 | 0.2712 | 1.023 (0.997–1.038) |
| split | 0.2857 | 0.2537 | 0.2927 | 0.3085 | 1.031 (1.008–1.090) |
| bubbles | 0.2035 | 0.2035 | 0.2273 | 0.2462 | 1.082 (1.072–1.086) |
| fused | 0.1870 | 0.2508 | 0.2716 | 0.2318 | 0.851 (0.828–0.881) |
| linked | 0.5924 | 0.5811 | 0.6043 | 0.6333 | 1.054 (1.019–1.066) |
| joined | 0.5529 | 0.5777 | 0.5987 | 0.5665 | 0.948 (0.920–0.968) |

### GCC 14.1 (WSL), 1,048,576 entities

| Workload | Objects | Flat | Chunks | Generated | ECS / chunks (paired IQR) |
|---|---:|---:|---:|---:|---:|
| move | 4.2434 | 1.8695 | 2.6461 | 2.7163 | 0.994 (0.935–1.185) |
| wide | 8.9187 | 1.5124 | 2.4389 | 2.8099 | 1.172 (1.144–1.258) |
| sparks | 9.8970 | 8.3082 | 9.7961 | 9.7696 | 1.008 (0.983–1.036) |
| split | 12.5527 | 11.2860 | 15.3956 | 16.3031 | 1.067 (1.036–1.087) |
| bubbles | 12.0751 | 11.0988 | 14.1031 | 15.0268 | 1.078 (1.061–1.087) |
| fused | 11.7262 | 10.5563 | 11.8713 | 11.9184 | 0.995 (0.972–1.035) |
| linked | 32.0335 | 32.7232 | 41.0383 | 36.3021 | 0.998 (0.934–1.022) |
| joined | 31.1817 | 24.8118 | 26.6427 | 27.8686 | 1.047 (1.015–1.138) |

### GCC 14.1 (WSL), 65,536 entities

| Workload | Objects | Flat | Chunks | Generated | ECS / chunks (paired IQR) |
|---|---:|---:|---:|---:|---:|
| move | 0.0669 | 0.0388 | 0.0345 | 0.0383 | 1.037 (0.842–1.248) |
| wide | 0.1577 | 0.0290 | 0.0449 | 0.0467 | 1.062 (1.019–1.100) |
| sparks | 0.4253 | 0.3122 | 0.3475 | 0.3372 | 0.980 (0.948–0.999) |
| split | 0.3823 | 0.3325 | 0.3403 | 0.3453 | 1.001 (0.979–1.038) |
| bubbles | 0.4376 | 0.3948 | 0.4177 | 0.4307 | 1.023 (1.020–1.045) |
| fused | 0.4532 | 0.4958 | 0.5199 | 0.5096 | 0.983 (0.961–0.996) |
| linked | 0.8014 | 0.7520 | 0.7913 | 0.7977 | 0.994 (0.969–1.043) |
| joined | 0.7968 | 0.7740 | 0.8239 | 0.8156 | 1.010 (0.980–1.019) |
