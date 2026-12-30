"""Sondas de kernel y capacidades de tiempo real (`tuxwarpd.core`)."""

from tux_framework.rt.policy import KERNEL_PREFERRED_MAJOR, detect_kernel_rt
from tux_framework.rt.sched import online_cpus
from tux_framework.sys.fs import path_exists
from tux_framework.sys.power import KERNEL_MIN_MAJOR, kernel_probe


@fieldwise_init
struct KernelFeatures(Copyable, Movable):
    """Capacidades del kernel relevantes para el plano de tiempo real."""

    var major: Int
    var minor: Int
    var patch: Int
    var linux: Bool
    var preempt_rt: Bool
    var isolcpus: Bool
    var nohz_full: Bool
    var rcu_nocbs: Bool
    var eevdf: Bool
    var sched_ext: Bool
    var sched_ext_enabled: Bool
    var io_uring: Bool
    var af_xdp: Bool
    var sched_deadline: Bool
    var memfd_secret: Bool
    var support_level: UInt8
    var isolated_cpu_count: Int
    var num_cpus: Int

    @staticmethod
    def probe() -> KernelFeatures:
        """Sondea versión/capacidades combinando `sys/power` y `rt/policy`."""
        var kp = kernel_probe()
        var rt = detect_kernel_rt()
        var num_cpus = rt.num_cpus
        if num_cpus <= 0:
            num_cpus = online_cpus()
        var linux = kp.linux
        var major = kp.major
        var minor = kp.minor
        var patch = kp.patch

        var eevdf = linux and (
            major > 6 or (major == 6 and minor >= 6)
        )
        var sched_ext = linux and (
            major > 6 or (major == 6 and minor >= 12)
        )
        var io_uring = linux and (
            major > 5 or (major == 5 and minor >= 1)
        )
        var af_xdp = linux and (
            major > 4 or (major == 4 and minor >= 18)
        )
        var sched_deadline = linux
        var memfd_secret = linux and (
            major > 5 or (major == 5 and minor >= 14)
        )
        var sched_ext_enabled = sched_ext and (
            path_exists("/sys/kernel/sched_ext")
            or path_exists("/sys/kernel/debug/sched_ext")
        )

        var level: UInt8 = 0
        if linux:
            if major >= KERNEL_PREFERRED_MAJOR:
                level = UInt8(3)
            elif rt.preempt_rt:
                level = UInt8(2)
            elif major >= KERNEL_MIN_MAJOR:
                level = UInt8(1)

        return KernelFeatures(
            major=major,
            minor=minor,
            patch=patch,
            linux=linux,
            preempt_rt=rt.preempt_rt,
            isolcpus=rt.isolcpus,
            nohz_full=rt.nohz_full,
            rcu_nocbs=rt.rcu_nocbs,
            eevdf=eevdf,
            sched_ext=sched_ext,
            sched_ext_enabled=sched_ext_enabled,
            io_uring=io_uring,
            af_xdp=af_xdp,
            sched_deadline=sched_deadline,
            memfd_secret=memfd_secret,
            support_level=level,
            isolated_cpu_count=rt.isolated_cpu_count(),
            num_cpus=num_cpus,
        )

    def is_supported(self) -> Bool:
        """True si el kernel tiene al menos soporte básico de tiempo real."""
        return self.support_level >= UInt8(1)

    def supports_hard_rt(self) -> Bool:
        """True si el kernel/tabla habilitan tiempo real duro."""
        return self.preempt_rt and self.support_level >= UInt8(2)

    def summary(self) -> String:
        """Resumen legible en español de las capacidades detectadas."""
        return (
            "kernel {}.{}.{} linux={} preempt_rt={} support={}"
            " isolated={} cpus={} eevdf={} sched_ext={} io_uring={} af_xdp={}"
        ).format(
            self.major,
            self.minor,
            self.patch,
            self.linux,
            self.preempt_rt,
            self.support_level,
            self.isolated_cpu_count,
            self.num_cpus,
            self.eevdf,
            self.sched_ext,
            self.io_uring,
            self.af_xdp,
        )
