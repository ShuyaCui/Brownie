import Carbon
import Foundation

@MainActor
final class GlobalHotKeyManager {
    private static let hotKeySignature: OSType = 0x4252_574E // "BRWN"
    private static let quickNoteHotKeyID: UInt32 = 1
    private static let returnPreviousHotKeyID: UInt32 = 2

    private var registration: HotKeyRegistration?

    init() {}

    func register(
        onQuickNote: @escaping @MainActor () -> Void,
        onReturnPrevious: @escaping @MainActor () -> Void
    ) {
        unregister()
        let bindings: [HotKeyBinding] = [
            HotKeyBinding(
                id: Self.quickNoteHotKeyID,
                keyCode: UInt32(kVK_ANSI_N),
                modifiers: UInt32(cmdKey | shiftKey),
                handler: onQuickNote
            ),
            HotKeyBinding(
                id: Self.returnPreviousHotKeyID,
                keyCode: UInt32(kVK_ANSI_R),
                modifiers: UInt32(cmdKey | shiftKey),
                handler: onReturnPrevious
            )
        ]
        registration = HotKeyRegistration(signature: Self.hotKeySignature, bindings: bindings)
    }

    func registerCmdShiftN(handler: @escaping @MainActor () -> Void) {
        unregister()
        let binding = HotKeyBinding(
            id: Self.quickNoteHotKeyID,
            keyCode: UInt32(kVK_ANSI_N),
            modifiers: UInt32(cmdKey | shiftKey),
            handler: handler
        )
        registration = HotKeyRegistration(signature: Self.hotKeySignature, bindings: [binding])
    }

    func unregister() {
        registration = nil
    }
}

private struct HotKeyBinding: @unchecked Sendable {
    let id: UInt32
    let keyCode: UInt32
    let modifiers: UInt32
    let handler: @MainActor () -> Void
}

private final class HotKeyHandlerBox: @unchecked Sendable {
    let signature: OSType
    let handlersByID: [UInt32: @MainActor () -> Void]

    init(signature: OSType, handlersByID: [UInt32: @MainActor () -> Void]) {
        self.signature = signature
        self.handlersByID = handlersByID
    }
}

/// Owns the Carbon hotkeys and event handler lifetimes so teardown always unregisters
/// Carbon callbacks before releasing the retained `HotKeyHandlerBox` pointer.
private final class HotKeyRegistration: @unchecked Sendable {
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var retainedBoxPtr: UnsafeMutableRawPointer?

    init?(signature: OSType, bindings: [HotKeyBinding]) {
        guard !bindings.isEmpty, let target = GetApplicationEventTarget() else {
            return nil
        }

        var handlersByID: [UInt32: @MainActor () -> Void] = [:]
        for binding in bindings {
            handlersByID[binding.id] = binding.handler
        }

        let box = HotKeyHandlerBox(signature: signature, handlersByID: handlersByID)
        let userData = Unmanaged.passRetained(box).toOpaque()
        self.retainedBoxPtr = userData

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, rawUserData in
            guard let event, let rawUserData else {
                return OSStatus(eventNotHandledErr)
            }

            var pressedID = EventHotKeyID()
            let paramStatus = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &pressedID
            )
            guard paramStatus == noErr else {
                return paramStatus
            }

            let box = Unmanaged<HotKeyHandlerBox>.fromOpaque(rawUserData).takeUnretainedValue()
            guard pressedID.signature == box.signature,
                  let action = box.handlersByID[pressedID.id] else {
                return OSStatus(eventNotHandledErr)
            }

            Task { @MainActor in
                action()
            }
            return noErr
        }

        var installedHandler: EventHandlerRef?
        let installStatus = InstallEventHandler(
            target,
            callback,
            1,
            &eventSpec,
            userData,
            &installedHandler
        )
        guard installStatus == noErr else {
            Unmanaged<HotKeyHandlerBox>.fromOpaque(userData).release()
            self.retainedBoxPtr = nil
            return nil
        }
        self.eventHandlerRef = installedHandler

        var registeredRefs: [EventHotKeyRef] = []
        for binding in bindings {
            let hotKeyID = EventHotKeyID(signature: signature, id: binding.id)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                binding.keyCode,
                binding.modifiers,
                hotKeyID,
                target,
                0,
                &ref
            )
            if status == noErr, let ref {
                registeredRefs.append(ref)
            }
        }

        guard !registeredRefs.isEmpty else {
            if let installedHandler {
                RemoveEventHandler(installedHandler)
            }
            self.eventHandlerRef = nil
            Unmanaged<HotKeyHandlerBox>.fromOpaque(userData).release()
            self.retainedBoxPtr = nil
            return nil
        }
        self.hotKeyRefs = registeredRefs
    }

    deinit {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
        if let retainedBoxPtr {
            Unmanaged<HotKeyHandlerBox>.fromOpaque(retainedBoxPtr).release()
        }
    }
}
