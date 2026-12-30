"""Verifica contra un oráculo escalar y mide. Ejecutar: mojo run -I . bench_kernels.mojo."""
from std.benchmark import keep, black_box
from std.time import perf_counter_ns
from kernels import dot, saxpy, count_byte, scale_masked, W


def dot_scalar(x: List[Float32], y: List[Float32]) -> Float32:
    var t: Float32 = 0
    for i in range(len(x)):
        t += x[i] * y[i]
    return t


def check(n: Int) raises:
    var x = List[Float32](capacity=n)
    var y = List[Float32](capacity=n)
    var b = List[UInt8](capacity=n)
    for i in range(n):
        x.append(Float32(i % 7))
        y.append(Float32(i % 5))
        b.append(UInt8(i % 11))
    if dot(x, y) != dot_scalar(x, y):
        raise Error("dot falla con n=" + String(n))
    var hits = 0
    for i in range(n):
        hits += Int(b[i] == 3)
    if count_byte(b, 3) != hits:
        raise Error("count_byte falla con n=" + String(n))
    var z = y.copy()
    saxpy(2.0, x, z)
    for i in range(n):
        if z[i] != 2.0 * x[i] + y[i]:
            raise Error("saxpy falla con n=" + String(n))
    scale_masked(3.0, z)
    for i in range(n):
        if z[i] != 3.0 * (2.0 * x[i] + y[i]):
            raise Error("scale_masked falla con n=" + String(n))


def main() raises:
    for n in range(0, 8 * W + 2):
        check(n)
    print("correccion OK")

    var n = 16 * 1024
    var x = List[Float32](length=n, fill=1.5)
    var y = List[Float32](length=n, fill=0.5)
    var reps = 20000
    var best_s = Int.max
    var best_v = Int.max
    for _ in range(7):
        var t0 = Int(perf_counter_ns())
        for _ in range(reps):
            keep(dot_scalar(black_box(x), y))
        var t1 = Int(perf_counter_ns())
        for _ in range(reps):
            keep(dot(black_box(x), y))
        var t2 = Int(perf_counter_ns())
        best_s = min(best_s, t1 - t0)
        best_v = min(best_v, t2 - t1)
    print("dot escalar ns:", best_s // reps, " SIMD ns:", best_v // reps)
    print("aceleracion:", Float64(best_s) / Float64(best_v))
