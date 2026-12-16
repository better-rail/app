//
//  TimeInformation.swift
//  BetterRailWidgetExtension
//
//  Created by Guy Tepper on 15/04/2023.
//

import SwiftUI
import WidgetKit

enum ViewPlacement: String {
  case dynamicIsland
  case lockScreen
}

struct TimeInformation: View {
  var vm: ActivityViewModel
  var delay: Int { vm.delay }
  var targetDate: Date {
    vm.statusEndDate
  }
  
  var placement: ViewPlacement = .lockScreen
  
  var staleInformation: some View {
    VStack(alignment: .trailing) {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        if (placement == .lockScreen) {
          Text(vm.status == .inTransit ? "arrive" : "depart")
            .font(vm.isEnglish ? .caption2 : .caption)
            .fontWeight(.light)
          
        }
        
        Text(WidgetEnvironment.time(targetDate))
          .font(.system(size: 24, weight: .heavy, design: .rounded))
      }.padding(.top, vm.delay != 0 ? 6 : 16)
      
      if (vm.delay != 0) {
        Text("\(String(vm.delay)) min delay")
          .font(.caption)
          .fontWeight(.semibold)
          .foregroundColor(.red)
      }
    }
  }
  
    var body: some View {
      if (vm.status == .arrived) {
        VStack(alignment: .trailing) {
          Text("ARRIVAL TIME").font(.caption)
          Text(WidgetEnvironment.time(targetDate)).font(.system(size: 18, weight: .bold, design: .rounded))
        }
      }
      else if (vm.isStale) {
        staleInformation
      } else {
        if (vm.status == .waitForTrain || vm.status == .inExchange) {
          VStack(alignment: .trailing) {
            if (vm.context.attributes.frequentPushesEnabled) {
              CountdownView(minutesLeft: vm.minutesLeft, delay: delay)
                .accessibilityLabel("time left depart")
            }

            if delay > 0 && placement == .dynamicIsland {
              // The island drops the scheduled time when both don't fit
              ViewThatFits(in: .horizontal) {
                departure(showsScheduled: true)
                departure(showsScheduled: false)
              }
            } else {
              departure(showsScheduled: true)
            }
          }
        }
        
        else {
          VStack(alignment: .trailing) {
            if (vm.context.attributes.frequentPushesEnabled) {
              CountdownView(minutesLeft: vm.minutesLeft, delay: delay)
                .accessibilityLabel("time left arrival")
            }
            
            HStack (spacing: 2) {
              Text("arrive").fontWeight(vm.isEnglish ? .light : .medium)
              // we don't have space for both original & updated times in the dynamic island
              if (delay == 0 || placement == .lockScreen && delay > 0) {
                Text(WidgetEnvironment.time(targetDate.addingTimeInterval(TimeInterval(-delay * 60)))).bold().strikethrough(delay > 0 ? true : false)
              }
              
              if (vm.delay != 0) {
                Text(WidgetEnvironment.time(targetDate)) .foregroundColor(Color(uiColor: .systemRed)).fontWeight(.heavy)
              }
            }.font(vm.isEnglish ? .caption2 : .caption)
          }
        }
      }
  }

  /// "Depart", the scheduled time (struck through when late) and the delayed one
  private func departure(showsScheduled: Bool) -> some View {
    HStack(alignment: .lastTextBaseline, spacing: vm.isRTL ? 4 : 2) {
      Text("depart")
        .fontWeight(vm.isRTL ? .regular : .light)
        .font(vm.isRTL ? .subheadline2 : .caption2)

      if showsScheduled {
        Text(WidgetEnvironment.time(targetDate.addingTimeInterval(TimeInterval(-delay * 60))))
          .bold()
          .strikethrough(delay > 0)
          .font(vm.isRTL ? .caption : .caption2)
      }

      if delay != 0 {
        Text(WidgetEnvironment.time(targetDate))
          .foregroundColor(Color(uiColor: .systemRed))
          .fontWeight(.heavy)
          .font(.caption)
      }
    }
    .fixedSize()
  }
}
