import XCTest
@testable import IShellSSH

final class MonitorParseTests: XCTestCase {
    /// What `MonitorCommands.overview` printed on a real Linux machine (hostname shortened).
    private let overviewText = """
@@host
vm
@@os
Ubuntu 24.04.5 LTS
@@kernel
Linux 6.18.44-fc-v3140
@@uptime
3591.29 13825.74
@@load
0.07 0.02 0.02 1/153 14458
@@cpus
4
@@mem
MemTotal:       16473124 kB
MemAvailable:   15949736 kB
SwapTotal:             0 kB
SwapFree:              0 kB
@@cpu1
cpu  43104 0 6728 1382575 1665 0 653 654 0 0
@@net1
Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo: 116939452   14709    0    0    0     0          0         0 116939452   14709    0    0    0     0       0          0
  ifb0:       0       0    0    0    0     0          0         0        0       0    0    0    0     0       0          0
  ifb1:       0       0    0    0    0     0          0         0        0       0    0    0    0     0       0          0
  eth0: 102860941   31659    0    0    0     0          0         0 17085767   26611    0    0    0     0       0          0
@@cpu2
cpu  43104 0 6728 1382975 1665 0 653 654 0 0
@@net2
Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo: 116939452   14709    0    0    0     0          0         0 116939452   14709    0    0    0     0       0          0
  ifb0:       0       0    0    0    0     0          0         0        0       0    0    0    0     0       0          0
  ifb1:       0       0    0    0    0     0          0         0        0       0    0    0    0     0       0          0
  eth0: 102862413   31663    0    0    0     0          0         0 17087808   26615    0    0    0     0       0          0
@@disk
Filesystem              1024-blocks     Used Available Capacity Mounted on
tmpfs                      16473124        0  16473124       0% /dev/shm
/dev/vda                  264212084 19231544  52849044      27% /
/dev/vdc                     347920   316440     24504      93% /opt/claude-code
/dev/vdd                      53252    36040     16128      70% /opt/env-runner
model_tools_unavailable           4        0         4       0% /mnt/sandboxing/model_tools_env/v1/python
tmpfs                       8236560        0   8236560       0% /sys/fs/cgroup
tmpfs                          1024        0      1024       0% /run/sandbox-telemetry
@@last
kebostest pts/0        127.0.0.1        Sun Dec 20 02:06    gone - no logout
tester   pts/0        127.0.0.1        Sun Dec 20 02:06 - 02:06  (00:00)
tester   pts/0        127.0.0.1        Sun Dec 20 02:06 - 02:06  (00:00)
tester   pts/0        127.0.0.1        Sun Dec 20 01:57 - 02:06  (00:08)
tester   pts/0        127.0.0.1        Sun Dec 20 01:57 - 01:57  (00:00)
"""

    func testTheOverviewOfARealMachine() {
        let o = MonitorParse.overview(overviewText)
        XCTAssertEqual(o.host, "vm")
        XCTAssertEqual(o.os, "Ubuntu 24.04.5 LTS")
        XCTAssertEqual(o.kernel, "Linux 6.18.44-fc-v3140")
        XCTAssertEqual(o.uptimeSeconds, 3591.29)
        XCTAssertEqual(o.load, [0.07, 0.02, 0.02])
        XCTAssertEqual(o.cpuCount, 4)
        XCTAssertEqual(o.memoryTotalKB, 16_473_124)
        XCTAssertEqual(o.memoryAvailableKB, 15_949_736)
        XCTAssertEqual(o.memoryUsedKB, 523_388)
        XCTAssertEqual(o.swapTotalKB, 0)
        XCTAssertFalse(o.lastLogins.isEmpty)
        XCTAssertLessThanOrEqual(o.lastLogins.count, 5)
    }

    func testCpuIsTheBusyShareBetweenTwoSamples() {
        // 400 ticks passed on four cores and all 400 were idle.
        XCTAssertEqual(MonitorParse.overview(overviewText).cpuPercent ?? -1, 0, accuracy: 0.001)
        let busy = overviewText
            .replacingOccurrences(of: "cpu  43104 0 6728 1382975 1665 0 653 654 0 0", with: "cpu  43504 0 6728 1382975 1665 0 653 654 0 0")
        // Against the first sample: 800 ticks, 400 of them idle.
        XCTAssertEqual(MonitorParse.overview(busy).cpuPercent ?? -1, 50, accuracy: 0.001)
    }

    func testNetworkRatesLeaveOutLoopback() {
        let o = MonitorParse.overview(overviewText)
        XCTAssertEqual(o.receiveBytesPerSecond, 1472)   // eth0 only
        XCTAssertEqual(o.transmitBytesPerSecond, 2041)
    }

