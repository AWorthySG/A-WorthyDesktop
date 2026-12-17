import Foundation
import UserNotifications

@main struct ScheduleTests {
    static func main() {
        let time = Date()
        var p = InboxPreferences()
        func scheduled(replies: Int, lesson: Int, now: Date) -> [String: UNNotificationRequest] {
            let items = Digest.requests(p, replies: replies, lessonCount: lesson, now: now)
            return Dictionary(uniqueKeysWithValues: items.map { ($0.identifier, $0) })
        }
        precondition(scheduled(replies: 0, lesson: 0, now: time).isEmpty)
        p.morningBrief = true
        p.eveningBrief = true
        p.teachingStarted = time
        p.teachingUntil = time.addingTimeInterval(5400)
        let first = scheduled(replies: 2, lesson: 0, now: time)
        precondition(Set(first.keys) == Digest.ids)
        precondition(Digest.ids.isDisjoint(with: Delivery.sampleIDs) && !Digest.ids.contains(InboxHealth.renewalID))
        for (key,hour) in [(Digest.morning,8),(Digest.evening,20),(Digest.replies,18)] {
            let request = first[key]!
            let trigger = request.trigger as! UNCalendarNotificationTrigger
            precondition(trigger.repeats && trigger.dateComponents.hour == hour && trigger.dateComponents.minute == 0)
            precondition(Digest.matches(request, request) && request.content.userInfo.isEmpty)
        }
        let later = scheduled(replies: 0, lesson: 17, now: time.addingTimeInterval(500))
        precondition(later[Digest.replies] == nil)
        let updated = later[Digest.lesson]!
        precondition(updated.content.body.contains("17 alerts") && updated.content.userInfo.isEmpty)
        let trigger = updated.trigger as! UNTimeIntervalNotificationTrigger
        precondition(trigger.timeInterval == 4900 && !trigger.repeats)
        precondition(!Digest.matches(first[Digest.lesson]!, updated))
        precondition(scheduled(replies: 0, lesson: 18, now: p.teachingUntil!)[Digest.lesson] == nil)
        print("PASS  Opt-in daily prompts, unresolved replies and one updated end-of-lesson reminder")
    }
}
