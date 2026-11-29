import Foundation
import Testing
@testable import RelogioDuploCore

private let t0 = utc("2026-11-29T15:00:00Z") // domingo, 10:00 em Toronto

@Suite struct DurationTextTests {
    @Test(arguments: [
        (0.0, "0:00"), (0.2, "0:01"), (59.0, "0:59"), (60.0, "1:00"), (272.0, "4:32"),
        (3599.5, "1:00:00"), (3872.0, "1:04:32"), (-5.0, "0:00"),
    ])
    func countdownRoundsUpSoZeroMeansDone(seconds: Double, expected: String) {
        #expect(DurationText.countdown(seconds) == expected)
    }

    @Test(arguments: [(0.0, "00:00.00"), (4.329, "00:04.32"), (75.5, "01:15.50"), (3725.04, "1:02:05.04")])
    func stopwatchShowsHundredths(seconds: Double, expected: String) {
        #expect(DurationText.stopwatch(seconds) == expected)
    }

    @Test(arguments: [(0.0, "0:00"), (4.9, "0:04"), (75.5, "1:15"), (3725.0, "1:02:05")])
    func elapsedRoundsDown(seconds: Double, expected: String) {
        #expect(DurationText.elapsed(seconds) == expected)
    }
}

@Suite struct CountdownTimerTests {
    @Test func countsDownAndBecomesDue() {
        let timer = CountdownTimer(label: "Chá", duration: 300, startedAt: t0)
        #expect(timer.isRunning)
        #expect(timer.remaining(at: t0.addingTimeInterval(28)) == 272)
        #expect(!timer.isDue(at: t0.addingTimeInterval(299.9)))
        #expect(timer.isDue(at: t0.addingTimeInterval(300)))
        #expect(timer.remaining(at: t0.addingTimeInterval(900)) == 0)
    }

    @Test func pauseFreezesAndResumeContinues() {
        var timer = CountdownTimer(label: "", duration: 300, startedAt: t0)
        timer.pause(at: t0.addingTimeInterval(100))
        #expect(!timer.isRunning)
        #expect(timer.remaining(at: t0.addingTimeInterval(5000)) == 200)
        #expect(!timer.isDue(at: t0.addingTimeInterval(5000)))
        timer.resume(at: t0.addingTimeInterval(5000))
        #expect(timer.isRunning)
        #expect(timer.remaining(at: t0.addingTimeInterval(5050)) == 150)
        #expect(timer.isDue(at: t0.addingTimeInterval(5200)))
    }

    @Test func pausingTwiceOrResumingARunningTimerChangesNothing() {
        var timer = CountdownTimer(label: "", duration: 300, startedAt: t0)
        timer.resume(at: t0.addingTimeInterval(50))
        #expect(timer.remaining(at: t0.addingTimeInterval(100)) == 200)
        timer.pause(at: t0.addingTimeInterval(100))
        timer.pause(at: t0.addingTimeInterval(200))
        #expect(timer.remaining(at: t0.addingTimeInterval(300)) == 200)
    }
}

@Suite struct StopwatchTests {
    @Test func startsStopsAndAccumulates() {
        var watch = Stopwatch()
        #expect(watch.elapsed(at: t0) == 0)
        watch.start(at: t0)
        #expect(watch.isRunning)
        #expect(watch.elapsed(at: t0.addingTimeInterval(10)) == 10)
        watch.stop(at: t0.addingTimeInterval(10))
        #expect(watch.elapsed(at: t0.addingTimeInterval(500)) == 10)
        watch.start(at: t0.addingTimeInterval(500))
        #expect(watch.elapsed(at: t0.addingTimeInterval(505)) == 15)
    }

    @Test func lapsSplitTheTotalAndTheLastOneIsRunning() {
        var watch = Stopwatch()
        watch.start(at: t0)
        watch.lap(at: t0.addingTimeInterval(10))
        watch.lap(at: t0.addingTimeInterval(14))
        let laps = watch.laps(at: t0.addingTimeInterval(21))
        #expect(laps.map(\.number) == [1, 2, 3])
        #expect(laps.map(\.duration) == [10, 4, 7])
    }

