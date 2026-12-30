"""Imprime la capacidad SIMD del objetivo de compilación (admite --target-cpu)."""
from std.sys import (
    CompilationTarget,
    simd_width_of,
    simd_bit_width,
    num_physical_cores,
    num_performance_cores,
    num_logical_cores,
    has_accelerator,
)


def main():
    comptime T = CompilationTarget
    print("os:", "linux" if T.is_linux() else ("macos" if T.is_macos() else "otro"))
    print("arch x86/arm/riscv:", T.is_x86(), T.is_arm(), T.is_riscv())
    print("simd_bits:", simd_bit_width())
    print("lanes u8:", simd_width_of[DType.uint8]())
    print("lanes f32:", simd_width_of[DType.float32]())
    print("lanes f64:", simd_width_of[DType.float64]())
    comptime if T.is_x86():
        print("sse4:", T.has_sse4(), "avx2:", T.has_avx2(), "fma:", T.has_fma())
        print("avx512f:", T.has_avx512f(), "vnni:", T.has_vnni(), "amx:", T.has_intel_amx())
    elif T.is_arm():
        print("neon:", T.has_neon())
        print("dotprod:", T.has_neon_int8_dotprod(), "i8mm:", T.has_neon_int8_matmul())
        print("apple_silicon:", T.is_apple_silicon(), "neoverse_n1:", T.is_neoverse_n1())
    print("cores fisicos/perf/logicos:", num_physical_cores(), num_performance_cores(), num_logical_cores())
    print("acelerador:", has_accelerator())
