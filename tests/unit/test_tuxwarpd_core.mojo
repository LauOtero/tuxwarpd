"""Pruebas unitarias del núcleo, hardware, plataforma y daemon de tuxwarpd."""

from std.collections import Array
from std.ffi import c_int, external_call
from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from tuxwarpd.core.protocol_select import (
    demux_ethertype,
    protocol_default,
    protocol_from_string,
    protocol_name,
)
from tuxwarpd.core.resilience import Snapshot, snapshot_header_bytes
from tuxwarpd.core.types import (
    Platform,
    ProtocolKind,
    ProtocolSpec,
    TopologyMode,
)
from tuxwarpd.daemon.config import parse_config
from tuxwarpd.daemon.heartbeat import HeartbeatMonitor
from tuxwarpd.daemon.signals import SIGTERM, StopWatcher
from tuxwarpd.daemon.shm_region import ShmRegion
from tuxwarpd.hardware.power import max_safe_rt_threads
from tux_framework.ipc.corert import (
    CORERT_COREFLAG_ISOLATABLE,
    CORERT_COREFLAG_SMT,
    CORERT_MSG_BYTES,
    CORERT_PROTO_VERSION,
    CORERT_SOCKET_PATH_PRIMARY,
    CorertCmd,
    corert_msg_decode,
    corert_msg_encode,
    corert_msg_init,
    corert_parse_core_topology,
)
from tux_framework.rt.corert import CorertSession
from tuxwarpd.transport.transport import LoadBalanceAlgo
from tuxwarpd.daemon.topology import (
    plan_nic_cpu,
    plan_unified_cpu,
    resolve_protocol,
)
from tuxwarpd.hardware.hwaccel import (
    HwCaps,
    classify_board,
    crc32_ieee,
    crc32_ieee_plan,
    crc32c,
    crc32c_plan,
    crc32c_two_segments,
    detect_sbc,
    fec_decode,
    fec_encode,
    fec_mode_dims,
    fec_overhead_percent,
    gf8_inv,
    gf8_mul,
    hardware_crc_plan,
)


def test_protocol_selection_and_demux() raises:
    assert_equal(demux_ethertype(UInt16(0x88A4)), ProtocolKind.ethercat)
    assert_equal(demux_ethertype(UInt16(0x88B5)), ProtocolKind.ethertux)
    assert_equal(demux_ethertype(UInt16(0x0800)), ProtocolKind.ethertux)
    assert_equal(protocol_default(), ProtocolKind.ethercat)
    assert_equal(
        protocol_from_string(String("EtherTux")), ProtocolSpec.ethertux
    )
    assert_equal(
        protocol_from_string(String("ETHERCAT")), ProtocolSpec.ethercat
    )
    assert_equal(protocol_from_string(String("hybrid")), ProtocolSpec.hybrid)
    assert_equal(protocol_name(ProtocolKind.ethertux), String("ethertux"))
    assert_equal(protocol_name(ProtocolKind.ethercat), String("ethercat"))