    @Test func bestAndWorstOnlyCountFinishedLapsAndNeedTwo() {
        var watch = Stopwatch()
        watch.start(at: t0)
        watch.lap(at: t0.addingTimeInterval(10))
        #expect(watch.fastestLap == nil && watch.slowestLap == nil)
        watch.lap(at: t0.addingTimeInterval(14))
        watch.lap(at: t0.addingTimeInterval(40))
        #expect(watch.fastestLap == 2)
        #expect(watch.slowestLap == 3)
    }

    @Test func lapOnAStoppedWatchIsIgnoredAndResetClearsEverything() {
        var watch = Stopwatch()
        watch.lap(at: t0)
        #expect(watch.laps(at: t0).isEmpty)
        watch.start(at: t0)
        watch.lap(at: t0.addingTimeInterval(3))
        watch.reset()
        #expect(watch == Stopwatch())
    }
}

@Suite struct AlarmTests {
    let toronto = calendar("America/Toronto")

    @Test func oneShotFiresAtTheNextOccurrence() {
        let alarm = Alarm(hour: 7, minute: 30, label: "Acordar")
        // t0 é domingo 10:00: a próxima 7:30 é segunda.
        #expect(alarm.nextFire(after: t0, calendar: toronto) == utc("2026-11-30T12:30:00Z"))
        let today = Alarm(hour: 10, minute: 1, label: "")
        #expect(today.nextFire(after: t0, calendar: toronto) == utc("2026-11-29T15:01:00Z"))
    }

    @Test func disabledAlarmNeverFires() {
        var alarm = Alarm(hour: 7, minute: 30, label: "")
        alarm.isEnabled = false
        #expect(alarm.nextFire(after: t0, calendar: toronto) == nil)
    }

    @Test func weekdaysSkipTheOtherDays() {
        // Só quarta (4) e sexta (6): depois de domingo, a próxima é quarta 2 de dezembro.
        let alarm = Alarm(hour: 9, minute: 0, label: "", weekdays: [4, 6])
        #expect(alarm.nextFire(after: t0, calendar: toronto) == utc("2026-12-02T14:00:00Z"))
    }

    @Test func followsTheLocalTimeAcrossDaylightSaving() {
        // Toronto adianta o relógio em 14 de março de 2027: 7:30 local passa de 12:30Z para 11:30Z.
        let alarm = Alarm(hour: 7, minute: 30, label: "", weekdays: Set(1...7))
        #expect(alarm.nextFire(after: utc("2027-03-13T13:00:00Z"), calendar: toronto) == utc("2027-03-14T11:30:00Z"))
    }

    @Test func snoozeFiresNineMinutesLaterAndFiringClearsIt() {
        var alarm = Alarm(hour: 10, minute: 0, label: "", weekdays: Set(1...7))
        alarm.snooze(at: t0.addingTimeInterval(20))
        #expect(alarm.nextFire(after: t0.addingTimeInterval(20), calendar: toronto) == t0.addingTimeInterval(20 + 540))
        alarm.didFire()
        #expect(alarm.snoozeUntil == nil)
        #expect(alarm.isEnabled)
    }

    @Test func turningOffByHandCancelsThePendingSnooze() {
        var alarm = Alarm(hour: 10, minute: 0, label: "")
        alarm.snooze(at: t0)
        alarm.setEnabled(false)
        #expect(alarm.snoozeUntil == nil && !alarm.isEnabled)
        alarm.setEnabled(true)
        #expect(alarm.nextFire(after: t0, calendar: toronto) == utc("2026-11-30T15:00:00Z"))
    }

    @Test func valuesOutOfRangeOnDiskAreRepaired() {
        let id = UUID().uuidString
        let json = """
        {"timers":[{"id":"\(id)","label":"","duration":60,"sound":"Glass"},
                   {"id":"\(UUID().uuidString)","label":"","duration":60,"sound":"Glass","endsAt":100,"pausedRemaining":5}],
         "recents":[],
         "alarms":[{"id":"\(id)","hour":99,"minute":-3,"label":"","weekdays":[0,2,42],"isEnabled":true,"sound":"Glass"}]}
        """
        let tools = ClockTools.decode(json)
        #expect(tools.timers.count == 1)
        #expect(tools.timers.first?.isRunning == true && tools.timers.first?.pausedRemaining == nil)
        #expect(tools.alarms.first?.hour == 23 && tools.alarms.first?.minute == 0)
        #expect(tools.alarms.first?.weekdays == [2])
    }

