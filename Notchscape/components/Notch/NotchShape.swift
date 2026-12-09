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

    init(
        topCornerRadius: CGFloat? = nil,
        bottomCornerRadius: CGFloat? = nil,
        detached: CGFloat = 0
    ) {
        self.topCornerRadius = topCornerRadius ?? 6
        self.bottomCornerRadius = bottomCornerRadius ?? 14
        self.detached = detached
    }

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get {
            .init(
                .init(topCornerRadius, bottomCornerRadius),
                detached
            )
        }
        set {
            topCornerRadius = newValue.first.first
            bottomCornerRadius = newValue.first.second
            detached = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let rounding = min(1, max(0, detached))
        let shoulder = topCornerRadius * (1 - rounding)
        let topEdgeInset = bottomCornerRadius * rounding
        let topDepth = shoulder + topEdgeInset

        path.move(
            to: CGPoint(
                x: rect.minX + topEdgeInset,
                y: rect.minY
            )
        )

        path.addQuadCurve(
            to: CGPoint(
                x: rect.minX + shoulder,
                y: rect.minY + topDepth
            ),
            control: CGPoint(
                x: rect.minX + shoulder,
                y: rect.minY
            )
        )

        path.addLine(
            to: CGPoint(
                x: rect.minX + shoulder,
                y: rect.maxY - bottomCornerRadius
            )
        )

        path.addQuadCurve(
            to: CGPoint(
                x: rect.minX + shoulder + bottomCornerRadius,
                y: rect.maxY
            ),
            control: CGPoint(
                x: rect.minX + shoulder,
                y: rect.maxY
            )
        )

        path.addLine(
            to: CGPoint(
                x: rect.maxX - shoulder - bottomCornerRadius,
                y: rect.maxY
            )
        )

        path.addQuadCurve(
            to: CGPoint(
                x: rect.maxX - shoulder,
                y: rect.maxY - bottomCornerRadius
            ),
            control: CGPoint(
                x: rect.maxX - shoulder,
                y: rect.maxY
            )
        )

        path.addLine(
            to: CGPoint(
                x: rect.maxX - shoulder,
                y: rect.minY + topDepth
            )
        )

        path.addQuadCurve(
            to: CGPoint(
                x: rect.maxX - topEdgeInset,
                y: rect.minY
            ),
            control: CGPoint(
                x: rect.maxX - shoulder,
                y: rect.minY
            )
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
