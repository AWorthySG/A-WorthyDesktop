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
        model.preferences.mode = .teaching
        model.preferences.vipKeys = [model.entries[2].conversationKey]
        model.entries.append(InboxEntry(source: .telegram, title: titles[1], subtitle: "", body: "When is class?",
                                         date: Date.now.addingTimeInterval(-1100), read: true))
        model.entries[5].snoozedUntil = Date.now.addingTimeInterval(900)
        try draw("light")
        try draw("dark",mode:.dark)
        try draw("nine")
        try draw("compact",width:340)
    }
}
