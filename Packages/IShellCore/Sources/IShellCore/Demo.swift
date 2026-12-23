import Foundation

/// Made-up data for screenshots and for trying the screens without a PC
/// (the app's `-demo` launch argument). Nothing here is ever sent anywhere.
public enum Demo {
    public static func dashboard() -> Dashboard {
        let snapshot = Snapshot(
            projects: [
                ProjectInfo(id: "web", name: "storefront-web", state: .ready),
                ProjectInfo(id: "api", name: "orders-api", state: .starting),
                ProjectInfo(id: "docs", name: "docs-site", state: .stopped),
                ProjectInfo(id: "worker", name: "نظام المهام الخلفية", state: .ready),
            ],
            sessions: [
                SessionInfo(id: "s1", name: "storefront-web", shell: "pwsh", status: .running),
                SessionInfo(id: "s2", name: "orders-api", shell: "pwsh", status: .running),
                SessionInfo(id: "s3", name: "migrations", shell: "cmd", status: .exited),
            ],
            ports: [
                PortInfo(port: 3000, pid: 18_204, process: "node.exe"),
                PortInfo(port: 5432, pid: 4_112, process: "postgres.exe"),
                PortInfo(port: 8080, pid: 20_776, process: "dotnet.exe"),
            ],
            health: Health(appMemoryMb: 214, cpuPercent: 37, memoryUsedPercent: 78))
        var board = Dashboard()
        board.apply(.snapshot(snapshot))
        board.apply(.event(EventBody(event: .alert(projectId: "api", message: "Exited with code 1 after 42 s"))))
        return board
    }

    /// An agent's request, for screenshots.
    public static let approval = Approval(
        approvalId: "12", tab: "Claude: orders-api", tool: "run_command", target: "main",
        folder: "C:\\work\\orders-api",
        detail: "npm run db:migrate -- --env staging\nnpm test -- --run \"orders checkout\"", seconds: 60)

    /// What a terminal might show, with colours.
    public static let terminal: String = [
        "\u{1B}[38;5;215mPS\u{1B}[0m C:\\work\\storefront-web> \u{1B}[1mnpm run dev\u{1B}[0m",
        "",
        "> storefront-web@2.4.0 dev",
        "> vite --host 127.0.0.1 --port 3000",
        "",
        "  \u{1B}[32mVITE v8.3.5\u{1B}[0m  ready in \u{1B}[1m266 ms\u{1B}[0m",
        "",
        "  \u{1B}[32m➜\u{1B}[0m  \u{1B}[1mLocal\u{1B}[0m:   \u{1B}[36mhttp://127.0.0.1:3000/\u{1B}[0m",
        "  \u{1B}[32m➜\u{1B}[0m  \u{1B}[2mpress h + enter to show help\u{1B}[0m",
        "\u{1B}[2m10:42:07\u{1B}[0m \u{1B}[36m[vite]\u{1B}[0m page reload \u{1B}[2msrc/cart/Cart.tsx\u{1B}[0m",
        "\u{1B}[2m10:42:31\u{1B}[0m \u{1B}[33m[vite]\u{1B}[0m warning: unused import \u{1B}[2m'format'\u{1B}[0m",
        "\u{1B}[2m10:43:02\u{1B}[0m \u{1B}[31m[vite]\u{1B}[0m \u{1B}[1merror\u{1B}[0m  Cannot find module './Price'",
        "\u{1B}[2m10:43:40\u{1B}[0m \u{1B}[36m[vite]\u{1B}[0m hmr update \u{1B}[2m/src/cart/Cart.tsx\u{1B}[0m",
        "",
    ].joined(separator: "\r\n")

    /// Runs of a project's log, for screenshots.
    public static let logs: [LogInfo] = [
        LogInfo(id: "20261220T081500Z-demo-run-2", startedAt: 1_797_754_500, size: UInt64(logText.utf8.count)),
        LogInfo(id: "20261219T170200Z-demo-run-1", startedAt: 1_797_699_720, size: 4_096),
    ]

    /// A log's text, with colours the phone removes.
    public static let logText: String = [
        "\u{1B}[2m08:15:00\u{1B}[0m \u{1B}[32mready\u{1B}[0m in 412 ms",
        "08:15:01 GET /api/orders 200 18 ms",
        "08:15:03 GET /api/orders/4182 200 9 ms",
        "08:15:09 \u{1B}[33mwarn\u{1B}[0m slow query: 1840 ms",
        "08:15:44 POST /api/orders 201 63 ms",
        "08:16:02 \u{1B}[31merror\u{1B}[0m connection reset by peer",
        "",
    ].joined(separator: "\r\n")
}
