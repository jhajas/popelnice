//
//  Helpers.swift
//  popelnice
//
//  Created by Josef Hajas on 2025-04-25.
//


import SwiftUI

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF)*17, (int & 0xF)*17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

extension PopelniceFeature {
    func timestamp(at index: Int) -> String {
        switch index {
        case 0: return timestamp_svozu_1
        case 1: return timestamp_svozu_2
        case 2: return timestamp_svozu_3
        case 3: return timestamp_svozu_4
        case 4: return timestamp_svozu_5
        case 5: return timestamp_svozu_6
        case 6: return timestamp_svozu_7
        default: return ""
        }
    }
}