def test_crc_and_fec_reuse_tux_framework() raises:
    var msg = String("123456789")
    var bytes = msg.as_bytes()
    var buf = Array[UInt8, 9](fill=UInt8(0))
    for i in range(9):
        buf[i] = UInt8(bytes[i])
    assert_equal(crc32_ieee(buf.unsafe_ptr(), 9), UInt32(0xCBF43926))
    assert_equal(crc32c(buf.unsafe_ptr(), 9), UInt32(0xE3069283))
    var plan = hardware_crc_plan()
    assert_equal(
        crc32_ieee_plan(plan, buf.unsafe_ptr(), 9), UInt32(0xCBF43926)
    )
    assert_equal(
        crc32c_plan(plan, buf.unsafe_ptr(), 9), UInt32(0xE3069283)
    )
    assert_equal(
        crc32c_two_segments(
            buf.unsafe_ptr(),
            4,
            buf.unsafe_ptr().as_imm().unsafe_offset(4),
            5,
        ),
        crc32c(buf.unsafe_ptr(), 9),
    )
    assert_equal(gf8_mul(UInt8(0x53), gf8_inv(UInt8(0x53))), UInt8(1))
    assert_equal(fec_mode_dims(0), (0, 0))
    assert_equal(fec_mode_dims(1), (8, 10))
    assert_equal(fec_mode_dims(2), (8, 16))
    assert_equal(fec_overhead_percent(1), 25)
    assert_equal(fec_overhead_percent(2), 100)
    # Roundtrip RS(8,10) con dos bloques borrados.
    var data = Array[UInt8, 32](fill=UInt8(0))
    var parity = Array[UInt8, 16](fill=UInt8(0))
    for i in range(32):
        data[i] = UInt8((i * 11 + 3) & 0xFF)
    assert_true(fec_encode(8, 10, data.unsafe_ptr(), parity.unsafe_ptr(), 4))
    var blocks = Array[UInt8, 40](fill=UInt8(0))
    for i in range(32):
        blocks[i] = data[i]
    for i in range(8):
        blocks[32 + i] = parity[i]
    var present = Array[UInt8, 10](fill=UInt8(1))
    present[1] = UInt8(0)
    present[7] = UInt8(0)
    for i in range(4):
        blocks[4 + i] = UInt8(0)
        blocks[28 + i] = UInt8(0)
    assert_true(fec_decode(8, 10, blocks.unsafe_ptr(), present.unsafe_ptr(), 4))
    for i in range(32):
        assert_equal(blocks[i], data[i])


def test_board_classification_and_hwaccel() raises:
    assert_equal(
        classify_board(String("raspberrypi,5-model-b"), String("")),
        Platform.rpi5,
    )
    assert_equal(
        classify_board(String("raspberrypi,4-model-b"), String("")),
        Platform.rpi4,
    )
    assert_equal(
        classify_board(String("rockchip,rk3588"), String("")),
        Platform.rock5b,
    )
    var caps = HwCaps.probe()
    assert_true(caps.bits >= UInt64(0))
    _ = detect_sbc()


def test_config_parse_and_topology_plan() raises:
    var text = (
        "CPU_TOPOLOGY=unified\n"
        "CLIENT_HB_TIMEOUT_US=1500\n"
        "LOAD_BALANCE_ALGO=round_robin\n"
        "ENABLE_LOAD_BALANCING=no\n"
        "MAX_ADAPTERS=4\n"
        "HEALTH_CHECK_INTERVAL_MS=250\n"
        "AUTO_ISOLATED_CORES=yes\n"
        "ISOLATED_CORE=3\n"
        "ISOLATED_CORE_ALL_THREADS=no\n"
        "[nic:eth0]\n"
        "PROTOCOL=ethertux\n"
        "CYCLE_US=500\n"
        "SO_TXTIME=1\n"
        "SAFE_STATE_ON_LOSS=true\n"
        "[nic:eth1]\n"
        "PROTOCOL=ethercat\n"
        "CYCLE_US=1000\n"
    )
    var cfg = parse_config(text)
    assert_equal(len(cfg.nics), 2)
    assert_equal(cfg.nics[0].ifname, String("eth0"))
    assert_equal(cfg.nics[0].protocol, ProtocolSpec.ethertux)
    assert_equal(cfg.nics[0].cycle_us, UInt32(500))
    assert_true(cfg.nics[0].so_txtime)
    assert_equal(cfg.nics[1].protocol, ProtocolSpec.ethercat)
    assert_equal(cfg.client_hb_timeout_us, UInt32(1500))
    assert_equal(cfg.load_balance_algo, LoadBalanceAlgo.round_robin)
    assert_false(cfg.enable_load_balancing)
    assert_equal(cfg.max_adapters, UInt32(4))
    assert_equal(cfg.health_check_interval_ms, UInt32(250))
    assert_equal(cfg.isolated_core, 3)
    assert_false(cfg.isolated_use_all_threads)
    var defaults = parse_config(String(""))
    assert_equal(defaults.isolated_core, -1)
    assert_true(defaults.isolated_use_all_threads)
    var auto_core = parse_config(
        String("ISOLATED_CORE=auto\nISOLATED_CORE_ALL_THREADS=yes\n")
    )
    assert_equal(auto_core.isolated_core, -1)
    assert_true(auto_core.isolated_use_all_threads)
    assert_equal(
        resolve_protocol(ProtocolSpec.auto, ProtocolSpec.ethercat),
        ProtocolKind.ethercat,
    )
    assert_equal(
        resolve_protocol(ProtocolSpec.ethertux, ProtocolSpec.ethercat),
        ProtocolKind.ethertux,
    )
    assert_equal(plan_unified_cpu(6, 7), 6)
    # En modo unificado la CPU es la misma para ambos protocolos.
    assert_equal(
        plan_nic_cpu(
            cfg.topo_mode, ProtocolKind.ethertux, False, 6, 7
        ),
        6,
    )
    # En modo aislado por protocolo se usa el fallback de cada uno.
    assert_equal(
        plan_nic_cpu(
            TopologyMode.isolated_per_protocol,
            ProtocolKind.ethertux,
            False,
            6,
            7,
        ),
        7,
    )
    assert_equal(
        plan_nic_cpu(
            TopologyMode.isolated_per_protocol,
            ProtocolKind.ethercat,
            False,
            6,
            7,
        ),
        6,
    )


