# Changelog

## 0.25.1 - 2026-12-23

The iPhone and Android kits, the service and the web's screens. A tenant has to do nothing but take the versions, in
any order. The service alone already stops the false question on the iPhone apps people have.

- Fixed, the web's screens: a chat's list pulled a slow scroll back to its end while it was within 32 px of it, and set
  the page back where an iPhone lets it bounce past an end: it seemed to vibrate under the finger. A scroll moves the
  list and is never undone; new lines still bring a chat at its end to its new end.
- Fixed, the iPhone kit: while a video call showed small, the rest of the screen took no touch, and the app could not
  be used until the call was over. The small call is a window of its own size now; the app under it has every touch
  and the keyboard. It can be moved over every page, and keeps clear of the bars and the keyboard.
- Fixed, the iPhone kit: "Are you still there?" came after five minutes of every call without a touch, also while
  people were speaking, and the call ended a minute later. The kit listens for the voices of both sides now, as the
  web does, and a touch on the call counts.
- Fixed, the service: the same for the iPhone apps already installed. A phone whose app does not say that it listens
  is told once a minute that someone is there, while its connection is up, for three hours of a call at most.
- Changed, the Android kit: what counts as a voice is the web's rule. A steady noise kept a forgotten call open for
  ever; now it ends after five silent minutes and the question. A touch on the call counts here too.
- Fixed, the Android kit: "Keep a transcript", the answer to the other side's transcript and "Don't caption my
  voice" did nothing when tapped. They reach the call now.
- Added, both kits: "Open chats" on the call screen, above the buttons and first in More, and a pull down on the
  picture: the call goes small and the app shows. An app may name it otherwise (`button.openChats`,
  `enigmals_callOpenChats`).
- Fixed, the Android kit: "Are you still there?" was not seen while the call was behind the app or in the floating
  picture. A notification asks, and a tap on it brings the call back; from the floating picture the call shows large.
- Fixed, the Android kit: making a call small that was answered from the lock screen or a notification led to the home
  screen. It leads to the app (`HostBridge.appIntent`, the launcher's intent unless the app names another).
