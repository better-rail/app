import SwiftUI

struct TrainExchangeListItem: View {
  let stationName: String
  let time: Date
  let delay: Int
  let arrivalPlatform: Int
  let departurePlatform: Int
  
  var body: some View {
    VStack(alignment: .leading) {
      HStack(alignment: .center) {
        Image(systemName: "arrow.forward.circle.fill")
        Text("change").fontWeight(.semibold)
      }.foregroundColor(.accentColor)

      
      VStack(alignment: .leading) {
        HStack {
          Text(WatchLocale.time(time, delay: delay))
            .font(Font.custom("Heebo", size: 16))
            .fontWeight(.bold)
          
          if delay > 0 {
            Text(WatchLocale.time(time))
              .strikethrough()
              .fontWeight(.bold)
              .foregroundColor(.gray)
              .font(Font.custom("Heebo", size: 12))
          }
        }
        
        Text(stationName).font(Font.custom("Heebo", size: 18)).fontWeight(.medium)
        
        HStack {
          Image(systemName: "exclamationmark.circle.fill").foregroundColor(.orange)
          if (arrivalPlatform == departurePlatform) {
            Text("stay-at \(String(departurePlatform))")
          } else {
            Text("move-to \(String(departurePlatform))")
          }
        }
      }
      
    }.font(Font.custom("Heebo", size: 14))
     .foregroundColor(.black)
     .listRowBackground(Color.white.cornerRadius(5))
  }
}

