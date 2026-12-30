"""Pruebas unitarias de los protocolos EtherTux y EtherCAT de tuxwarpd."""

from std.collections import Array
from std.testing import TestSuite, assert_equal, assert_true

from tuxwarpd.protocols.ethertux.aalid import (
    EtAalid,
    default_aalid_config,
    id_from_mac,
    mac_for_id,
)
from tuxwarpd.protocols.ethertux.esm import (
    EtEsm,
    allows_traffic,
    can_transition,
)
from tuxwarpd.hardware.hwaccel import hardware_crc_plan
from tuxwarpd.protocols.ethertux.frame import (
    is_ethtype_ethertux,
    pdu_build,
    pdu_build_plan,
    pdu_parse,
    pdu_parse_plan,
    write_eth_header,
)
from tuxwarpd.protocols.ethertux.frm import (
    EtFrm,
    alternate_flow,
    should_duplicate,
)
from tuxwarpd.protocols.ethertux.master import EtMaster
from tuxwarpd.protocols.ethertux.mbx import (
    EtMailbox,
    MbxAckResult,
    build_data,
    parse_data,
)
from tuxwarpd.protocols.ethertux.qos import Qos, QosAdmission
from tuxwarpd.protocols.ethertux.sched import EtScheduler
from tuxwarpd.protocols.ethertux.slave import EtSlave
from tuxwarpd.protocols.ethertux.sync import (
    build_report,
    EtSync,
    parse_report,
)
from tuxwarpd.protocols.ethertux.topology import (
    EtTopology,
    build_reply,
    parse_reply,
)
from tuxwarpd.protocols.ethertux.types import (
    EtPriority,
    EtState,
    EtSyncStatus,
    EtType,
    empty_et_header,
    et_priority_from_code,
)
from tuxwarpd.protocols.ethercat.dc import (
    cycle_register_ns,
    start_register_raw,
    start_register_time,
    sync_activation,
    sync_enabled_mask,
)
from tuxwarpd.protocols.ethercat.ec_master import EcMaster
from tuxwarpd.protocols.ethercat.frame import (
    datagram_build,
    datagram_parse,
    frame_header,
    frame_header_length,
    frame_header_type,
)
from tuxwarpd.protocols.ethercat.mailbox import (
    build_sdo_read_request,
    build_sdo_write_expedited,
    parse_sdo_response,
)
from tuxwarpd.protocols.ethercat.master import EcMasterCore
from tuxwarpd.protocols.ethercat.types import (
    EcCmd,
    empty_slave,
)


def test_ethertux_frame_roundtrip_and_crc() raises:
    var h = empty_et_header()
    h.type = EtType.data.code()
    h.priority = EtPriority.p2.code()
    h.state = EtState.op.code()
    h.flow_id = UInt8(1)
    h.flow_count = UInt8(1)
    var payload = Array[UInt8, 5](fill=UInt8(0))
    for i in range(5):
        payload[i] = UInt8(0x10 + i)
    var frame = Array[UInt8, 64](fill=UInt8(0))
    var n = pdu_build(
        frame.unsafe_ptr(), 64, h, payload.unsafe_ptr(), 5
    )
    assert_equal(n, 31)
    var parsed = pdu_parse(frame.unsafe_ptr().as_imm(), n)
    assert_equal(parsed.header.type, EtType.data.code())
    assert_equal(parsed.header.flow_id, UInt8(1))
    assert_equal(parsed.payload_offset, 26)
    assert_equal(parsed.payload_len, 5)
    # KAT CRC-32C/Castagnoli de la PDU (cabecera CRC a cero || payload).
    assert_equal(parsed.header.crc32, UInt32(0x6390C0C5))
    # La ruta con plan hardware (instrucción CRC32) coincide bit a bit.
    var plan = hardware_crc_plan()
    var hw_frame = Array[UInt8, 64](fill=UInt8(0))
    var nh = pdu_build_plan(
        hw_frame.unsafe_ptr(), 64, h, payload.unsafe_ptr(), 5, plan
    )
    assert_equal(nh, 31)
    var hw_parsed = pdu_parse_plan(hw_frame.unsafe_ptr().as_imm(), nh, plan)
    assert_equal(hw_parsed.header.crc32, UInt32(0x6390C0C5))
    for i in range(n):
        assert_equal(hw_frame[i], frame[i])
    # Corrupción de la carga útil: el CRC inválido debe lanzar.
    frame[26] = frame[26] ^ UInt8(0xFF)
    var failed = False
    try:
        _ = pdu_parse(frame.unsafe_ptr().as_imm(), n)
    except:
        failed = True
    assert_true(failed)
    # Cabecera Ethernet EtherTux.
    var dst = Array[UInt8, 6](fill=UInt8(0xFF))
    var src = Array[UInt8, 6](fill=UInt8(0x02))
    var eth = Array[UInt8, 64](fill=UInt8(0))
    var hlen = write_eth_header(
        eth.unsafe_ptr(), dst.unsafe_ptr(), src.unsafe_ptr()
    )
    assert_equal(hlen, 14)
    assert_true(is_ethtype_ethertux(eth.unsafe_ptr(), 14))


