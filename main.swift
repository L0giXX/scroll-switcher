import AppKit
import IOKit.hid
import ServiceManagement

struct Pointer {
    let name: String
    let builtIn: Bool
    var externalMouse: Bool {
        !builtIn && !["trackpad", "touchpad", "touch pad"].contains { name.localizedCaseInsensitiveContains($0) }
    }
}

func mouseNames(_ pointers: [Pointer]) -> [String] {
    pointers.filter(\.externalMouse).map(\.name).sorted()
}

let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
IOHIDManagerSetDeviceMatching(manager, ["PrimaryUsagePage": 1, "PrimaryUsage": 2] as CFDictionary)

func connected() -> [Pointer] {
    let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
    return devices.map { device in
        Pointer(name: IOHIDDeviceGetProperty(device, "Product" as CFString) as? String ?? "Mouse",
                builtIn: (IOHIDDeviceGetProperty(device, "Built-In" as CFString) as? NSNumber)?.boolValue == true)
    }
}

typealias SetDirection = @convention(c) (Bool) -> Void
let applyDirection: SetDirection? = {
    guard let library = dlopen("/System/Library/PrivateFrameworks/PreferencePanesSupport.framework/PreferencePanesSupport", RTLD_LAZY),
          let setter = dlsym(library, "setSwipeScrollDirection") else { return nil }
    return unsafeBitCast(setter, to: SetDirection.self)
}()

if CommandLine.arguments.contains("--check") {
    let pad = Pointer(name: "Internal", builtIn: true)
    let mouse = Pointer(name: "USB Mouse", builtIn: false)
    let wireless = Pointer(name: "Bluetooth Mouse", builtIn: false)
    for (devices, expected) in [([pad], true), ([pad, mouse], false), ([pad, mouse, wireless], false), ([pad, wireless], false), ([pad], true)] {
        precondition(mouseNames(devices).isEmpty == expected)
    }
    print("Detected mice", mouseNames(connected()), "Natural scrolling", naturalScrolling(), "Live setter available", applyDirection != nil)
    exit(0)
}

func naturalScrolling() -> Bool {
    CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    return CFPreferencesCopyValue("com.apple.swipescrolldirection" as CFString,
                                  kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
                                  kCFPreferencesAnyHost) as? Bool ?? true
}

final class Switcher: NSObject {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var pending: Timer?

    func start() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let changed: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            Unmanaged<Switcher>.fromOpaque(context).takeUnretainedValue().schedule()
        }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, changed, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, changed, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(schedule),
            name: NSWorkspace.didWakeNotification, object: nil)
        schedule()
    }

    @objc func schedule() {
        pending?.invalidate()
        pending = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { _ in self.refresh() }
    }

    @objc func refresh() {
        let names = mouseNames(connected())
        let desired = names.isEmpty
        if naturalScrolling() != desired, let applyDirection {
            CFPreferencesSetValue("com.apple.swipescrolldirection" as CFString,
                                  desired ? kCFBooleanTrue : kCFBooleanFalse,
                                  kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            applyDirection(desired)
        }
        let current = naturalScrolling()
        let issue = applyDirection == nil || current != desired
        let status = "Natural scrolling " + (current ? "on" : "off")
        let device = desired ? "Trackpad only" : names.joined(separator: ", ")
        let icon = issue ? "exclamationmark.triangle" : (desired ? "trackpad" : "computermouse")
        item.button?.image = NSImage(systemSymbolName: icon, accessibilityDescription: "Scroll Switcher")
        item.button?.toolTip = device + " — " + status
        let menu = NSMenu()
        menu.addItem(withTitle: device, action: nil, keyEquivalent: "")
        menu.addItem(withTitle: status, action: nil, keyEquivalent: "")
        if issue { menu.addItem(withTitle: "Couldn’t apply scroll direction", action: nil, keyEquivalent: "") }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Check Now", action: #selector(refresh), keyEquivalent: "r").target = self
        let login = menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle: "Quit Scroll Switcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
    }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() }
            else if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            else { try service.register() }
        } catch { NSAlert(error: error).runModal() }
        refresh()
    }
}

let app = NSApplication.shared
let switcher = Switcher()
switcher.start()
app.run()