def test_snapshot_and_heartbeat() raises:
    var region = Array[UInt64, 75](fill=UInt64(0))
    var snap = Snapshot.create(
        region.unsafe_ptr().unsafe_bitcast[UInt8](), 256
    )
    assert_equal(snapshot_header_bytes(), 16)
    assert_equal(snap.capacity(), 256)
    var payload = Array[UInt8, 32](fill=UInt8(0))
    for i in range(32):
        payload[i] = UInt8((i * 13 + 5) & 0xFF)
    snap.write(payload.unsafe_ptr(), 32)
    assert_equal(region[0], UInt64(2))  # secuencia publicada
    var out = Array[UInt8, 32](fill=UInt8(0))
    var n = snap.read(out.unsafe_ptr(), 32)
    assert_equal(n, 32)
    for i in range(32):
        assert_equal(out[i], payload[i])
    var hb = HeartbeatMonitor.create(UInt32(2000))
    assert_true(not hb.expired(UInt64(1_000_000), UInt64(999_000_000)))
    assert_true(hb.check(UInt64(10_000_000), UInt64(1_000_000)))
    assert_equal(hb.expired_count, UInt64(1))
    hb.record_safe_state()
    assert_equal(hb.safe_state_count, UInt64(1))
    var shm = ShmRegion.create()
    assert_true(shm.ok())
    assert_true(shm.size > 0)
    shm.close()
    assert_false(shm.ok())


def test_corert_session_degrades_without_broker() raises:
    var session = CorertSession()
    assert_false(session.attempted())
    assert_false(session.active())
    assert_equal(session.session(), UInt32(0))
    # Broker inexistente: intenta conectar y degrada sin lanzar.
    session.acquire(
        String("/tmp/tuxcorertd-inexistente.sock"),
        -1,
        True,
        True,
        String("tuxwarpd"),
    )
    assert_true(session.attempted())
    assert_false(session.active())
    assert_equal(session.primary_cpu, -1)
    session.close()
    # Sin aislamiento automático ni core explícito: ni siquiera intenta.
    var disabled = CorertSession()
    disabled.acquire(String(""), -1, True, False)
    assert_false(disabled.attempted())
    assert_false(disabled.active())
    disabled.close()


