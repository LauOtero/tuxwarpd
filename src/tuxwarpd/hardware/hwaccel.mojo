"""HAL de aceleración de tuxwarpd sobre las capacidades nativas de tux_framework.

Sustituye las implementaciones C de CRC-32/IEEE, CRC-32C, GF(2⁸) y
Reed-Solomon por el catálogo y los motores canónicos de tux-framework
(`tux_framework.crc`, `integrity.fec`) y expone detección de capacidades y
plataforma SBC.
"""

from std.memory import ImmPointer, MutPointer
from std.sys.info import CompilationTarget

from contracts.capabilities import CapabilitySet
from contracts.errors import HalError
from integrity.fec.gf256 import gf8_inv as _gf8_inv
from integrity.fec.gf256 import gf8_mul as _gf8_mul
from integrity.fec.reed_solomon import (
    FEC_MODE_LIGHT,
    FEC_MODE_OFF,
    FEC_MODE_ROBUST,
    fec_overhead_percent as _fec_overhead_percent,
    rs_decode,
    rs_encode,
    rs_mode_dims,
)
from tux_framework.crc.catalog import CrcAlgorithm, crc_compute_alg, crc_params
from tux_framework.crc.engine import crc32_combine
from tux_framework.crc.hw import CrcPlan, crc_compute_alg_plan
from tux_framework.crypto.engine import crypto_self_test
from tux_framework.sys.fs import read_text_or_empty
from tux_framework.sys.hwcaps import detect_cpu_caps
from tuxwarpd.core.types import Platform


@fieldwise_init
struct HwCaps(Copyable, Movable, ImplicitlyCopyable):
    """Capacidades de aceleración relevantes para los protocolos."""

    var crc32c_hw: Bool
    var pclmul: Bool
    var aes_hw: Bool
    var sha_hw: Bool
    var fec_simd: Bool
    var io_uring: Bool
    var hybrid_cores: Bool
    var bits: UInt64

    @staticmethod
    def probe() -> HwCaps:
        """Sondea capacidades con `tux_framework.sys.hwcaps` (sin FFI propio)."""
        var caps = detect_cpu_caps()
        var pclmul = (
            caps.has(CapabilitySet.PCLMUL) or caps.has(CapabilitySet.PMULL)
        )
        var fec_simd = (
            caps.has(CapabilitySet.AVX2)
            or caps.has(CapabilitySet.NEON)
            or caps.has(CapabilitySet.RVV)
        )
        return HwCaps(
            crc32c_hw=caps.has(CapabilitySet.CRC32_HW),
            pclmul=pclmul,
            aes_hw=caps.has(CapabilitySet.AES_HW),
            sha_hw=caps.has(CapabilitySet.SHA_HW),
            fec_simd=fec_simd,
            io_uring=caps.has(CapabilitySet.IO_URING),
            hybrid_cores=caps.has(CapabilitySet.HYBRID_CORES),
            bits=caps.bits,
        )


def crc32_ieee(data: ImmPointer[UInt8, _], n: Int) -> UInt32:
    """CRC-32/ISO-HDLC (`"123456789"` -> `0xCBF43926`) sobre tux_framework."""
    return UInt32(
        crc_compute_alg(CrcAlgorithm.crc_32_iso_hdlc, data, n)
    )


def crc32c(data: ImmPointer[UInt8, _], n: Int) -> UInt32:
    """CRC-32C/Castagnoli (`"123456789"` -> `0xE3069283`) sobre tux_framework."""
    return UInt32(crc_compute_alg(CrcAlgorithm.crc_32_iscsi, data, n))


def hardware_crc_plan() -> CrcPlan:
    """Plan CRC congelado según las capacidades reales de la CPU."""
    return CrcPlan.from_caps(detect_cpu_caps())


def crc32_ieee_plan(
    plan: CrcPlan, data: ImmPointer[UInt8, _], n: Int
) -> UInt32:
    """CRC-32/ISO-HDLC con plan congelado (HW/CLMUL/slicing8)."""
    return UInt32(
        crc_compute_alg_plan(plan, CrcAlgorithm.crc_32_iso_hdlc, data, n)
    )


def crc32c_plan(
    plan: CrcPlan, data: ImmPointer[UInt8, _], n: Int
) -> UInt32:
    """CRC-32C/Castagnoli con plan congelado (instrucción CRC32 si existe)."""
    return UInt32(
        crc_compute_alg_plan(plan, CrcAlgorithm.crc_32_iscsi, data, n)
    )


