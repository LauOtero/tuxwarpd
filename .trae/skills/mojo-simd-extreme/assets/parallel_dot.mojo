"""Multinúcleo + SIMD. Requiere el paquete `max` (parallelize ya no está en std)."""
from max.algorithm import sync_parallelize
from std.sys import num_performance_cores
from kernels import dot, W

comptime GRAIN = 32768


def parallel_dot(x: Span[Float32, _], y: Span[Float32, _]) -> Float32:
    var n = len(x)
    var workers = min(num_performance_cores(), n // GRAIN)
    if workers <= 1:
        return dot(x, y)
    # Trozo múltiplo de W; el último absorbe el resto.
    var chunk = (n // workers) // W * W
    var partial = List[Float32](length=workers, fill=0)
    var out = partial.unsafe_ptr()

    def task(t: Int) {imm x, imm y, imm n, imm chunk, imm workers, imm out}:
        var lo = t * chunk
        var hi = n if t == workers - 1 else lo + chunk
        out.unsafe_offset(t)[] = dot(x[lo:hi], y[lo:hi])

    sync_parallelize(task, workers)
    var total: Float32 = 0
    for v in partial:
        total += v
    return total


def main():
    var x = List[Float32](length=1 << 20, fill=1.0)
    var y = List[Float32](length=1 << 20, fill=2.0)
    print(parallel_dot(x, y), "esperado", Float32(2 << 20))