    func testDisksKeepRealOnesAndDfsOwnPercentage() {
        let disks = MonitorParse.overview(overviewText).disks
        XCTAssertNil(disks.first { $0.device == "tmpfs" })
        let root = disks.first { $0.mount == "/" }
        XCTAssertEqual(root?.device, "/dev/vda")
        XCTAssertEqual(root?.percent, 27)          // what df prints, not used / total
        XCTAssertEqual(disks.first { $0.mount == "/opt/claude-code" }?.percent, 93)
    }

    func testARootOnAnOverlayIsKept() {
        let df = """
        Filesystem     1024-blocks     Used Available Capacity Mounted on
        overlay          61202244 12345678  48856566      21% /
        tmpfs               65536        0     65536       0% /dev
        shm                 65536        0     65536       0% /dev/shm
        """
        XCTAssertEqual(MonitorParse.disks(df).map(\.mount), ["/"])
    }

    func testAnOddMachineGivesWhatItHasAndNothingMore() {
        let o = MonitorParse.overview("@@host\nbsd\n@@uptime\n\n@@mem\n")
        XCTAssertEqual(o.host, "bsd")
        XCTAssertNil(o.uptimeSeconds)
        XCTAssertNil(o.memoryPercent)
        XCTAssertTrue(o.disks.isEmpty)
    }

    func testServicesComeFailedFirstThenRunning() throws {
        let text = """
          accounts-daemon.service        loaded    active   running Accounts Service
          cron.service                   loaded    active   running Regular background program processing daemon
          apport.service                 loaded    inactive dead    automatic crash report generation
          nginx.service                  loaded    failed   failed  A high performance web server and a reverse proxy server
          ghost.service                  not-found inactive dead    ghost.service
        """
        let units = try MonitorParse.services(text)
        XCTAssertEqual(units.map(\.name), ["nginx.service", "accounts-daemon.service", "cron.service", "apport.service", "ghost.service"])
        XCTAssertTrue(units[0].isFailed)
        XCTAssertEqual(units[0].description, "A high performance web server and a reverse proxy server")
        XCTAssertEqual(units[1].shortName, "accounts-daemon")
    }

    func testNoSystemdIsSaidNotGuessed() {
        XCTAssertThrowsError(try MonitorParse.services("System has not been booted with systemd as init system (PID 1). Can't operate.\nFailed to connect to bus: Host is down")) {
            XCTAssertEqual($0 as? MonitorError, .unavailable("System has not been booted with systemd as init system (PID 1). Can't operate."))
        }
    }

    func testContainersRunningFirst() throws {
        let text = """
        a1b2c3d4e5f6|web|nginx:1.27|running|Up 3 days|0.0.0.0:80->80/tcp, :::80->80/tcp
        f6e5d4c3b2a1|batch|python:3.12|exited|Exited (0) 2 hours ago|
        """
        let list = try MonitorParse.containers(text)
        XCTAssertEqual(list.map(\.name), ["web", "batch"])
        XCTAssertTrue(list[0].isRunning)
        XCTAssertEqual(list[0].ports, "0.0.0.0:80->80/tcp, :::80->80/tcp")
        XCTAssertEqual(list[1].ports, "")
    }

    func testDockerErrorsAreShownAsTheyAre() {
        for message in ["permission denied while trying to connect to the Docker daemon socket", "sh: 1: docker: not found"] {
            XCTAssertThrowsError(try MonitorParse.containers(message)) { XCTAssertEqual($0 as? MonitorError, .unavailable(message)) }
        }
        XCTAssertEqual(try MonitorParse.containers(""), [])
    }

    func testProcesses() throws {
        let text = """
          378 root      0.8  1.1       58:33 claude
            1 root      0.1  0.0 1-02:03:04 process_api
         4021 www-data 12.5  3.2       00:12 nginx: worker
        """
        let rows = try MonitorParse.processes(text)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[2].command, "nginx: worker")
        XCTAssertEqual(rows[2].cpu, 12.5)
        XCTAssertEqual(rows[1].elapsed, "1-02:03:04")
    }

    func testPortsFromSsAndNetstat() throws {
        let ss = """
        LISTEN 0      4096         0.0.0.0:22         0.0.0.0:*    users:(("sshd",pid=801,fd=3))
        LISTEN 0      511             [::]:80              [::]:*    users:(("nginx",pid=912,fd=6))
        LISTEN 0      511          0.0.0.0:80         0.0.0.0:*    users:(("nginx",pid=912,fd=5))
        LISTEN 0      4096       127.0.0.54:53         0.0.0.0:*
        """
        let ports = try MonitorParse.ports(ss)
        XCTAssertEqual(ports.map(\.port), [22, 53, 80])
        XCTAssertEqual(ports[0].process, "sshd")
        XCTAssertNil(ports[1].process)
        XCTAssertEqual(ports[2].process, "nginx")
        let netstat = """
        Active Internet connections (only servers)
        Proto Recv-Q Send-Q Local Address           Foreign Address         State
        tcp        0      0 0.0.0.0:3306            0.0.0.0:*               LISTEN
        tcp6       0      0 :::8080                 :::*                    LISTEN
        """
        XCTAssertEqual(try MonitorParse.ports(netstat).map(\.port), [3306, 8080])
    }
}