    @Test func oneShotTurnsOffAfterFiringButNotAfterASnooze() {
        var alarm = Alarm(hour: 10, minute: 0, label: "")
        alarm.snooze(at: t0)
        #expect(alarm.isEnabled)
        alarm.didFire()
        #expect(!alarm.isEnabled)
    }

    @Test(arguments: [
        ([Int](), "Uma vez"), (Array(1...7), "Todos os dias"), ([2, 3, 4, 5, 6], "Dias úteis"),
        ([1, 7], "Fins de semana"), ([2, 4], "Mon Wed"),
    ])
    func repeatSummary(days: [Int], expected: String) {
        #expect(Alarm(hour: 7, minute: 0, label: "", weekdays: Set(days)).repeatSummary(calendar: toronto) == expected)
    }

    @Test func timeTextFollowsTheFormat() {
        #expect(Alarm(hour: 7, minute: 5, label: "").timeText(uses24Hour: true) == "7:05")
        #expect(Alarm(hour: 19, minute: 5, label: "").timeText(uses24Hour: false) == "7:05 PM")
        #expect(Alarm(hour: 0, minute: 0, label: "").timeText(uses24Hour: false) == "12:00 AM")
    }
}

@Suite struct ClockToolsTests {
    let toronto = calendar("America/Toronto")

    @Test func roundTripsAndSurvivesGarbage() {
        var tools = ClockTools()
        tools.startTimer(duration: 300, label: "Chá", sound: "Glass", at: t0)
        tools.stopwatch.start(at: t0)
        tools.alarms.append(Alarm(hour: 7, minute: 30, label: "Acordar", weekdays: [2, 3]))
        #expect(ClockTools.decode(tools.encoded()) == tools)
        #expect(ClockTools.decode(nil) == ClockTools())
        #expect(ClockTools.decode("{isso não é json") == ClockTools())
        #expect(ClockTools.decode(#"{"timers":"errado"}"#) == ClockTools())
    }

    @Test func barShowsTheTimerThatEndsFirstThenTheStopwatch() {
        var tools = ClockTools()
        #expect(tools.barText(at: t0) == nil)
        #expect(!tools.needsSecondTick)
        tools.stopwatch.start(at: t0)
        #expect(tools.barText(at: t0.addingTimeInterval(75)) == "1:15")
        tools.startTimer(duration: 600, label: "", sound: "Glass", at: t0)
        tools.startTimer(duration: 300, label: "", sound: "Glass", at: t0)
        #expect(tools.barText(at: t0.addingTimeInterval(28)) == "4:32")
        #expect(tools.needsSecondTick)
    }

    @Test func pausedTimersDoNotShowOnTheBar() {
        var tools = ClockTools()
        tools.startTimer(duration: 300, label: "", sound: "Glass", at: t0)
        tools.timers[0].pause(at: t0.addingTimeInterval(10))
        #expect(tools.barText(at: t0.addingTimeInterval(20)) == nil)
        #expect(!tools.needsSecondTick)
    }

    @Test func dueTimersLeaveTheListAndRing() {
        var tools = ClockTools()
        tools.startTimer(duration: 300, label: "Chá", sound: "Ping", at: t0)
        tools.startTimer(duration: 900, label: "Forno", sound: "Glass", at: t0)
        #expect(tools.collectDue(after: t0, upTo: t0.addingTimeInterval(299), calendar: toronto).isEmpty)
        let rings = tools.collectDue(after: t0.addingTimeInterval(299), upTo: t0.addingTimeInterval(300), calendar: toronto)
        #expect(rings.map(\.title) == ["Chá"])
        #expect(rings.first?.sound == "Ping")
        #expect(rings.first?.isAlarm == false)
        #expect(tools.timers.map(\.label) == ["Forno"])
    }

    @Test func aTimerThatEndedWhileTheMacSleptStillRings() {
        var tools = ClockTools()
        tools.startTimer(duration: 300, label: "", sound: "Glass", at: t0)
        let rings = tools.collectDue(after: t0.addingTimeInterval(10), upTo: t0.addingTimeInterval(7200), calendar: toronto)
        #expect(rings.map(\.title) == ["Timer"])
    }

