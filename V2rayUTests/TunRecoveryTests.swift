import Foundation
import Testing
@testable import V2rayU

struct TunRecoveryTests {
    private actor Scenario {
        var outcomes: [V2rayLaunch.RecoveryResult]
        var attempts: [Bool] = []
        var stops: [Bool] = []

        init(_ outcomes: [V2rayLaunch.RecoveryResult]) {
            self.outcomes = outcomes
        }

        func rebuild(network: Bool) -> V2rayLaunch.RecoveryResult {
            attempts.append(network)
            guard !outcomes.isEmpty else {
                Issue.record("Unexpected recovery attempt")
                return .cancelled
            }
            return outcomes.removeFirst()
        }

        func stop(configuration: Bool) { stops.append(configuration) }

        nonisolated func handler(wait: @escaping @Sendable () async -> Bool = { true },
                                 sleep: @escaping @Sendable (TimeInterval) async -> Void = { _ in }) -> TunHandler {
            TunHandler(actions: .init(wait: wait, sleep: sleep, rebuild: { _, network, _ in
                await self.rebuild(network: network)
            }, stop: { _, configuration in
                await self.stop(configuration: configuration)
            }))
        }
    }

    @Test func successfulChangesOnlyThrottle() {
        var budget = TunHandler.RecoveryBudget()
        let start = Date()
        for seconds in [0.0, 8, 16] {
            budget.record(at: start.addingTimeInterval(seconds), failed: false)
        }
        #expect(budget.delay(at: start.addingTimeInterval(24)) == 96)
        #expect(budget.delay(at: start.addingTimeInterval(120)) == 0)
    }

    @Test func offlineWaitResumesOnNetworkEvent() async {
        let scenario = Scenario([.temporary, .started])
        let (ready, signal) = AsyncStream<Bool>.makeStream()
        let handler = scenario.handler(wait: {
            for await value in ready { return value }
            return false
        })
        signal.yield(true)
        signal.yield(false)
        await handler.requestRecovery(reason: "watchdog")?.value
        #expect(await handler.waitingForNetwork)
        #expect(await handler.requestRecovery(reason: "watchdog") == nil)
        signal.yield(true)
        signal.finish()
        await handler.requestRecovery(reason: "network", network: true)?.value
        #expect(await handler.waitingForNetwork == false)
        #expect(await scenario.attempts == [false, true])
        #expect(await scenario.stops.isEmpty)
    }

    @Test func sleepSuppressesRecoveryUntilWake() async {
        let scenario = Scenario([.started])
        let (ready, signal) = AsyncStream<Bool>.makeStream()
        let handler = scenario.handler(wait: {
            for await value in ready { return value }
            return false
        })
        await handler.resetRecovery(sleep: true)
        #expect(await handler.requestRecovery(reason: "network", network: true) == nil)
        await handler.wake()
        await handler.wake()
        let task = await handler.requestRecovery(reason: "watchdog")
        signal.yield(true)
        signal.finish()
        await task?.value
        #expect(await scenario.attempts == [true])
        #expect(await scenario.stops.isEmpty)
    }

    @Test func concurrentTriggersAndRetry() async {
        let scenario = Scenario([.temporary, .started])
        let (ready, signal) = AsyncStream<Bool>.makeStream()
        let handler = scenario.handler(wait: {
            for await value in ready { return value }
            return false
        })
        let task = await handler.requestRecovery(reason: "watchdog")
        let other = await handler.requestRecovery(reason: "network", network: true)
        #expect(task == other)
        signal.yield(true)
        signal.yield(true)
        signal.finish()
        await task?.value
        #expect(await scenario.attempts == [true, true])
        #expect(await scenario.stops.isEmpty)
    }

    @Test func terminalResults() async {
        for outcome in [V2rayLaunch.RecoveryResult.temporary, .configuration, .cancelled, .captive] {
            let scenario = Scenario(Array(repeating: outcome, count: 3))
            let handler = scenario.handler()
            await handler.requestRecovery(reason: "test")?.value
            #expect(await scenario.attempts.count == (outcome == .temporary ? 3 : 1))
            let stops = outcome == .temporary ? [false] : (outcome == .configuration ? [true] : [])
            #expect(await scenario.stops == stops)
        }
    }

    @Test func cancelledDuringWaitOrBackoff() async {
        for backoff in [false, true] {
            let scenario = Scenario([.temporary])
            let (entered, signal) = AsyncStream<Void>.makeStream()
            let (gate, release) = AsyncStream<Void>.makeStream()
            let handler = scenario.handler(wait: {
                if !backoff {
                    signal.yield(())
                    for await _ in gate { break }
                }
                return true
            }, sleep: { _ in
                signal.yield(())
                for await _ in gate { break }
            })
            let task = await handler.requestRecovery(reason: "test")
            for await _ in entered { break }
            await handler.resetRecovery()
            release.finish()
            signal.finish()
            await task?.value
            #expect(await scenario.attempts.count == (backoff ? 1 : 0))
            #expect(await scenario.stops.isEmpty)
        }
    }
}
