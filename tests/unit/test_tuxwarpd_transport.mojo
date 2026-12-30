"""Pruebas unitarias de transportes, multi-NIC y adaptadores de tuxwarpd."""

from std.collections import Array
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from tuxwarpd.core.clock import timestamp_ns
from tuxwarpd.transport.transport import (
    CB_HALF_OPEN,
    CB_OPEN,
    LoadBalanceAlgo,
    MultiNicConfig,
    MultiNicRouter,
    Transport,
    TransportType,
    deadline_to_timeout_us,
)
from tuxwarpd.transport.transport_ethercat import EtherCatTransport
from tuxwarpd.transport.transport_ethertux import EtherTuxTransport
from tuxwarpd.transport.multi_transport import MultiTransport


def _cfg(algo: LoadBalanceAlgo, failure_threshold: UInt32 = 5) -> MultiNicConfig:
    return MultiNicConfig(
        max_adapters=UInt32(16),
        load_balance_algo=algo,
        enable_load_balancing=True,
        enable_failover=True,
        health_check_interval_ns=UInt64(1_000_000_000),
        health_threshold_error_rate=Float64(0.1),
        failure_threshold=failure_threshold,
        recovery_timeout_ms=UInt32(500),
        priority=UInt8(5),
    )


def transport_kind[T: Transport](mut t: T) raises -> UInt8:
    return t.transport_type().code()


def test_deadline_and_types() raises:
    assert_equal(deadline_to_timeout_us(UInt64(0), 1000), 1000)
    assert_equal(deadline_to_timeout_us(UInt64(1), 1000), 0)
    var now = timestamp_ns()
    var us = deadline_to_timeout_us(
        now + UInt64(5_000_000), 1000
    )
    assert_true(us > 0 and us <= 5000)
    assert_equal(TransportType.ethertux.code(), UInt8(6))
    assert_equal(TransportType.ethercat.code(), UInt8(3))


def test_multi_nic_failover_and_recovery() raises:
    var router = MultiNicRouter()
    assert_true(router.add_adapter(0, UInt8(1), UInt64(100)))
    assert_true(router.add_adapter(1, UInt8(2), UInt64(100)))
    assert_equal(router.select_any(), 0)
    for i in range(5):
        assert_true(router.note_failure(0, UInt64(200 + i)))
    assert_equal(router.health_of(0).cb_state, CB_OPEN)
    assert_true(router.is_failover_ready(1))
    var next = router.trigger_failover(0, UInt64(1000))
    assert_equal(next, 1)
    assert_equal(router.aggregate_stats().failovers, UInt64(1))
    var recovered = router.update_health(UInt64(1_000_000_000))
    assert_true(recovered >= UInt32(1))
    assert_equal(router.health_of(0).cb_state, CB_HALF_OPEN)
    assert_true(router.note_success(1, UInt64(1_000_000_001), UInt64(50)))
    assert_equal(router.health_of(1).packet_sent, UInt64(1))
    assert_true(router.note_dropped(0))
    assert_equal(router.aggregate_stats().total_dropped, UInt64(1))


def test_config_thresholds_applied() raises:
    var router = MultiNicRouter()
    router.configure(
        MultiNicConfig(
            max_adapters=UInt32(16),
            load_balance_algo=LoadBalanceAlgo.qpolicy,
            enable_load_balancing=True,
            enable_failover=True,
            health_check_interval_ns=UInt64(1_000_000_000),
            health_threshold_error_rate=Float64(0.05),
            failure_threshold=UInt32(1),
            recovery_timeout_ms=UInt32(10),
            priority=UInt8(5),
        )
    )
    assert_true(router.add_adapter(0, UInt8(1), UInt64(0)))
    assert_true(router.note_failure(0, UInt64(1)))
    assert_equal(router.health_of(0).cb_state, CB_OPEN)


def test_transport_adapters_guards() raises:
    var et = EtherTuxTransport(String("tux_framework_no_such_if0"))
    assert_equal(transport_kind(et), TransportType.ethertux.code())
    var payload = Array[UInt8, 16](fill=UInt8(0x33))
    var buf = Array[UInt8, 64](fill=UInt8(0))
    var et_open_failed = False
    try:
        et.open()
    except:
        et_open_failed = True
    assert_true(et_open_failed)
    var et_send_failed = False
    try:
        et.send(payload.unsafe_ptr(), 16, UInt64(0))
    except:
        et_send_failed = True
    assert_true(et_send_failed)
    var et_recv_failed = False
    try:
        _ = et.recv(buf.unsafe_ptr(), 64, UInt64(0))
    except:
        et_recv_failed = True
    assert_true(et_recv_failed)
    assert_equal(et.health().packet_sent, UInt64(0))
    et.close()

    var ec = EtherCatTransport(String("tux_framework_no_such_if0"), UInt32(1000))
    assert_equal(transport_kind(ec), TransportType.ethercat.code())
    var ec_open_failed = False
    try:
        ec.open()
    except:
        ec_open_failed = True
    assert_true(ec_open_failed)
    var ec_send_failed = False
    try:
        ec.send(payload.unsafe_ptr(), 16, UInt64(0))
    except:
        ec_send_failed = True
    assert_true(ec_send_failed)
    assert_equal(ec.health().consecutive_failures, UInt32(1))
    assert_equal(ec.health().packet_sent, UInt64(0))
    var ec_recv_failed = False
    try:
        _ = ec.recv(buf.unsafe_ptr(), 64, UInt64(0))
    except:
        ec_recv_failed = True
    assert_true(ec_recv_failed)
    ec.close()


