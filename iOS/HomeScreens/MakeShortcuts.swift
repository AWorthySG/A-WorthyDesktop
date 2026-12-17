import Foundation
let items: [(String,String)]=[
("Phone","com.apple.mobilephone"), ("Messages","com.apple.MobileSMS"),
("Camera","com.apple.camera"), ("Photos","com.apple.mobileslideshow"),
("Clock","com.apple.mobiletimer"),("Notes","com.apple.mobilenotes"),
("Contacts","com.apple.MobileAddressBook"), ("YouTube","com.google.ios.youtube"),
("WhatsApp","net.whatsapp.WhatsApp"), ("Telegram","ph.telegra.Telegraph"),
("Safari","com.apple.mobilesafari"), ("Mail","com.apple.mobilemail"),
("Calendar","com.apple.mobilecal"),("Reminders","com.apple.reminders"),
("Calculator","com.apple.calculator"),("GitHub","com.github.stormbreaker.prod"),
("Chrome","com.google.chrome.ios"),("Drive","com.google.Drive"),
("ChatGPT","com.openai.chat"), ("Codex","com.openai.chat"), ("Claude","com.anthropic.claude")
]
let directory = URL(fileURLWithPath: "drafts", isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for (name,bundle) in items {
    let entry: [String:Any]=[
        "WFWorkflowActionIdentifier":"is.workflow.actions.openapp",
        "WFWorkflowActionParameters":[
            "WFAppIdentifier":bundle, "WFSelectedApp":["BundleIdentifier":bundle,"Name":name],
            "UUID":UUID().uuidString
        ] as [String:Any]
    ]
    let doc:[String:Any]=[
        "WFWorkflowName":"AW "+name,
        "WFWorkflowIcon":["WFWorkflowIconGlyphNumber":61440,"WFWorkflowIconStartColor":4271458815],
        "WFWorkflowActions":[entry],
        "WFWorkflowTypes":[String](),
        "WFWorkflowInputContentItemClasses":[String](),
        "WFWorkflowHasShortcutInputVariables":false,
        "WFWorkflowImportQuestions":[String](),
        "WFWorkflowMinimumClientVersion":900,
        "WFWorkflowMinimumClientVersionString":"900"
    ]
    let data=try PropertyListSerialization.data(fromPropertyList:doc,format:.binary,options:0)
    let destination = directory.appendingPathComponent("AW " + name + ".shortcut")
    guard !FileManager.default.fileExists(atPath: destination.path) else { continue }
    try data.write(to: destination, options: .withoutOverwriting)
}