def test_ethertux_esm_sched_qos_frm() raises:
    assert_true(can_transition(EtState.init, EtState.config))
    assert_true(not can_transition(EtState.op, EtState.init))
    assert_true(allows_traffic(EtState.init, EtType.discovery, EtPriority.p0))
    assert_true(not allows_traffic(EtState.init, EtType.data, EtPriority.p0))
    assert_true(allows_traffic(EtState.op, EtType.data, EtPriority.p5))
    var esm = EtEsm.create()
    esm.request(EtState.config)
    esm.request(EtState.safe)
    esm.request(EtState.op)
    assert_equal(esm.current(), EtState.op)
    var bad = False
    try:
        esm.request(EtState.init)
    except:
        bad = True
    assert_true(bad)

    var sched = EtScheduler(UInt64(1_000_000), UInt64(1_000_000_000))
    # Ventana 0 (control) al inicio del ciclo.
    assert_true(sched.can_transmit(UInt8(1), UInt64(0)))
    assert_true(not sched.can_transmit(UInt8(2), UInt64(0)))
    assert_true(sched.can_transmit(UInt8(0), UInt64(0)))
    assert_true(sched.add_slot(UInt8(2), UInt16(1), UInt16(128), UInt32(0)))
    assert_equal(sched.get_slot_count(), 1)
    assert_equal(sched.remove_node(UInt16(1)), 1)

    var qos = Qos.create_default(UInt64(1_000_000_000))
    assert_equal(
        qos.admit(UInt8(2), 100, UInt64(1_000)), QosAdmission.admitted
    )
    var qos_bad = False
    try:
        _ = qos.admit(UInt8(6), 10, UInt64(1_000))
    except:
        qos_bad = True
    assert_true(qos_bad)

    var frm = EtFrm()
    assert_true(frm.note_rx(UInt32(1), UInt32(5), False))
    assert_true(not frm.note_rx(UInt32(1), UInt32(5), False))
    assert_true(frm.note_rx(UInt32(1), UInt32(6), True))
    assert_equal(frm.get_stats().duplicates_rx, UInt64(1))
    assert_equal(frm.get_stats().dropped_dup, UInt64(1))
    assert_equal(alternate_flow(UInt8(1)), UInt8(0x81))
    assert_true(should_duplicate(EtPriority.p0))
    assert_true(not should_duplicate(EtPriority.p3))
    assert_equal(et_priority_from_code(UInt8(4)), EtPriority.p4)


