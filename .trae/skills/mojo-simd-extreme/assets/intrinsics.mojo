"""Intrínsecos por ISA con ruta portable, más prefetch y escritura no temporal."""
from std.sys import CompilationTarget
from std.sys.intrinsics import llvm_intrinsic, prefetch

comptime U8x16 = SIMD[DType.uint8, 16]


def lut16(table: U8x16, idx: U8x16) -> U8x16:
    """Consulta de 16 entradas. Contrato: cada idx en 0..15."""
    comptime if CompilationTarget.is_x86():
        return llvm_intrinsic["llvm.x86.ssse3.pshuf.b.128", U8x16](table, idx)
    elif CompilationTarget.is_arm():
        return llvm_intrinsic["llvm.aarch64.neon.tbl1.v16i8", U8x16](table, idx)
    else:
        var out = U8x16(0)
        for i in range(16):
            out[i] = table[Int(idx[i])]
        return out


def dot_u8_i8(acc: SIMD[DType.int32, 4], u: U8x16, s: SIMD[DType.int8, 16]) -> SIMD[DType.int32, 4]:
    """Acumula 4 productos u8*i8 por carril. AArch64: requiere i8mm (usdot)."""
    comptime if CompilationTarget.is_x86() and CompilationTarget.has_vnni():
        return llvm_intrinsic["llvm.x86.avx512.vpdpbusd.128", SIMD[DType.int32, 4]](
            acc, u.to_bits[DType.uint8](), s
        )
    elif CompilationTarget.has_neon_int8_matmul():
        return llvm_intrinsic["llvm.aarch64.neon.usdot.v4i32.v16i8", SIMD[DType.int32, 4]](acc, u, s)
    else:
        var p = u.cast[DType.int32]() * s.cast[DType.int32]()
        var out = acc
        for i in range(4):
            out[i] += (
                p[4 * i] + p[4 * i + 1] + p[4 * i + 2] + p[4 * i + 3]
            )
        return out


def stream_fill(dst: MutSpan[Float32, _], value: Float32):
    """Escritura no temporal: solo si el búfer supera con creces la LLC."""
    var p = dst.unsafe_ptr()
    var v = SIMD[DType.float32, 16](value)
    var i = 0
    # Cabecera escalar hasta alinear a 64 bytes (NT exige alineación).
    while i < len(dst) and (Int(p) + 4 * i) % 64 != 0:
        p.unsafe_store(i, value)
        i += 1
    while i + 16 <= len(dst):
        p.unsafe_store[alignment=64, non_temporal=True](i, v)
        i += 16
    while i < len(dst):
        p.unsafe_store(i, value)
        i += 1


def sum_prefetch(data: Span[Float32, _], ahead: Int) -> Float32:
    """`ahead` se ajusta midiendo; el prefetch mal puesto empeora."""
    var p = data.unsafe_ptr()
    var acc = SIMD[DType.float32, 16](0)
    var i = 0
    while i + 16 <= len(data):
        if i + ahead < len(data):
            prefetch(p.unsafe_offset(i + ahead))
        acc += p.unsafe_load[width=16](i)
        i += 16
    var t = acc.reduce_add()
    while i < len(data):
        t += p.unsafe_load(i)
        i += 1
    return t


def main() raises:
    var table = U8x16(0)
    var idx = U8x16(0)
    for i in range(16):
        table[i] = UInt8(100 + i)
        idx[i] = UInt8(15 - i)
    var r = lut16(table, idx)
    for i in range(16):
        if r[i] != UInt8(115 - i):
            raise Error("lut16 falla")
    var d = dot_u8_i8(SIMD[DType.int32, 4](1), U8x16(255), SIMD[DType.int8, 16](-128))
    if d != SIMD[DType.int32, 4](1 - 4 * 255 * 128):
        raise Error("dot_u8_i8 falla: " + String(d))
    var buf = List[Float32](length=1003, fill=0)
    stream_fill(Span(buf)[1:], 2.0)
    if buf[0] != 0 or sum_prefetch(buf, 64) != 2004.0:
        raise Error("stream_fill/sum_prefetch falla")
    print("intrinsecos OK")
