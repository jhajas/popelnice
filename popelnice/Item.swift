//
//  Item.swift
//  popelnice
//
//  Created by Josef Hajas on 2025-04-25.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}
