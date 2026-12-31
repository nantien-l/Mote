import Foundation
import Testing
@testable import MoteCore

private func entry(_ pid: Int32, _ path: String?, parent: Int32 = 1, user: UInt32 = 501, start: UInt64 = 1) -> ProcessEntry {
    ProcessEntry(key: ProcessKey(pid: pid, startTime: start), parent: parent, userID: user, command: "cmd\(pid)", path: path)
}

private func grouper(_ entries: [ProcessEntry], apps: [Int32: String] = [:], responsible: [Int32: Int32] = [:]) -> AppGrouper {
    AppGrouper(processes: Dictionary(uniqueKeysWithValues: entries.map { ($0.key.pid, $0) }),
               foregroundApps: apps, responsiblePID: { responsible[$0] })
}

// MARK: Rates

@Test func firstSampleIsMeasuringNotZero() throws {
    var tracker = CounterRateTracker<ProcessKey>()
    let key = ProcessKey(pid: 1, startTime: 1)
    #expect(tracker.rates([key: 100], uptime: 1) == nil)
    let rates = tracker.rates([key: 300], uptime: 3)
    #expect(rates == [key: 100])
}

@Test func reusedPIDAndNewProcessHaveNoBaseline() {
    var tracker = CounterRateTracker<ProcessKey>()
    _ = tracker.rates([ProcessKey(pid: 7, startTime: 1): 100], uptime: 1)
    let rates = tracker.rates([ProcessKey(pid: 7, startTime: 2): 9_000, ProcessKey(pid: 8, startTime: 2): 5], uptime: 2)
    #expect(rates == [:])
}

@Test func exitedProcessCounterResetAndLongGap() {
    var tracker = CounterRateTracker<Int>()
    _ = tracker.rates([1: 10, 2: 500], uptime: 1)
    #expect(tracker.rates([2: 400], uptime: 2) == [:])
    #expect(tracker.rates([2: 500], uptime: 100) == nil)
    #expect(tracker.rates([2: 500], uptime: 100) == nil)
    #expect(tracker.rates([2: 501], uptime: 101) == [2: 1])
}

// MARK: Parsing

@Test func psRowsAndMalformedLines() {
    let rows = PSOutput.parse("    1  24832  17:33.32\n  42 10 1:02:03.50\nbad\n 5 x 0:01.00\n 6 1 12\n 7 1 1:xx\n 8 1\n")
    #expect(rows == [1: .init(residentBytes: 24832 * 1024, cpuNanoseconds: 1_053_320_000_000),
                     42: .init(residentBytes: 10240, cpuNanoseconds: 3_723_500_000_000)])
}

@Test func nettopSampleCompletesAtNextHeader() {
    var parser = NettopParser()
    let header = "time,,bytes_in,bytes_out,\r"
    #expect(parser.consume("02:00:32.3,early.1,5,5,") == nil)
    #expect(parser.consume(header) == nil)
    for line in ["02:00:32.3,apsd.389,10,20,\r", "02:00:32.3,Codex (Aperitif.93317,1,2,\r", "02:00:32.3,com.a,b.c.7,3,4,\r",
                 "02:00:32.3,apsd.389,1,1,\r", "02:00:32.3,nopid,1,2,", "02:00:32.3,neg.-4,1,2,", "02:00:32.3,x.9,abc,2,",
                 "02:00:32.3,x.9,1,", "", "nettop: error"] {
        #expect(parser.consume(line) == nil)
    }
    #expect(parser.consume(header) == [389: .init(inbound: 11, outbound: 21), 93317: .init(inbound: 1, outbound: 2),
                                       7: .init(inbound: 3, outbound: 4)])
    #expect(parser.consume(header) == [:])
}

@Test func gpuClientCreator() {
    #expect(GPUClient.pid(fromCreator: "pid 419, WindowServer") == 419)
    #expect(GPUClient.pid(fromCreator: "pid , x") == nil)
    #expect(GPUClient.pid(fromCreator: "WindowServer") == nil)
}

// MARK: Grouping

@Test func helpersGroupUnderTheirApp() throws {
    let web = "/System/Library/Frameworks/WebKit.framework/XPCServices/WebContent.xpc/Contents/MacOS/WebContent"
    let sut = grouper([
        entry(10, "/Applications/Safari.app/Contents/MacOS/Safari"),
        entry(11, web),
        entry(20, "/Applications/Chrome.app/Contents/MacOS/Chrome"),
        entry(21, "/Applications/Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper", parent: 20)
    ], responsible: [11: 10])
    let groups = sut.group([10: .init(amount: 1), 11: .init(amount: 5), 20: .init(amount: 1), 21: .init(amount: 2)])
    #expect(groups.map(\.name) == ["Safari", "Chrome"])
    #expect(groups.map(\.usage.total) == [6, 3])
    #expect(groups[0].kind == .app(bundlePath: "/Applications/Safari.app"))
    #expect(groups[0].processes.map(\.name) == ["WebContent", "Safari"])
}

@Test func shellCommandsFollowParentsWithoutLooping() {
    let sut = grouper([
        entry(30, "/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"),
        entry(31, "/bin/zsh", parent: 30), entry(32, "/opt/homebrew/bin/node", parent: 31),
        entry(40, "/tmp/a", parent: 41), entry(41, "/tmp/b", parent: 40)
    ])
    #expect(sut.bundlePath(for: 32) == "/Applications/Utilities/Terminal.app")
    #expect(sut.bundlePath(for: 40) == nil)
}

@Test func nestedForegroundAppKeepsItsOwnName() {
    let simulator = "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app"
    let sut = grouper([entry(50, simulator + "/Contents/MacOS/Simulator")], apps: [50: simulator])
    #expect(sut.bundlePath(for: 50) == simulator)
}

@Test func processesWithoutAnApp() {
    let sut = grouper([entry(60, "/usr/libexec/logd", user: 0), entry(61, "/opt/homebrew/bin/node"),
                       entry(62, "/opt/homebrew/bin/node"), entry(63, nil)])
    let groups = sut.group([60: .init(amount: 1), 61: .init(amount: 2), 62: .init(amount: 2), 63: .init(amount: 0.5),
                            64: .init(amount: 99), 61_000: .init(amount: 0)])
    #expect(groups.map(\.name) == ["node", "logd", "cmd63"])
    #expect(groups.map(\.kind) == [.commandLine, .system, .commandLine])
    #expect(groups[0].processes.count == 2)
}

@Test func onlyTheTopGroupsAndNetworkTotals() {
    let sut = grouper((1...7).map { entry($0, "/opt/tool\($0)") })
    let usage = Dictionary(uniqueKeysWithValues: (1...7).map { (Int32($0), UsageAmount(amount: 1, upload: Double($0))) })
    let groups = sut.group(usage)
    #expect(groups.map(\.name) == ["tool7", "tool6", "tool5", "tool4", "tool3"])
    #expect(groups[0].usage == UsageAmount(amount: 1, upload: 7))
}
