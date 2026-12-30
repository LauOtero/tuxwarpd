"""Benchmark de las rutas críticas de tuxwarpd (sin red ni privilegios).

Mide en nanosegundos por operación (mediana de varias muestras):
  - PDU EtherTux `pdu_build_plan` y `pdu_parse_plan` (CRC-32C con plan HW)
  - Datagrama EtherCAT `datagram_build` + `datagram_parse`
  - CRC-32/IEEE y CRC-32C sobre 1400 B vía `tuxwarpd.hardware.hwaccel`
  - FEC RS(10,8) `fec_encode` (bloques de 256 B) sobre tux-framework
  - Selección multi-NIC adaptativa de `MultiNicRouter` (2 EtherTux + 2 EtherCAT)

Uso: `pixi run bench`.
"""

from std.benchmark import keep
from std.collections import Array, List
from std.time import perf_counter_ns

from tuxwarpd.hardware.hwaccel import (
    HwCaps,
    crc32_ieee,
    crc32_ieee_plan,
    crc32c,
    crc32c_plan,
    detect_sbc,
    fec_encode,
    hardware_crc_plan,
)
from tuxwarpd.protocols.ethercat.frame import (
    datagram_build,
    datagram_parse,
)
from tuxwarpd.protocols.ethercat.types import EcCmd
from tuxwarpd.protocols.ethertux.frame import (
    pdu_build_plan,
    pdu_parse_plan,
)
from tuxwarpd.protocols.ethertux.types import (
    EtPriority,
    EtState,
    EtType,
    empty_et_header,
)
from tuxwarpd.transport.transport import (
    MultiNicRouter,
    TransportType,
    default_multi_nic_config,
)

comptime TRIALS: Int = 7


