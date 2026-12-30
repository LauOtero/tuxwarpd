"""Kernel GPU portable (Metal/CUDA/HIP) con `max.gpu`. Requiere el paquete `max`."""
from std.sys import has_accelerator
from max.gpu import global_idx
from max.gpu.host import DeviceContext


def saxpy_kernel(
    n: Int32,  # Int no es DevicePassable en 1.3
    a: Float32,
    x: ImmPointer[Float32, ImmAnyOrigin],
    y: MutPointer[Float32, MutAnyOrigin],
):
    var i = global_idx.x
    if i < Int(n):
        y[unsafe_offset=i] += a * x[unsafe_offset=i]


def main() raises:
    comptime if not has_accelerator():
        print("sin acelerador: usar la ruta CPU SIMD")
    else:
        var n = 1 << 20
        var block = 256
        with DeviceContext() as ctx:
            var x = ctx.enqueue_create_buffer[DType.float32](n)
            var y = ctx.enqueue_create_buffer[DType.float32](n)
            x.enqueue_fill(1.0)
            y.enqueue_fill(2.0)
            ctx.enqueue_function[saxpy_kernel](
                Int32(n),
                Float32(3.0),
                x,
                y,
                grid_dim=(n + block - 1) // block,
                block_dim=block,
            )
            ctx.synchronize()
            with y.map_to_host() as h:
                print(h[0], h[n - 1], "esperado 5.0")