    @Test func alarmRingsOnceAtItsMinute() {
        var tools = ClockTools()
        tools.alarms = [Alarm(hour: 10, minute: 1, label: "Reunião", weekdays: Set(1...7))]
        #expect(tools.collectDue(after: t0, upTo: t0.addingTimeInterval(59), calendar: toronto).isEmpty)
        let rings = tools.collectDue(after: t0.addingTimeInterval(59), upTo: t0.addingTimeInterval(60), calendar: toronto)
        #expect(rings.map(\.title) == ["Reunião"])
        #expect(rings.first?.isAlarm == true)
        #expect(tools.collectDue(after: t0.addingTimeInterval(60), upTo: t0.addingTimeInterval(61), calendar: toronto).isEmpty)
        #expect(tools.alarms[0].isEnabled)
    }

    @Test func oneShotAlarmTurnsOffWhenItRings() {
        var tools = ClockTools()
        tools.alarms = [Alarm(hour: 10, minute: 1, label: "")]
        let rings = tools.collectDue(after: t0, upTo: t0.addingTimeInterval(60), calendar: toronto)
        #expect(rings.map(\.title) == ["Alarme"])
        #expect(!tools.alarms[0].isEnabled)
    }

    @Test func alarmMissedDuringSleepDoesNotRingLate() {
        var tools = ClockTools()
        tools.alarms = [
            Alarm(hour: 10, minute: 1, label: "único"),
            Alarm(hour: 10, minute: 2, label: "diário", weekdays: Set(1...7)),
        ]
        // O Mac acorda duas horas depois.
        let rings = tools.collectDue(after: t0, upTo: t0.addingTimeInterval(7200), calendar: toronto)
        #expect(rings.isEmpty)
        #expect(!tools.alarms[0].isEnabled)   // o de uma vez só não fica armado para amanhã
        #expect(tools.alarms[1].isEnabled)
    }

    @Test func snoozedAlarmRingsAgain() {
        var tools = ClockTools()
        tools.alarms = [Alarm(hour: 10, minute: 1, label: "")]
        _ = tools.collectDue(after: t0, upTo: t0.addingTimeInterval(60), calendar: toronto)
        tools.snooze(alarm: tools.alarms[0].id, at: t0.addingTimeInterval(70))
        #expect(tools.alarms[0].isEnabled)
        #expect(tools.collectDue(after: t0.addingTimeInterval(70), upTo: t0.addingTimeInterval(600), calendar: toronto).isEmpty)
        #expect(tools.collectDue(after: t0.addingTimeInterval(600), upTo: t0.addingTimeInterval(610), calendar: toronto).count == 1)
        #expect(!tools.alarms[0].isEnabled)
    }

    @Test func recentsKeepTheLastSixWithoutRepeats() {
        var tools = ClockTools()
        for minutes in [1, 2, 3, 2, 4, 5, 6, 7] {
            tools.startTimer(duration: Double(minutes * 60), label: "", sound: "Glass", at: t0)
        }
        #expect(tools.recents.map { Int($0.duration / 60) } == [7, 6, 5, 4, 2, 3])
    }

    @Test func zeroOrNegativeDurationStartsNothing() {
        var tools = ClockTools()
        tools.startTimer(duration: 0, label: "", sound: "Glass", at: t0)
        tools.startTimer(duration: -3, label: "", sound: "Glass", at: t0)
        #expect(tools.timers.isEmpty && tools.recents.isEmpty)
    }
}

@Suite struct BarChangeTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000.25)

    @Test func nothingCountingMeansNoChange() {
        #expect(ClockTools().nextBarChange(after: t0) == nil)
    }

    @Test func stopwatchChangesOnItsOwnSeconds() {
        var tools = ClockTools()
        tools.stopwatch.start(at: t0)
        let later = t0.addingTimeInterval(2.7)
        let change = tools.nextBarChange(after: later)!
        #expect(abs(change.timeIntervalSince(t0) - 3) < 1e-6)
    }

    @Test func timerChangesWhenRemainingCrossesASecond() {
        var tools = ClockTools()
        tools.startTimer(duration: 60, label: "", sound: "Glass", at: t0)
        let change = tools.nextBarChange(after: t0.addingTimeInterval(2.7))!
        #expect(abs(change.timeIntervalSince(t0) - 3) < 1e-6)
        let whole = tools.nextBarChange(after: t0.addingTimeInterval(5))!
        #expect(abs(whole.timeIntervalSince(t0) - 6) < 1e-6)
    }
}
