//
//  drop.swift
//  Notchscape
//
//  Created by Harsh Vardhan  Goswami  on  04/08/24.
//

import Foundation
import SwiftUI


/// Shared springs for interaction feedback, navigation and panel movement.
enum NotchscapeMotion {
    static var feedback: Animation { .snappy(duration: 0.17, extraBounce: 0) }
    static var selection: Animation { .smooth(duration: 0.23) }
    static var navigation: Animation { .smooth(duration: 0.27) }
    static var activity: Animation { .smooth(duration: 0.28) }

    static func surface(open: Bool) -> Animation {
        .smooth(duration: open ? 0.34 : 0.28)
    }

    static var pointerTracking: Animation {
        .interactiveSpring(response: 0.16, dampingFraction: 0.92, blendDuration: 0.08)
    }
}
