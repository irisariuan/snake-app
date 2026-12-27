import Foundation
import SafariServices
import SnakeGlance

/// The native half of Snake's extension in Safari, inside the Mac and the
/// iPhone app. It is sandboxed and reaches Snake only through the socket in
/// the app group (BrowserLink).
/// https://developer.apple.com/documentation/safariservices/messaging-between-the-app-and-javascript-in-a-safari-web-extension
final class SafariHandler: NSObject, NSExtensionRequestHandling {
    #if os(macOS)
    /// The group's name begins with the team's id (Support/Safari-Info.plist).
    private static let group = Bundle.main.object(forInfoDictionaryKey: "SnakeAppGroup") as? String
    /// As the helper names it when Safari makes a connection.
    private static let program: String? = "/Applications/Safari.app/Contents/MacOS/Safari"
    private static let silent = BrowserLink.Trouble.helper
    #else
    private static let group: String? = "group.com.ariuan.snake"
    /// iOS does not say which app makes a connection.
    private static let program: String? = nil
    /// Only the running tunnel listens.
    private static let silent = BrowserLink.Trouble.off
    #endif

    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let message = item?.userInfo?[SFExtensionMessageKey]
        let folder = Self.group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
        // The socket's calls block. Nothing else runs in this process.
        let reply = NSExtensionItem()
        reply.userInfo = [SFExtensionMessageKey: BrowserLink.reply(to: message, in: folder, app: Self.program, silent: Self.silent)]
        context.completeRequest(returningItems: [reply], completionHandler: nil)
    }
}