def test_load_balance_algorithms_and_protocols() raises:
    var rr = MultiNicRouter()
    rr.configure(_cfg(LoadBalanceAlgo.round_robin))
    assert_true(rr.add_adapter(0, UInt8(1), UInt64(0), TransportType.ethertux))
    assert_true(rr.add_adapter(1, UInt8(1), UInt64(0), TransportType.ethertux))
    assert_true(rr.add_adapter(2, UInt8(1), UInt64(0), TransportType.ethercat))
    assert_equal(rr.select_any_for(TransportType.ethertux), 0)
    assert_equal(rr.select_any_for(TransportType.ethertux), 1)
    assert_equal(rr.select_any_for(TransportType.ethercat), 2)
    assert_true(rr.set_active(1, False))
    assert_equal(rr.select_any_for(TransportType.ethertux), 0)

    var rb = MultiNicRouter()
    rb.configure(_cfg(LoadBalanceAlgo.rate_based))
    assert_true(rb.add_adapter(0, UInt8(1), UInt64(0)))
    assert_true(rb.add_adapter(1, UInt8(1), UInt64(0)))
    assert_equal(rb.select_any_for(TransportType.ethertux), 0)
    assert_true(rb.note_success(0, UInt64(10), UInt64(5), UInt64(1000)))
    assert_equal(rb.select_any_for(TransportType.ethertux), 1)
    assert_true(rb.note_success(1, UInt64(20), UInt64(5), UInt64(1500)))
    assert_equal(rb.select_any_for(TransportType.ethertux), 0)

    var ll = MultiNicRouter()
    ll.configure(_cfg(LoadBalanceAlgo.least_latency))
    assert_true(ll.add_adapter(0, UInt8(1), UInt64(0)))
    assert_true(ll.add_adapter(1, UInt8(1), UInt64(0)))
    assert_true(ll.note_success(0, UInt64(10), UInt64(500)))
    assert_true(ll.note_success(1, UInt64(10), UInt64(100)))
    assert_equal(ll.select_any_for(TransportType.ethertux), 1)

    var ad = MultiNicRouter()
    ad.configure(_cfg(LoadBalanceAlgo.adaptive, UInt32(10)))
    assert_true(ad.add_adapter(0, UInt8(1), UInt64(0)))
    assert_true(ad.add_adapter(1, UInt8(1), UInt64(0)))
    assert_true(ad.note_failure(0, UInt64(10)))
    assert_true(ad.note_failure(0, UInt64(11)))
    assert_equal(ad.select_any_for(TransportType.ethertux), 1)

    var wo = MultiNicRouter()
    wo.configure(_cfg(LoadBalanceAlgo.weighted))
    assert_true(wo.add_adapter(0, UInt8(1), UInt64(0)))
    assert_true(wo.add_adapter(1, UInt8(1), UInt64(0)))
    assert_true(wo.note_failure(0, UInt64(10)))
    assert_equal(wo.select_any_for(TransportType.ethertux), 1)

    var max1 = MultiNicRouter()
    var c = _cfg(LoadBalanceAlgo.round_robin)
    c.max_adapters = UInt32(1)
    max1.configure(c)
    assert_true(max1.add_adapter(0, UInt8(1), UInt64(0)))
    assert_false(max1.add_adapter(1, UInt8(1), UInt64(0)))
    assert_equal(max1.periodic_health_check(UInt64(1_000_000_000)), UInt32(0))


def test_multi_transport_registers_and_guards() raises:
    var mt = MultiTransport()
    mt.configure(_cfg(LoadBalanceAlgo.round_robin))
    assert_equal(mt.add_ethertux(String("tux_framework_no_such_if0")), 0)
    assert_equal(mt.add_ethertux(String("tux_framework_no_such_if1")), 1)
    assert_equal(
        mt.add_ethercat(String("tux_framework_no_such_if2"), UInt32(1000)), 2
    )
    assert_equal(mt.slot_count, 3)
    assert_equal(mt.kind_of(0), TransportType.ethertux)
    assert_equal(mt.kind_of(2), TransportType.ethercat)
    assert_equal(mt.open_all(), UInt32(0))
    var payload = Array[UInt8, 8](fill=UInt8(0x55))
    var failed = False
    try:
        _ = mt.send(
            TransportType.ethertux, payload.unsafe_ptr(), 8, UInt64(0)
        )
    except:
        failed = True
    assert_true(failed)
    assert_equal(mt.inject_safe_state(), UInt32(0))
    assert_equal(mt.stats().active_adapters, UInt32(0))
    mt.close_all()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
