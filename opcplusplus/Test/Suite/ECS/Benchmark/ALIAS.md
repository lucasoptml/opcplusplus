# Measuring alias optimization in ECS

The [benchmark](alias.cpp) uses the [regression systems](../types.oh) with
mandatory compile-time flow descriptions. The baseline `world.run<S>()`
keeps ordinary C++ alias rules. The opt-in `world.run_disjoint<S>()` hands
one pointer per distinct column to a small inner loop, with scalar parameters
passed by value. A second executable uses the same loop with
`OPCPP_ECS_DISABLE_RESTRICT` defined. Only the compiler-specific pointer
qualifier changes between those two builds.

## Reproduce

From the benchmark directory with the appropriate compiler environment, run
one of the following commands. Choose an available logical CPU or omit
`--cpu 2`. For a quick check, use `--sizes 17 4099 --trials 4 --frames 10`.

```sh
python benchmark.py --opcpp path/to/opcplusplus.exe --mode alias --cxx cl --cpu 2 --sizes 16 128 4099 65536 1048576 --trials 12 --csv msvc.csv
python3 benchmark.py --opcpp path/to/opcplusplus --mode alias --cxx clang++-16 --cpu 2 --sizes 16 128 4099 65536 1048576 --trials 12 --csv clang.csv
python3 benchmark.py --opcpp path/to/opcplusplus --mode alias --cxx g++ --cpu 2 --sizes 16 128 4099 65536 1048576 --trials 12 --csv gcc.csv
```

- **Drift** updates one float from another. Three float columns use named roles.
- **Move** integrates a two-axis position and velocity with no ice column.
- **Frozen** uses the same update with ice present and one in four rows skipped.

Each trial resets the inputs, runs two warm-up steps and times complete world
updates, including query dispatch. The program checks every updated scalar
and its inputs against exact dyadic arithmetic outside the timer. Every step
uses the same 16 KiB chunk budget. The two executables alternate order in
pairs of trials, independently of the alternating order of the two loops
within a process. CSV times are nanoseconds per whole step.

## Results on an i7-12700KF

The run used opC++ 0.11, Windows MSVC 19.41 with `/O2 /fp:precise`, and
WSL Clang 16.0.6 and GCC 14.1 with `-O3 -ffp-contract=off`. Each cell shows
two median paired ratios over twelve trials. Values above one favor the
restricted loop.

1. **Ordinary / disjoint** measures the entire API and loop change.
2. **Control / disjoint** isolates the qualifier in otherwise identical source.

| Compiler | Rows | Drift | Move | Frozen |
|---|---:|---:|---:|---:|
| MSVC | 16 | 1.129 / 1.000 | 0.986 / 1.001 | 0.940 / 1.004 |
| MSVC | 128 | 1.419 / 0.980 | 1.105 / 0.994 | 1.027 / 1.003 |
| MSVC | 4,099 | 1.536 / 0.994 | 1.055 / 0.955 | 1.009 / 0.994 |
| MSVC | 65,536 | 1.394 / 0.989 | 1.079 / 1.027 | 1.032 / 1.016 |
| MSVC | 1,048,576 | 1.298 / 1.015 | 0.909 / 1.117 | 0.905 / 0.996 |
| Clang | 16 | 1.003 / 1.021 | 1.059 / 1.005 | 0.977 / 1.000 |
| Clang | 128 | 0.985 / 0.997 | 1.060 / 1.000 | 1.092 / 1.007 |
| Clang | 4,099 | 0.962 / 0.929 | 1.118 / 1.001 | 1.104 / 0.969 |
| Clang | 65,536 | 0.976 / 0.993 | 1.021 / 0.991 | 1.065 / 0.971 |
| Clang | 1,048,576 | 1.092 / 0.950 | 0.980 / 1.026 | 1.034 / 0.931 |
| GCC | 16 | 1.032 / 1.041 | 1.049 / 1.000 | 1.030 / 1.013 |
| GCC | 128 | 1.007 / 0.996 | 1.025 / 1.013 | 1.053 / 1.010 |
| GCC | 4,099 | 1.009 / 1.268 | 0.989 / 0.988 | 1.011 / 1.005 |
| GCC | 65,536 | 0.978 / 1.033 | 0.999 / 0.992 | 1.007 / 0.992 |
| GCC | 1,048,576 | 1.021 / 0.975 | 1.054 / 0.944 | 1.036 / 0.956 |

MSVC's scalar drift at 4,099 rows took median times of 1,486.5 ns for the
ordinary loop, 848.8 ns for the control and 855.4 ns for the disjoint loop.
The specialized loop accounted for the gain. The qualifier alone had little
effect there. Medians of paired ratios can differ from ratios of medians.

GCC's `-fopt-info-vec-optimized` reported loop versioning for possible aliasing
in the control kernel. Those messages disappeared for the restricted kernel.
Clang's `-Rpass=loop-vectorize` reported four-lane vectorization in both
builds. The qualifier did not produce a consistent timing win. For instance,
the middle half of the paired control/disjoint ratios for Clang's million-row
movement case spanned 0.493 to 1.578. Use the distributions printed by the
runner when evaluating a workload. There is no speed threshold in the tests.

The [caller contract](../../../../Documentation/ECS.md#opt-in-to-disjoint-columns)
is necessary even with flow analysis. Ordinary execution remains the default.