def test_ethertux_topology_sync_mbx_aalid() raises:
    var topo = EtTopology()
    var node = empty_et_header()
    var mac = Array[UInt8, 6](fill=UInt8(0))
    mac[0] = UInt8(0x02)
    mac[5] = UInt8(0x11)
    node.type = EtType.data.code()
    node.state = EtState.op.code()
    node.wkc = UInt16(1)
    assert_true(topo.on_frame(mac, node, UInt64(100)))
    assert_equal(topo.get_count(), 1)
    var reply = Array[UInt8, 8](fill=UInt8(0))
    var at_res = topo.at(0)
    var info2 = at_res[1].copy()
    info2.id = UInt16(7)
    info2.link_mbps = UInt16(1000)
    info2.buffer_bytes = UInt16(512)
    info2.fec_supported = True
    assert_equal(build_reply(info2, reply.unsafe_ptr()), 8)
    var parsed_reply = parse_reply(reply.unsafe_ptr().as_imm(), 8)
    assert_equal(parsed_reply.id, UInt16(7))
    assert_equal(parsed_reply.link_mbps, UInt16(1000))
    assert_true(parsed_reply.fec_supported)

    var sync_mon = EtSync()
    var sbuf = Array[UInt8, 8](fill=UInt8(0))
    assert_equal(build_report(-3000, sbuf.unsafe_ptr()), 8)
    assert_equal(parse_report(sbuf.unsafe_ptr().as_imm(), 8), -3000)
    assert_equal(
        sync_mon.process_report(0, -3000, UInt64(100)),
        EtSyncStatus.out_of_sync,
    )
    assert_equal(
        sync_mon.process_report(1, -500, UInt64(100)),
        EtSyncStatus.ok,
    )
    assert_equal(sync_mon.status_of(1), EtSyncStatus.ok)

    var mbx = EtMailbox()
    assert_true(mbx.begin(UInt8(0), UInt32(1000), False))
    var seg = mbx.next_segment(UInt8(0))
    assert_true(seg[0])
    var seg_info = seg[1]
    assert_equal(seg_info.total_segments, UInt16(2))
    assert_equal(seg_info.length, UInt16(512))
    var mbx_payload = Array[UInt8, 512](fill=UInt8(0x55))
    var mbx_frame = Array[UInt8, 600](fill=UInt8(0))
    var flen = build_data(
        UInt8(0),
        seg_info.seq,
        seg_info.index,
        seg_info.total_segments,
        False,
        mbx_payload.unsafe_ptr(),
        Int(seg_info.length),
        mbx_frame.unsafe_ptr(),
        600,
    )
    assert_equal(flen, 520)
    var mbx_parsed = parse_data(mbx_frame.unsafe_ptr().as_imm(), flen)
    assert_equal(mbx_parsed.channel, UInt8(0))
    assert_equal(mbx_parsed.payload_len, 512)
    assert_equal(
        mbx.on_ack(UInt8(0), seg_info.seq, False, UInt64(1000)),
        MbxAckResult.retry_scheduled,
    )
    assert_true(mbx.retry_due(UInt8(0), UInt64(1000 + 200_000)))

    var aalid = EtAalid()
    aalid.configure(default_aalid_config())
    var local = Array[UInt8, 6](fill=UInt8(0))
    assert_equal(mac_for_id(UInt16(0x0123), local.unsafe_ptr()), 6)
    assert_equal(local[0], UInt8(0x02))
    assert_equal(local[4], UInt8(0x01))
    assert_equal(local[5], UInt8(0x23))
    var id_res = id_from_mac(local.unsafe_ptr().as_imm())
    assert_true(id_res[0])
    assert_equal(id_res[1], UInt16(0x0123))
    var factory = Array[UInt8, 6](fill=UInt8(0))
    factory[0] = UInt8(0x00)
    factory[1] = UInt8(0x1A)
    factory[2] = UInt8(0x2B)
    factory[3] = UInt8(0x3C)
    factory[4] = UInt8(0x4D)
    factory[5] = UInt8(0x5E)
    var adm = aalid.admit(factory.unsafe_ptr(), UInt32(7), UInt64(100))
    assert_equal(adm.result.code(), UInt8(0))
    assert_true(aalid.is_occupied(adm.id))
    var adm_dup = aalid.admit(
        factory.unsafe_ptr(), UInt32(7), UInt64(200)
    )
    assert_equal(adm_dup.result.code(), UInt8(2))
    var adm_clone = aalid.admit(
        factory.unsafe_ptr(), UInt32(8), UInt64(300)
    )
    assert_equal(adm_clone.result.code(), UInt8(3))
    assert_true(aalid.release(factory.unsafe_ptr()))


