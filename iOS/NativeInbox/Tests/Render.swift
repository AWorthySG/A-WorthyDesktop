import SwiftUI
import AppKit
import CoreText
@main struct Test {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        CTFontManagerRegisterFontsForURL(Bundle.main.url(forResource: "Nunito", withExtension:"ttf")! as CFURL, .process,nil)
        let model = InboxModel()
        func draw(_ marker: String, width: CGFloat = 420, mode: ColorScheme = .light) throws {
            let body = InboxView(model: model)
              .environment(\.colorScheme, mode)
              .frame(width: width, height: marker == "nine" ? 1400 : 800)
            let image = ImageRenderer(content: body)
            image.scale = 2
            guard let img = image.cgImage else { print("No output"); return }
            let bitmap = NSBitmapImageRep(cgImage: img)
            try bitmap.representation(using: .png, properties:[:])?.write(to: URL(filePath:marker+".png"))
        }
        try draw("welcome")
        let sources: [Source] = [.rednote,.telegram,.whatsapp,.messages,.mail,.claude,.instagram,.facebook,.chatgpt]
        let titles = ["Rednote","H2 Economics","Family","Study group","School office","Lesson notes","Photography","Study group","Vocabulary"]
        let bodies = ["Someone saved your post.", "Could you share the essay plan?", "Dinner at 7? I’ll book a table.", "I’m at the lift lobby now.","Updated timetable for the new class", "Your summary is ready.","Someone liked your photo.","A new event was added.","Your study list is ready."]
        model.entries = sources.enumerated().map { idx, source in InboxEntry(source:source,title:titles[idx],subtitle:"",body:bodies[idx],date:Date.now.addingTimeInterval(-TimeInterval(85 * (idx + 1))),read:idx>3,saved:idx==3) }
        model.preferences.vipKeys = [model.entries[2].conversationKey]
        model.preferences.categoryRules[model.entries[2].conversationKey] = .family
        model.preferences.mutes[model.entries[0].conversationKey] = Date.now.addingTimeInterval(3600)
        model.entries[1].needsReply = true
        model.entries.append(InboxEntry(source: .telegram, title: titles[1], subtitle: "", body: "When is class?",
                                         date: Date.now.addingTimeInterval(-1100), read: true))
        model.entries[5].snoozedUntil = Date.now.addingTimeInterval(900)
        checkSearchAndOrder(model)
        try draw("light")
        try draw("dark",mode:.dark)
        try draw("nine")
        model.preferences.teachingStarted = .now
        model.preferences.teachingUntil = Date.now.addingTimeInterval(3600)
        try draw("compact",width:340)
    }

    @MainActor static func checkSearchAndOrder(_ model: InboxModel) {
        let entries = model.entries
        let prefs = model.preferences
        let now = Date()
        let lesson = entries[1]
        var search = AlertSearch(term: "essay", sender: "economics", source: .telegram,
                                 category: .teaching, from: lesson.date, through: lesson.date)
        func results(_ filter: InboxFilter) -> [InboxEntry] {
            search.results(in: entries, filter: filter, prefs: prefs, now: now)
        }
        precondition(results(.reply) == [lesson])
        precondition(results(.saved).isEmpty)
        search.source = .mail
        precondition(results(.all).isEmpty)
        search.source = nil
        search.from = Calendar.current.date(byAdding: .day, value: 1, to: lesson.date)
        search.through = nil
        precondition(results(.all).isEmpty)
        search = AlertSearch()
        precondition(!results(.all).contains(entries[5]))
        precondition(results(.later) == [entries[5]])
        search.term = "summary"
        precondition(results(.all) == [entries[5]])
        let grouped = FeedSection(group: .priority, items: entries, preferences: prefs, later: false)
        precondition(grouped.threads.count == entries.count - 1)
        precondition(grouped.threads[0] == [entries[2]])
        precondition(grouped.threads[1] == [lesson, entries.last!])
    }
}
