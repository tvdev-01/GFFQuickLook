//
//  ContentView.swift
//  GFFQuickLook
//
//  Created by Michael Costello on 06/12/2026.
//

import SwiftUI

struct ContentView: View {
    var body: some View {
        VStack {
            Image("gffIcon")
            VStack {
                Text("Garmin Fit File - Quick Look").bold().padding(.bottom, 4)
                Text("Registered Preview / Thumbnail Extensions")
            }
            .padding(8)

        }
        .padding()
    }
}

#Preview {
    ContentView()
}
