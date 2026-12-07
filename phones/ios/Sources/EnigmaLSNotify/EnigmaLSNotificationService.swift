import Foundation
import Intents
import UserNotifications

/// The notification service extension's body (docs/design/phone-notification-avatars.md 2 and 6):
/// a message's or a missed call's notification shows the other person's round photo and name, as
/// Apple's Communication Notifications do. An app's extension is a subclass and nothing else
/// (`final class NotificationService: EnigmaLSNotificationService {}`), its Info.plist naming the App
/// Group (`EnigmaLSAppGroup`) and its entitlements the group; the app's own entitlements carry
/// Communication Notifications and its Info.plist `NSUserActivityTypes` the two intents.
///
/// The push names the person by an opaque reference (`person`, `mutable-content` set by the service
/// only then); the name and picture come from the App Group's cache or the host's lookup
/// (PeopleResolver), never from the push. The intent is donated as incoming and the notification
/// updated from it: the person's name over the push's own text ("New message", "Missed call"); the
/// page a tap opens, the tag, the badge and the sound stay as they came. Whatever fails, and after
/// 2.5 s, the push shows as it came; the content handler is called exactly once.
///
/// An extension's process has about 24 MB: this links only the kit's EnigmaLSNotify (no WebRTC, no
/// Firebase) and never decodes a picture larger than 160 px.
open class EnigmaLSNotificationService: UNNotificationServiceExtension {
    private let lock = NSLock()
    private var handler: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?

    override open func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        lock.lock()
        handler = contentHandler
        original = request.content
        lock.unlock()
        guard let push = NotifyPush(userInfo: request.content.userInfo), let resolver = EnigmaLSNotify.resolver() else {
            return deliver(request.content)
        }
        resolver.resolve(person: push.person, group: push.group) { [weak self] resolved in
            guard let self else { return }
            guard let person = resolved.person else { return self.deliver(request.content) }
            self.show(request.content, push: push, person: person, group: resolved.group)
        }
    }

    override open func serviceExtensionTimeWillExpire() {
        lock.lock()
        let content = original
        lock.unlock()
        if let content { deliver(content) }
    }

    /// The intent of the push's kind, donated, and the notification updated from it.
    private func show(_ content: UNNotificationContent, push: NotifyPush, person: NotifyPerson, group: NotifyPerson?) {
        let other = INPerson(personHandle: INPersonHandle(value: push.handle ?? push.person, type: .unknown), nameComponents: nil,
                             displayName: person.name, image: person.picture.map { INImage(imageData: $0) },
                             contactIdentifier: nil, customIdentifier: push.person)
        let intent: INIntent & UNNotificationContentProviding
        switch push.kind {
        case .message:
            // A group's conversation: its name, and more than one recipient (the reader among them),
            // which is how iOS shows a group's line beneath the sender
            let me = INPerson(personHandle: INPersonHandle(value: nil, type: .unknown), nameComponents: nil, displayName: nil, image: nil,
                              contactIdentifier: nil, customIdentifier: nil, isMe: true)
            let message = INSendMessageIntent(recipients: group == nil ? nil : [me, other], outgoingMessageType: .outgoingMessageText, content: nil,
                                              speakableGroupName: group.map { INSpeakableString(spokenPhrase: $0.name) },
                                              conversationIdentifier: push.thread, serviceName: nil, sender: other, attachments: nil)
            if let image = other.image { message.setImage(image, forParameterNamed: \.sender) }
            intent = message
        case .missedCall:
            intent = INStartCallIntent(callRecordFilter: nil, callRecordToCallBack: nil, audioRoute: .unknown, destinationType: .normal,
                                       contacts: [other], callCapability: push.video ? .videoCall : .audioCall)
        }
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        interaction.donate { [weak self] _ in
            guard let self else { return }
            // Without the app's Communication Notifications entitlement this throws, or iOS draws no photo
            self.deliver((try? content.updating(from: intent)) ?? content)
        }
    }

    /// Hands iOS the notification, once.
    private func deliver(_ content: UNNotificationContent) {
        lock.lock()
        let handler = self.handler
        self.handler = nil
        lock.unlock()
        handler?(content)
    }
}
