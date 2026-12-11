//
//  AboutView.swift
//  Scorigami
//
//  Created by Paul Kelaita on 10/30/22.
//

import SwiftUI

struct AboutView: View {
  private var copyrightText: String {
    let year = Calendar(identifier: .gregorian).component(.year, from: Date())
    return "\u{00A9} 2022-\(year)"
  }

  private var versionText: String {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    return "Version \(version) (\(build))"
  }

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      VStack(spacing: 16) {
        ScrollView {
          VStack {
            Text("Welcome to\n").frame(alignment: .leading)
              .font(.system(size:24))
              .frame(height: 20)
            Image("scorigami_title")
              .resizable()
              .frame(width: 300, height: 50)
            Spacer(minLength: 0).frame(height: 20)
            Text("Scorigami, a term originally coined by sportswriter Jon Bois, refers to the final score of an NFL game that has never occurred.\n").frame(maxWidth: .infinity, alignment: .leading)
            Text("This app lets you browse every score combination and see which are Scorigamis (hint: tap the black cells). For those final scores that have occurred, you can see how many games ended in that score and when it last happened.\n").frame(maxWidth: .infinity, alignment: .leading)
            Text("You can also see detailed information of every game score by tapping on each score's \"View games\" button.\n").frame(maxWidth: .infinity, alignment: .leading)
            Text("Thank you to pro-football-reference.com who provided all the historical data.").frame(maxWidth: .infinity, alignment: .leading)
            Text("Live NFL scores provided by BALLDONTLIE.")
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.top, 8)
          }
          .foregroundColor(.white)
        }
        VStack(spacing: 4) {
          Link(destination: URL(string: "https://pomace.net/")!) {
            Text("Pomace Development Group, LLC")
              .underline()
              .foregroundColor(Color(red: 0.39, green: 0.71, blue: 0.96))
          }
          Text(copyrightText)
          Text(versionText)
        }
        .font(.footnote)
        .foregroundColor(.gray)
        .multilineTextAlignment(.center)
        .padding(.bottom, 4)
      }
      .padding(.horizontal, 10)
      .navigationTitle("About Scorigami")
    }
  }
}
