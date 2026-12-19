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
}