final class MonitorCommandTests: XCTestCase {
    func testUnitNamesAreChecked() {
        for good in ["nginx.service", "ssh@host.service", "systemd-resolved", "user@1000.service", "a:b_c.d"] {
            XCTAssertTrue(MonitorCommands.isUnitName(good), good)
        }
        for bad in ["", "-f", "x; rm -rf /", "a b", "$(id)", "`id`", "a'b", "a\nb", "نظام", "../x", String(repeating: "a", count: 300)] {
            XCTAssertFalse(MonitorCommands.isUnitName(bad), bad)
            XCTAssertNil(MonitorCommands.journal(unit: bad), bad)
        }
    }

    func testTheJournalCommandIsQuotedAndBounded() {
        XCTAssertEqual(MonitorCommands.journal(unit: "nginx.service", priority: .error, lines: 50),
                       "journalctl -n 50 --no-pager -o short-iso -p err -u 'nginx.service' 2>&1")
        XCTAssertTrue(MonitorCommands.journal(lines: 99999)!.contains("-n 1000 "))
        XCTAssertTrue(MonitorCommands.journal(lines: 1)!.contains("-n 10 "))
    }

    func testQuotingSurvivesAQuote() {
        XCTAssertEqual(MonitorCommands.quote("it's"), "'it'\\''s'")
        XCTAssertEqual(MonitorCommands.quote("$(id)"), "'$(id)'")
    }

    func testNoMonitoringCommandUsesSudoOrWrites() {
        let all = [MonitorCommands.overview, MonitorCommands.services, MonitorCommands.containers,
                   MonitorCommands.processes, MonitorCommands.ports, MonitorCommands.journal()!]
        for command in all {
            XCTAssertFalse(command.contains("sudo"), command)
            XCTAssertFalse(command.contains(">>"), command)
            // The only redirections are to /dev/null and into stdout.
            let rest = command.replacingOccurrences(of: "2>/dev/null", with: "").replacingOccurrences(of: "2>&1", with: "")
            XCTAssertFalse(rest.contains(">"), command)
        }
    }
}

final class ActionTests: XCTestCase {
    func testCommandsAreFixedAndQuoted() {
        XCTAssertEqual(ServerAction.service("nginx.service", .restart).command(sudo: true),
                       "sudo -n systemctl restart 'nginx.service' 2>&1")
        XCTAssertEqual(ServerAction.service("nginx.service", .stop).command(sudo: false),
                       "systemctl stop 'nginx.service' 2>&1")
        XCTAssertEqual(ServerAction.container("web", .start).command(sudo: true), "docker start 'web' 2>&1")
    }

    func testNamesThatAreNotPlainAreRefused() {
        for bad in ["", "-f", "x; reboot", "$(id)", "a b", "`id`", "a'b", "نظام", String(repeating: "a", count: 300)] {
            XCTAssertNil(ServerAction.service(bad, .restart).command(sudo: true), bad)
            XCTAssertNil(ServerAction.container(bad, .stop).command(sudo: false), bad)
        }
        XCTAssertNil(ServerAction.container(".hidden", .stop).command(sudo: false))
        XCTAssertNotNil(ServerAction.container("my_app-1.2", .stop).command(sudo: false))
    }

    func testLevels() {
        XCTAssertEqual(ControlLevel.watch.rawValue, 1)
        XCTAssertTrue(ControlLevel.services >= ServerAction.service("a", .start).level)
        XCTAssertFalse(ControlLevel.watch >= ServerAction.service("a", .start).level)
    }

    func testWhatDisruptsIsSaid() {
        XCTAssertFalse(ServerAction.service("a", .start).isDisruptive)
        XCTAssertTrue(ServerAction.service("a", .restart).isDisruptive)
        XCTAssertTrue(ServerAction.container("a", .stop).isDisruptive)
    }

    func testSudoRefusalsAreRecognised() {
        XCTAssertTrue(ActionResult(status: 1, output: "sudo: a password is required").needsPassword)
        XCTAssertTrue(ActionResult(status: 1, output: "sudo: a terminal is required to read the password").needsPassword)
        XCTAssertTrue(ActionResult(status: 127, output: "sh: 1: sudo: not found").noSudo)
        XCTAssertTrue(ActionResult(status: 0, output: "").ok)
    }
}
