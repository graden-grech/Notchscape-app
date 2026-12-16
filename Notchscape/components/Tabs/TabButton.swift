//
//  TabButton.swift
//  Notchscape
//
//  Created by Hugo Persson on 2024-08-24.
//

import SwiftUI

struct TabButton: View {
    let label: String
    let icon: String
    let selected: Bool
    let onClick: () -> Void
    var width: CGFloat = 30
    var height: CGFloat = 28
    
    var body: some View {
        Button(action: onClick) {
            Image(systemName: icon)
                .frame(width: width, height: height)
                .contentShape(Rectangle())
        }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#Preview {
    TabButton(label: "Home", icon: "tray.fill", selected: true) {
        print("Tapped")
    }
}
