import AppKit
import CoreGraphics
import Dispatch
import Foundation
import ObjectiveC.runtime

/// An isolated adapter for CoreGraphics' private virtual-display classes.
///
/// Apple does not publish a virtual-display creation API for ordinary apps.
/// Every class and selector is therefore resolved at runtime; if the current
/// macOS build does not expose the expected interface, initialization fails
/// without changing system configuration. Keep instances alive for as long as
/// the virtual displays should exist. ARC releasing `displayObject` tears down
/// the private display object when this wrapper is released.
@MainActor
final class SBVirtualDisplay {
    let id: CGDirectDisplayID

    private let displayObject: NSObject

    init?(name: String, width: Int, height: Int, fps: Int, serial: UInt32) {
        guard #available(macOS 11.0, *),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (640...8_192).contains(width),
              (480...8_192).contains(height),
              (24...240).contains(fps),
              width <= Int(UInt32.max), height <= Int(UInt32.max),
              let descriptorClass = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
              let displayClass = NSClassFromString("CGVirtualDisplay") as? NSObject.Type,
              let modeClass = NSClassFromString("CGVirtualDisplayMode") as? NSObject.Type,
              let settingsClass = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type
        else { return nil }

        let descriptor = descriptorClass.init()

        let pixelWidth = UInt32(width)
        let pixelHeight = UInt32(height)
        let refreshRate = Double(fps)

        // Chromium's CoreGraphics runtime declarations use an sRGB color space.
        // Device dimensions at 96 ppi provide a predictable, non-Retina scale.
        let millimeters = CGSize(width: Double(width) * 25.4 / 96,
                                 height: Double(height) * 25.4 / 96)
        let displayName = name as NSString
        let queue = DispatchQueue.global(qos: .userInteractive) as AnyObject

        guard Self.setObject(displayName, on: descriptor, selector: "setName:"),
              Self.setObject(queue, on: descriptor, selector: "setQueue:"),
              Self.setUInt32(pixelWidth, on: descriptor, selector: "setMaxPixelsWide:"),
              Self.setUInt32(pixelHeight, on: descriptor, selector: "setMaxPixelsHigh:"),
              Self.setUInt32(serial, on: descriptor, selector: "setSerialNum:"),
              Self.setUInt32(505, on: descriptor, selector: "setVendorID:"),
              Self.setUInt32(0, on: descriptor, selector: "setProductID:"),
              Self.setCGSize(millimeters, on: descriptor, selector: "setSizeInMillimeters:"),
              Self.setCGPoint(CGPoint(x: 0.3125, y: 0.3291), on: descriptor, selector: "setWhitePoint:"),
              Self.setCGPoint(CGPoint(x: 0.1494, y: 0.0557), on: descriptor, selector: "setBluePrimary:"),
              Self.setCGPoint(CGPoint(x: 0.2559, y: 0.6983), on: descriptor, selector: "setGreenPrimary:"),
              Self.setCGPoint(CGPoint(x: 0.6797, y: 0.3203), on: descriptor, selector: "setRedPrimary:")
        else { return nil }
        if descriptor.responds(to: NSSelectorFromString("setSerialNumber:")) {
            guard Self.setUInt32(serial, on: descriptor, selector: "setSerialNumber:") else { return nil }
        }

        guard let mode = Self.initializeMode(
            modeClass,
            width: pixelWidth,
            height: pixelHeight,
            refreshRate: refreshRate
        ) else { return nil }
        let settings = settingsClass.init()
        guard Self.setUInt32(0, on: settings, selector: "setHiDPI:"),
              Self.setObject([mode] as NSArray, on: settings, selector: "setModes:")
        else { return nil }

        guard let display = Self.initializeDisplay(displayClass, descriptor: descriptor),
              Self.apply(settings, to: display),
              let displayID = Self.displayID(of: display), displayID != 0
        else { return nil }

        self.displayObject = display
        self.id = displayID
    }

    private static func selector(_ name: String) -> Selector {
        NSSelectorFromString(name)
    }

    private static func method(_ selector: Selector, on object: AnyObject) -> IMP? {
        guard let cls = object_getClass(object),
              let method = class_getInstanceMethod(cls, selector) else { return nil }
        return method_getImplementation(method)
    }

    private static func setObject(_ value: AnyObject, on object: AnyObject, selector name: String) -> Bool {
        let sel = selector(name)
        guard let imp = method(sel, on: object) else { return false }
        typealias Setter = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        unsafeBitCast(imp, to: Setter.self)(object, sel, value)
        return true
    }

    private static func setUInt32(_ value: UInt32, on object: AnyObject, selector name: String) -> Bool {
        let sel = selector(name)
        guard let imp = method(sel, on: object) else { return false }
        typealias Setter = @convention(c) (AnyObject, Selector, UInt32) -> Void
        unsafeBitCast(imp, to: Setter.self)(object, sel, value)
        return true
    }

    private static func setCGSize(_ value: CGSize, on object: AnyObject, selector name: String) -> Bool {
        let sel = selector(name)
        guard let imp = method(sel, on: object) else { return false }
        typealias Setter = @convention(c) (AnyObject, Selector, CGSize) -> Void
        unsafeBitCast(imp, to: Setter.self)(object, sel, value)
        return true
    }

    private static func setCGPoint(_ value: CGPoint, on object: AnyObject, selector name: String) -> Bool {
        let sel = selector(name)
        guard let imp = method(sel, on: object) else { return false }
        typealias Setter = @convention(c) (AnyObject, Selector, CGPoint) -> Void
        unsafeBitCast(imp, to: Setter.self)(object, sel, value)
        return true
    }

    private static func initializeMode(
        _ modeClass: NSObject.Type,
        width: UInt32,
        height: UInt32,
        refreshRate: Double
    ) -> NSObject? {
        guard let instance = class_createInstance(modeClass, 0) as? NSObject else { return nil }
        let sel = selector("initWithWidth:height:refreshRate:")
        guard let imp = method(sel, on: instance) else { return nil }
        typealias Initializer = @convention(c) (AnyObject, Selector, UInt32, UInt32, Double) -> Unmanaged<AnyObject>?
        // A raw IMP call bypasses Swift's init-family ownership transfer. Give
        // the initializer its own +1 while retaining the local ARC reference.
        _ = Unmanaged.passRetained(instance)
        return unsafeBitCast(imp, to: Initializer.self)(instance, sel, width, height, refreshRate)?.takeRetainedValue() as? NSObject
    }

    private static func initializeDisplay(_ displayClass: NSObject.Type, descriptor: NSObject) -> NSObject? {
        guard let instance = class_createInstance(displayClass, 0) as? NSObject else { return nil }
        let sel = selector("initWithDescriptor:")
        guard let imp = method(sel, on: instance) else { return nil }
        typealias Initializer = @convention(c) (AnyObject, Selector, AnyObject) -> Unmanaged<AnyObject>?
        // Match the init-family ownership contract for the returned object.
        _ = Unmanaged.passRetained(instance)
        return unsafeBitCast(imp, to: Initializer.self)(instance, sel, descriptor)?.takeRetainedValue() as? NSObject
    }

    private static func apply(_ settings: NSObject, to display: NSObject) -> Bool {
        let sel = selector("applySettings:")
        guard let imp = method(sel, on: display) else { return false }
        typealias Apply = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
        return unsafeBitCast(imp, to: Apply.self)(display, sel, settings)
    }

    private static func displayID(of display: NSObject) -> CGDirectDisplayID? {
        let sel = selector("displayID")
        guard let imp = method(sel, on: display) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> UInt32
        return unsafeBitCast(imp, to: Getter.self)(display, sel)
    }
}