def test_corert_v04_protocol_and_smt_topology() raises:
    assert_equal(CORERT_PROTO_VERSION, UInt16(0x0004))
    assert_equal(CORERT_MSG_BYTES, 704)
    assert_equal(CORERT_SOCKET_PATH_PRIMARY, String("/run/tuxcorertd.sock"))
    assert_equal(CorertCmd.os_capabilities.code(), UInt16(9))
    assert_equal(CorertCmd.available_commands.code(), UInt16(10))
    assert_equal(CorertCmd.ethertux_profile.code(), UInt16(11))
    assert_equal(CorertCmd.ethercat_profile.code(), UInt16(12))
    assert_equal(CorertCmd.tuxrt_profile.code(), UInt16(13))
    assert_equal(CorertCmd.bench.code(), UInt16(14))
    # Roundtrip del POD de 704 bytes con los campos nuevos de v0.4.
    var req = corert_msg_init(CorertCmd.query)
    req.seq = UInt32(7)
    req.os_id = UInt32(1)
    req.os_version_major = UInt32(6)
    req.os_version_minor = UInt32(8)
    req.supported_features = UInt32(0x0F)
    req.compatibility_level = UInt32(3)
    req.limitations = UInt32(2)
    var buf = Array[UInt8, CORERT_MSG_BYTES](fill=UInt8(0))
    assert_equal(corert_msg_encode(req, buf.unsafe_ptr()), 704)
    var dec = corert_msg_decode(buf.unsafe_ptr().as_imm(), 704)
    assert_equal(dec.cmd, UInt16(7))
    assert_equal(dec.seq, UInt32(7))
    assert_equal(dec.os_id, UInt32(1))
    assert_equal(dec.os_version_major, UInt32(6))
    assert_equal(dec.os_version_minor, UInt32(8))
    assert_equal(dec.supported_features, UInt32(0x0F))
    assert_equal(dec.compatibility_level, UInt32(3))
    assert_equal(dec.limitations, UInt32(2))
    var truncated = False
    try:
        _ = corert_msg_decode(buf.unsafe_ptr().as_imm(), 680)
    except:
        truncated = True
    assert_true(truncated)
    # COREINFO con dos hermanos SMT: cpus[2]=nº hermanos, cpus[3..]=índices.
    var info = corert_msg_init(CorertCmd.coreinfo)
    info.cmd = UInt16(131)
    info.cpus[0] = UInt32(14)
    info.cpus[1] = UInt32(1000)
    info.cpus[2] = UInt32(2)
    info.cpus[3] = UInt32(14)
    info.cpus[4] = UInt32(15)
    info.n_cpus = UInt32(5)
    info.state = UInt32(1)
    info.flags = UInt32(0x6)
    info.session = UInt32(9)
    var topo = corert_parse_core_topology(info)
    assert_equal(topo.cpu, UInt32(14))
    assert_equal(topo.uid, UInt32(1000))
    assert_equal(topo.n_siblings, UInt32(2))
    assert_equal(topo.siblings[0], UInt32(14))
    assert_equal(topo.siblings[1], UInt32(15))
    assert_equal(topo.session, UInt32(9))
    assert_true((topo.flags & CORERT_COREFLAG_SMT) != UInt32(0))
    assert_true((topo.flags & CORERT_COREFLAG_ISOLATABLE) != UInt32(0))


def test_stop_watcher_and_power_policy() raises:
    assert_equal(max_safe_rt_threads(1, 0), 1)
    assert_equal(max_safe_rt_threads(8, 0), 6)
    assert_equal(max_safe_rt_threads(8, 2), 2)
    var watcher = StopWatcher.create()
    comptime if CompilationTarget.is_linux():
        assert_true(watcher.active)
        assert_false(watcher.pending())
        var pid = external_call["getpid", c_int]()
        _ = external_call["kill", c_int](pid, c_int(SIGTERM))
        assert_true(watcher.pending())
        assert_equal(watcher.last_signal(), SIGTERM)
    comptime if CompilationTarget.is_macos():
        assert_true(watcher.active)
        assert_false(watcher.pending())
    watcher.close()
    assert_false(watcher.active)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
