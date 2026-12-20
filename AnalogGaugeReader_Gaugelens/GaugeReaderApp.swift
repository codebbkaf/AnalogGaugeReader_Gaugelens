//
//  GaugeReaderApp.swift
//  AnalogGaugeReader_Gaugelens
//
//  Created by red on 2026/12/17.
//

import GaugeCore
import SwiftUI

@main
struct GaugeReaderApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .task(priority: .utility) { await TextFinder.warmUp() }
        }
    }
}
