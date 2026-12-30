"""Kernels SIMD de referencia para Mojo 1.3 (cada uno con su oráculo escalar)."""
from std.algorithm import vectorize
from std.sys import simd_width_of
from std.sys.intrinsics import masked_load, masked_store
from std.math import iota

comptime F32 = DType.float32
comptime W = simd_width_of[F32]()
comptime WB = simd_width_of[DType.uint8]()


def saxpy(a: Float32, x: Span[Float32, _], y: MutSpan[Float32, _]):
    """y = a*x + y. `x` e `y` no deben solaparse."""
    debug_assert(len(x) == len(y), "longitudes distintas")
    var px = x.unsafe_ptr()
    var py = y.unsafe_ptr()

    def body[width: Int](i: Int) {imm a, imm px, imm py}:
        var vx = px.unsafe_load[width=width](i)
        var vy = py.unsafe_load[width=width](i)
        py.unsafe_store(i, vx.fma(SIMD[F32, width](a), vy))

    vectorize[W, unroll_factor=4](len(x), body)


def dot(x: Span[Float32, _], y: Span[Float32, _]) -> Float32:
    """4 acumuladores independientes: rompe la dependencia del FMA."""
    debug_assert(len(x) == len(y), "longitudes distintas")
    var px = x.unsafe_ptr()
    var py = y.unsafe_ptr()
    var n = len(x)
    var a0 = SIMD[F32, W](0)
    var a1 = SIMD[F32, W](0)
    var a2 = SIMD[F32, W](0)
    var a3 = SIMD[F32, W](0)
    var i = 0
    while i + 4 * W <= n:
        a0 = px.unsafe_load[width=W](i).fma(py.unsafe_load[width=W](i), a0)
        a1 = px.unsafe_load[width=W](i + W).fma(py.unsafe_load[width=W](i + W), a1)
        a2 = px.unsafe_load[width=W](i + 2 * W).fma(py.unsafe_load[width=W](i + 2 * W), a2)
        a3 = px.unsafe_load[width=W](i + 3 * W).fma(py.unsafe_load[width=W](i + 3 * W), a3)
        i += 4 * W
    while i + W <= n:
        a0 = px.unsafe_load[width=W](i).fma(py.unsafe_load[width=W](i), a0)
        i += W
    var total = ((a0 + a1) + (a2 + a3)).reduce_add()
    while i < n:
        total += px.unsafe_load(i) * py.unsafe_load(i)
        i += 1
    return total


def count_byte(data: Span[UInt8, _], needle: UInt8) -> Int:
    var p = data.unsafe_ptr()
    var n = len(data)
    var total = 0
    var i = 0
    while i + WB <= n:
        var hits = p.unsafe_load[width=WB](i).eq(SIMD[DType.uint8, WB](needle))
        total += hits.reduce_bit_count()
        i += WB
    while i < n:
        total += Int(p.unsafe_load(i) == needle)
        i += 1
    return total


def scale_masked(k: Float32, data: MutSpan[Float32, _]):
    """Cola predicada con masked_load/store, sin bucle escalar."""
    var p = data.unsafe_ptr()

    def body[width: Int](i: Int, evl: Int) {imm k, imm p}:
        if evl == width:
            p.unsafe_store(i, p.unsafe_load[width=width](i) * k)
        else:
            var mask = iota[DType.int32, width]().lt(Int32(evl))
            var ptr = p.unsafe_offset(i)
            var v = masked_load[width](ptr, mask, SIMD[F32, width](0))
            masked_store[width](v * k, ptr, mask)

    vectorize[W](len(data), body)
