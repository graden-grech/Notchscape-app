//
//  NotchShape.swift
//  Notchscape
//
// Created by Kai Azim on 2023-08-24.
// Original source: https://github.com/MrKai77/DynamicNotchKit
// Modified by Alexander on 2025-05-18.

import SwiftUI

struct NotchShape: Shape {
    private var topCornerRadius: CGFloat
    private var bottomCornerRadius: CGFloat
    private var detached: CGFloat
    private var revealRounding: CGFloat

    init(
        topCornerRadius: CGFloat? = nil,
        bottomCornerRadius: CGFloat? = nil,
        detached: CGFloat = 0,
        revealRounding: CGFloat = 0
    ) {
        self.topCornerRadius = topCornerRadius ?? 6
        self.bottomCornerRadius = bottomCornerRadius ?? 14
        self.detached = detached
        self.revealRounding = revealRounding
    }

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get {
            .init(
                .init(topCornerRadius, bottomCornerRadius),
                .init(detached, revealRounding)
            )
        }
        set {
            topCornerRadius = newValue.first.first
            bottomCornerRadius = newValue.first.second
            detached = newValue.second.first
            revealRounding = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let rounding = min(1, max(0, detached))
        let shoulder = topCornerRadius * (1 - rounding)
        let reveal = min(1, max(0, revealRounding))
        let bottomRadius = bottomCornerRadius + 5 * reveal
        let topEdgeInset = bottomRadius * rounding
        let topDepth = shoulder + topEdgeInset + 3 * reveal
        // At zero, two-thirds gives the exact original quadratic. As the
        // surface drops, extend the tangents into the top edge and sidewalls.
        let handle = 2 / CGFloat(3) + 0.09 * reveal
        let left = rect.minX + shoulder
        let right = rect.maxX - shoulder
        let topLeft = rect.minX + topEdgeInset
        let topRight = rect.maxX - topEdgeInset

        path.move(to: CGPoint(x: topLeft, y: rect.minY))
        path.addCurve(
            to: CGPoint(x: left, y: rect.minY + topDepth),
            control1: CGPoint(x: topLeft + (left - topLeft) * handle, y: rect.minY),
            control2: CGPoint(x: left, y: rect.minY + topDepth * (1 - handle))
        )
        path.addLine(to: CGPoint(x: left, y: rect.maxY - bottomRadius))
        path.addCurve(
            to: CGPoint(x: left + bottomRadius, y: rect.maxY),
            control1: CGPoint(x: left, y: rect.maxY - bottomRadius * (1 - handle)),
            control2: CGPoint(x: left + bottomRadius * (1 - handle), y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: right - bottomRadius, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: right, y: rect.maxY - bottomRadius),
            control1: CGPoint(x: right - bottomRadius * (1 - handle), y: rect.maxY),
            control2: CGPoint(x: right, y: rect.maxY - bottomRadius * (1 - handle))
        )
        path.addLine(to: CGPoint(x: right, y: rect.minY + topDepth))
        path.addCurve(
            to: CGPoint(x: topRight, y: rect.minY),
            control1: CGPoint(x: right, y: rect.minY + topDepth * (1 - handle)),
            control2: CGPoint(x: topRight + (right - topRight) * handle, y: rect.minY)
        )
        path.closeSubpath()

        return path
    }
}

#Preview {
    NotchShape(topCornerRadius: 6, bottomCornerRadius: 14)
        .frame(width: 200, height: 32)
        .padding(10)
}