def _median_ns(samples: List[Int], ops: Int) -> Float64:
    """Mediana de las muestras expresada en ns por operación."""
    var s = List[Int]()
    for i in range(len(samples)):
        s.append(samples[i])
    for i in range(1, len(s)):
        var key = s[i]
        var j = i - 1
        while j >= 0 and s[j] > key:
            s[j + 1] = s[j]
            j -= 1
        s[j + 1] = key
    return Float64(s[len(s) // 2]) / Float64(ops)


def _report(name: String, bytes_per_op: Int, ns_op: Float64):
    """Imprime ns/op y ancho de banda efectivo (MB/s) si hay bytes."""
    if bytes_per_op > 0:
        var mb_s = Float64(bytes_per_op) * Float64(1000) / ns_op
        print("  {}: {} ns/op ({} MB/s)".format(name, ns_op, mb_s))
    else:
        print("  {}: {} ns/op".format(name, ns_op))


def main() raises:
    var caps = HwCaps.probe()
    var crc_plan = hardware_crc_plan()
    print(
        "tuxwarpd bench | plataforma={} crc32c_hw={} pclmul={} "
        "aes_hw={} fec_simd={} hybrid={} crc_path={}".format(
            detect_sbc(),
            caps.crc32c_hw,
            caps.pclmul,
            caps.aes_hw,
            caps.fec_simd,
            caps.hybrid_cores,
            crc_plan.path,
        )
    )

    # --- PDU EtherTux -------------------------------------------------------
    var h = empty_et_header()
    h.type = EtType.data.code()
    h.priority = EtPriority.p2.code()
    h.state = EtState.op.code()
    h.flow_id = UInt8(1)
    h.flow_count = UInt8(1)
    var sizes = Array[Int, 3](fill=0)
    sizes[0] = 64
    sizes[1] = 512
    sizes[2] = 1400
    for size_idx in range(3):
        var size = sizes[size_idx]
        var payload = List[UInt8](length=size, fill=0)
        for i in range(size):
            payload[i] = UInt8((i * 29 + 3) & 0xFF)
        var frame = List[UInt8](length=size + 64, fill=0)
        var ops = 20_000
        if size > 1000:
            ops = 5_000
        var samples_b = List[Int]()
        var samples_p = List[Int]()
        var sink = UInt64(0)
        var built_len = 0
        for _ in range(TRIALS):
            var t0 = Int(perf_counter_ns())
            for _ in range(ops):
                var n = pdu_build_plan(
                    frame.unsafe_ptr(),
                    len(frame),
                    h,
                    payload.unsafe_ptr(),
                    size,
                    crc_plan,
                )
                keep(n)
                built_len = n
                sink ^= UInt64(n)
            var t1 = Int(perf_counter_ns())
            for _ in range(ops):
                var parsed = pdu_parse_plan(
                    frame.unsafe_ptr().as_imm(), built_len, crc_plan
                )
                keep(parsed)
                sink ^= UInt64(parsed.payload_len)
            var t2 = Int(perf_counter_ns())
            samples_b.append(t1 - t0)
            samples_p.append(t2 - t1)
        keep(sink)
        _report(
            "EtherTux pdu_build {} B".format(size),
            26 + size,
            _median_ns(samples_b, ops),
        )
        _report(
            "EtherTux pdu_parse {} B".format(size),
            26 + size,
            _median_ns(samples_p, ops),
        )

    # --- Datagrama EtherCAT -------------------------------------------------
    var ec_sizes = Array[Int, 2](fill=0)
    ec_sizes[0] = 16
    ec_sizes[1] = 1024
    for ec_idx in range(2):
        var size = ec_sizes[ec_idx]
        var data = List[UInt8](length=size, fill=0)
        for i in range(size):
            data[i] = UInt8((i * 17 + 5) & 0xFF)
        var buf = List[UInt8](length=size + 64, fill=0)
        var ops = 50_000
        if size > 100:
            ops = 10_000
        var samples = List[Int]()
        var sink = UInt64(0)
        for _ in range(TRIALS):
            var t0 = Int(perf_counter_ns())
            for _ in range(ops):
                var n = datagram_build(
                    buf.unsafe_ptr(),
                    len(buf),
                    EcCmd.lrw.code(),
                    UInt8(0),
                    UInt32(0),
                    data.unsafe_ptr(),
                    size,
                    False,
                )
                keep(n)
                var parsed = datagram_parse(
                    buf.unsafe_ptr().as_imm(), n, 0
                )
                keep(parsed)
                sink ^= UInt64(parsed[0])
            var t1 = Int(perf_counter_ns())
            samples.append(t1 - t0)
        keep(sink)
        _report(
            "EtherCAT lrw {} B (build+parse)".format(size),
            12 + size,
            _median_ns(samples, ops),
        )

    # --- CRC sobre 1400 B ---------------------------------------------------
    var crc_buf = List[UInt8](length=1400, fill=0)
    for i in range(1400):
        crc_buf[i] = UInt8((i * 13 + 1) & 0xFF)
    var crc_samples_ieee_sw = List[Int]()
    var crc_samples_ieee_plan = List[Int]()
    var crc_samples_c_plan = List[Int]()
    var crc_samples_c_sw = List[Int]()
    var crc_sink = UInt32(0)
    var crc_ops = 20_000
    for _ in range(TRIALS):
        var t0 = Int(perf_counter_ns())
        for _ in range(crc_ops):
            var c = crc32_ieee(crc_buf.unsafe_ptr(), 1400)
            keep(c)
            crc_sink ^= c
        var t1 = Int(perf_counter_ns())
        for _ in range(crc_ops):
            var c = crc32_ieee_plan(
                crc_plan, crc_buf.unsafe_ptr(), 1400
            )
            keep(c)
            crc_sink ^= c
        var t2 = Int(perf_counter_ns())
        for _ in range(crc_ops):
            var c = crc32c(crc_buf.unsafe_ptr(), 1400)
            keep(c)
            crc_sink ^= c
        var t3 = Int(perf_counter_ns())
        for _ in range(crc_ops):
            var c = crc32c_plan(crc_plan, crc_buf.unsafe_ptr(), 1400)
            keep(c)
            crc_sink ^= c
        var t4 = Int(perf_counter_ns())
        crc_samples_ieee_sw.append(t1 - t0)
        crc_samples_ieee_plan.append(t2 - t1)
        crc_samples_c_sw.append(t3 - t2)
        crc_samples_c_plan.append(t4 - t3)
    keep(crc_sink)
    _report(
        "CRC-32/IEEE 1400 B (software slicing8)",
        1400,
        _median_ns(crc_samples_ieee_sw, crc_ops),
    )
    _report(
        "CRC-32/IEEE 1400 B (plan CLMUL/HW)",
        1400,
        _median_ns(crc_samples_ieee_plan, crc_ops),
    )
    _report(
        "CRC-32C 1400 B (software slicing8)",
        1400,
        _median_ns(crc_samples_c_sw, crc_ops),
    )
    _report(
        "CRC-32C 1400 B (plan HW)",
        1400,
        _median_ns(crc_samples_c_plan, crc_ops),
    )

    # --- FEC Reed-Solomon RS(10,8) -----------------------------------------
    var fec_data = List[UInt8](length=8 * 256, fill=0)
    for i in range(8 * 256):
        fec_data[i] = UInt8((i * 7 + 9) & 0xFF)
    var fec_parity = List[UInt8](length=2 * 256, fill=0)
    var fec_samples = List[Int]()
    var fec_ops = 2_000
    var fec_sink = 0
    for _ in range(TRIALS):
        var t0 = Int(perf_counter_ns())
        for _ in range(fec_ops):
            var ok = fec_encode(
                8, 10, fec_data.unsafe_ptr(), fec_parity.unsafe_ptr(), 256
            )
            keep(ok)
            if ok:
                fec_sink += 1
        var t1 = Int(perf_counter_ns())
        fec_samples.append(t1 - t0)
    keep(fec_sink)
    _report(
        "FEC RS(10,8) encode 2 KiB",
        8 * 256,
        _median_ns(fec_samples, fec_ops),
    )

    # --- Selección multi-NIC ------------------------------------------------
    var cfg = default_multi_nic_config()
    var router = MultiNicRouter()
    router.configure(cfg)
    _ = router.add_adapter(0, UInt8(1), UInt64(0), TransportType.ethertux)
    _ = router.add_adapter(1, UInt8(2), UInt64(0), TransportType.ethertux)
    _ = router.add_adapter(2, UInt8(1), UInt64(0), TransportType.ethercat)
    _ = router.add_adapter(3, UInt8(2), UInt64(0), TransportType.ethercat)
    _ = router.note_success(0, UInt64(1000), UInt64(900), UInt64(128))
    _ = router.note_success(1, UInt64(1000), UInt64(2500), UInt64(128))
    _ = router.note_success(2, UInt64(1000), UInt64(1100), UInt64(128))
    _ = router.note_success(3, UInt64(1000), UInt64(2700), UInt64(128))
    var sel_samples = List[Int]()
    var sel_ops = 200_000
    var sel_sink = 0
    for _ in range(TRIALS):
        var t0 = Int(perf_counter_ns())
        for i in range(sel_ops):
            var kind = (
                TransportType.ethertux
                if (i & 1) == 0
                else TransportType.ethercat
            )
            var slot = router.select_any_for(kind)
            keep(slot)
            sel_sink += slot
        var t1 = Int(perf_counter_ns())
        sel_samples.append(t1 - t0)
    keep(sel_sink)
    _report(
        "MultiNicRouter select_any_for (adaptive, 4 NIC)",
        0,
        _median_ns(sel_samples, sel_ops),
    )