def crc32c_two_segments(
    head: ImmPointer[UInt8, _],
    head_len: Int,
    payload: ImmPointer[UInt8, _],
    payload_len: Int,
) -> UInt32:
    """CRC-32C de dos segmentos combinados en GF(2) sin reprocesar `head`."""
    var hc = UInt32(
        crc_compute_alg(CrcAlgorithm.crc_32_iscsi, head, head_len)
    )
    if payload_len <= 0:
        return hc
    var pc = UInt32(
        crc_compute_alg(CrcAlgorithm.crc_32_iscsi, payload, payload_len)
    )
    return UInt32(
        crc32_combine(
            crc_params(CrcAlgorithm.crc_32_iscsi), hc, pc, payload_len
        )
    )


def gf8_mul(a: UInt8, b: UInt8) -> UInt8:
    """Multiplicación en GF(2⁸) con polinomio 0x11D (tux-framework)."""
    return _gf8_mul(a, b)


def gf8_inv(a: UInt8) -> UInt8:
    """Inversa multiplicativa en GF(2⁸) con polinomio 0x11D (tux-framework)."""
    return _gf8_inv(a)


def fec_mode_dims(mode: Int) -> Tuple[Int, Int]:
    """Dimensiones `(k, n)` de un modo FEC; `(0, 0)` si OFF."""
    return rs_mode_dims(mode)


def fec_overhead_percent(mode: Int) -> Int:
    """Sobrecarga porcentual de paridad para un modo FEC."""
    var dims = rs_mode_dims(mode)
    if dims[0] == 0:
        return 0
    return _fec_overhead_percent(dims[0], dims[1])


def fec_encode(
    k: Int,
    n: Int,
    data: ImmPointer[UInt8, _],
    parity: MutPointer[UInt8, _],
    block_len: Int,
) -> Bool:
    """Codifica RS(k,n) sistemático Cauchy; True si los argumentos son válidos."""
    return rs_encode(k, n, data, parity, block_len) == 0


def fec_decode(
    k: Int,
    n: Int,
    blocks: MutPointer[UInt8, _],
    present: ImmPointer[UInt8, _],
    block_len: Int,
) -> Bool:
    """Recupera borrados RS(k,n); True si la reconstrucción es válida."""
    return rs_decode(k, n, blocks, present, block_len) == 0


def crypto_self_test_post() raises HalError -> Bool:
    """Autoprueba criptográfica de arranque (AES/GHASH/SHA de tux-framework)."""
    return crypto_self_test()


def _contains(haystack: String, needle: String) -> Bool:
    var hb = haystack.as_bytes()
    var nb = needle.as_bytes()
    if len(nb) == 0:
        return True
    if len(nb) > len(hb):
        return False
    for i in range(len(hb) - len(nb) + 1):
        var found = True
        for j in range(len(nb)):
            if hb[i + j] != nb[j]:
                found = False
                break
        if found:
            return True
    return False


def classify_board(compatible: String, cpuinfo: String) -> Platform:
    """Clasifica la SBC a partir de Device Tree `/compatible` y `/proc/cpuinfo`."""
    if (
        _contains(compatible, "raspberrypi,5")
        or _contains(cpuinfo, "Raspberry Pi 5")
        or _contains(cpuinfo, "BCM2712")
    ):
        return Platform.rpi5
    if (
        _contains(compatible, "raspberrypi,4")
        or _contains(cpuinfo, "Raspberry Pi 4")
        or _contains(cpuinfo, "BCM2711")
    ):
        return Platform.rpi4
    if (
        _contains(compatible, "rockchip,rk3588")
        or _contains(cpuinfo, "RK3588")
        or _contains(cpuinfo, "rk3588")
    ):
        return Platform.rock5b
    if (
        _contains(compatible, "allwinner,sun50i-h616")
        or _contains(cpuinfo, "sun50i")
        or _contains(cpuinfo, "H616")
    ):
        return Platform.orange_pi5
    if (
        _contains(compatible, "nvidia,p3450")
        or _contains(cpuinfo, "NVIDIA Tegra")
        or _contains(cpuinfo, "tegra")
    ):
        if _contains(compatible, "nvidia,p3701") or _contains(cpuinfo, "Orin"):
            return Platform.jetson_orin
        return Platform.jetson_nano
    if _contains(compatible, "amlogic,sm1") or _contains(cpuinfo, "amlogic"):
        return Platform.generic
    comptime if CompilationTarget.is_x86():
        return Platform.x86_64_rt
    return Platform.generic


def detect_sbc() -> Platform:
    """Sondea la plataforma actual (Device Tree + `/proc/cpuinfo`)."""
    var compatible = read_text_or_empty("/proc/device-tree/compatible")
    var cpuinfo = read_text_or_empty("/proc/cpuinfo")
    return classify_board(compatible, cpuinfo)