def test_ethertux_master_and_slave_local() raises:
    var master = EtMaster()
    master.enable_scheduler()
    master.enable_esm()
    master.enable_frm()
    var payload = Array[UInt8, 8](fill=UInt8(0xAB))
    var send_failed = False
    try:
        _ = master.send(
            UInt8(2), EtType.data, UInt8(1), payload.unsafe_ptr(), 8
        )
    except:
        send_failed = True
    assert_true(send_failed)
    var recv_failed = False
    var dst = Array[UInt8, 32](fill=UInt8(0))
    try:
        _ = master.recv(dst.unsafe_ptr(), 32, 0)
    except:
        recv_failed = True
    assert_true(recv_failed)
    master.set_state(EtState.config)
    master.set_state(EtState.safe)
    master.set_state(EtState.op)
    var bad_state = False
    try:
        master.set_state(EtState.init)
    except:
        bad_state = True
    assert_true(bad_state)
    master.set_local_id(UInt16(0x0100))
    assert_equal(master.get_local_id(), UInt16(0x0100))
    var bcast = Array[UInt8, 6](fill=UInt8(0xFF))
    assert_true(master.accepts_destination(bcast.unsafe_ptr()))
    var own = Array[UInt8, 6](fill=UInt8(0))
    _ = mac_for_id(UInt16(0x0100), own.unsafe_ptr())
    assert_true(master.accepts_destination(own.unsafe_ptr()))
    var other = Array[UInt8, 6](fill=UInt8(0))
    _ = mac_for_id(UInt16(0x0101), other.unsafe_ptr())
    assert_true(not master.accepts_destination(other.unsafe_ptr()))
    master.enable_local_ids(default_aalid_config())
    var factory = Array[UInt8, 6](fill=UInt8(0))
    factory[0] = UInt8(0x02)
    factory[5] = UInt8(0x33)
    var adm = master.admit_node(
        factory.unsafe_ptr(), UInt32(1), UInt64(100)
    )
    assert_equal(adm.result.code(), UInt8(0))
    assert_equal(master.heartbeat(UInt64(1000)), UInt32(0))
    assert_equal(master.stats_snapshot().frames_tx, UInt64(0))

    var slave = EtSlave()
    assert_true(not slave.is_open())
    slave.set_local_id(UInt16(0x0042))
    assert_equal(slave.get_local_id(), UInt16(0x0042))
    slave.set_state(EtState.config)
    assert_equal(slave.state(), EtState.config)
    var slave_send_failed = False
    try:
        slave.send(
            UInt8(1), EtType.data, UInt8(1), payload.unsafe_ptr(), 8
        )
    except:
        slave_send_failed = True
    assert_true(slave_send_failed)


def test_ethercat_core_dc_frame_mailbox() raises:
    var core = EcMasterCore()
    var s1 = empty_slave()
    s1.position = UInt16(1)
    s1.station_addr = UInt16(0x1001)
    s1.o_bytes = UInt32(2)
    s1.i_bytes = UInt32(2)
    assert_true(core.upsert_slave(s1))
    assert_true(core.config_map())
    assert_equal(core.iomap_size, UInt32(4))
    assert_equal(core.expected_wkc, UInt16(3))
    var got = core.slave(0)
    assert_true(got[0])
    assert_equal(got[1].o_offset, UInt32(0))
    assert_equal(got[1].i_offset, UInt32(2))
    assert_true(core.process_data_complete(UInt16(3)))
    assert_true(not core.process_data_complete(UInt16(1)))

    assert_equal(cycle_register_ns(UInt64(1_000_000)), UInt64(999_999))
    var start_raw = start_register_raw(1000, UInt64(1_000_000), UInt64(500))
    assert_equal(
        start_register_time(start_raw, UInt64(1_000_000), UInt64(500)),
        1000,
    )
    assert_equal(sync_activation(True, False), UInt8(1))
    assert_equal(sync_activation(True, True), UInt8(3))
    assert_equal(sync_enabled_mask(UInt8(0xFF)), UInt8(3))

    var hdr = Array[UInt8, 2](fill=UInt8(0))
    var raw = frame_header(hdr.unsafe_ptr(), 100)
    assert_equal(frame_header_length(raw), UInt16(100))
    assert_equal(frame_header_type(raw), UInt16(1))
    var data = Array[UInt8, 4](fill=UInt8(0))
    data[0] = UInt8(1)
    data[3] = UInt8(4)
    var dg_buf = Array[UInt8, 64](fill=UInt8(0))
    var dlen = datagram_build(
        dg_buf.unsafe_ptr(),
        64,
        EcCmd.lrw.code(),
        UInt8(0),
        UInt32(0x00012345),
        data.unsafe_ptr(),
        4,
        False,
    )
    assert_equal(dlen, 16)
    var parsed = datagram_parse(dg_buf.unsafe_ptr().as_imm(), dlen, 0)
    assert_equal(parsed[0], 16)
    assert_equal(parsed[1].cmd, EcCmd.lrw.code())
    assert_equal(parsed[1].address, UInt32(0x00012345))
    assert_equal(parsed[1].data_len, UInt16(4))
    assert_equal(parsed[1].data_offset, 10)

    var req = Array[UInt8, 32](fill=UInt8(0))
    assert_equal(
        build_sdo_read_request(req.unsafe_ptr(), UInt16(0x1000), UInt8(0)),
        14,
    )
    assert_equal(req[5], UInt8(0x03))  # CoE
    assert_equal(req[8], UInt8(0x40))  # SDO upload request
    var wdata = Array[UInt8, 4](fill=UInt8(0))
    wdata[0] = UInt8(0x78)
    wdata[1] = UInt8(0x56)
    assert_equal(
        build_sdo_write_expedited(
            req.unsafe_ptr(),
            32,
            UInt16(0x2000),
            UInt8(1),
            wdata.unsafe_ptr(),
            2,
        ),
        18,
    )
    # Respuesta SDO simulada (valor de 4 bytes).
    var resp = Array[UInt8, 18](fill=UInt8(0))
    resp[5] = UInt8(0x03)
    resp[8] = UInt8(0x43)  # upload response | SDORES(0x03)
    resp[10] = UInt8(0x00)
    resp[11] = UInt8(0x10)
    resp[13] = UInt8(0x03)  # SIZE | EXP, N=0 -> 4 bytes
    resp[14] = UInt8(0xDE)
    resp[15] = UInt8(0xAD)
    resp[16] = UInt8(0xBE)
    resp[17] = UInt8(0xEF)
    var sdo = parse_sdo_response(resp.unsafe_ptr().as_imm(), 18)
    assert_true(sdo.valid)
    assert_true(not sdo.aborted)
    assert_equal(sdo.index, UInt16(0x1000))
    assert_equal(sdo.data_len, 4)
    assert_equal(sdo.data_offset, 14)


def test_ethercat_master_lifecycle_guards() raises:
    var ec = EcMaster()
    assert_true(not ec.is_open())
    assert_equal(ec.slave_count(), 0)
    assert_equal(ec.iomap_size(), 0)
    var failed = False
    try:
        _ = ec.scan()
    except:
        failed = True
    assert_true(failed)
    assert_true(not ec.send_processdata())
    var buf = Array[UInt8, 16](fill=UInt8(0))
    assert_equal(ec.recv_raw(buf.unsafe_ptr(), 16, 0), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
