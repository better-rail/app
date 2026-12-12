import BetterRailKit
import Foundation

struct PopUpMessagesResult: Decodable, Sendable {
  var result: [PopUpMessage]
}

struct PopUpMessage: Decodable, Identifiable, Sendable {
  let id: Int
  let title: String
  let messageBody: String
}

/// Israel Railways' main page pop-up messages, through the Better Rail server's rail API proxy.
enum CriticalAlertsModel {
  static func fetchCriticalAlerts() async -> [PopUpMessage]? {
    let client = APIClient()
    let query = [
      URLQueryItem(name: "LanguageId", value: WatchLocale.language.railAPIName),
      URLQueryItem(name: "PageTypeId", value: "MainPage"),
    ]
    guard
      let request = try? client.makeRequest(
        method: "GET", path: "rail-api/common/api/v1/PopUpMessages/", query: query),
      let response = try? await client.send(request, as: PopUpMessagesResult.self)
    else { return nil }

    return response.result
      .map {
        PopUpMessage(id: $0.id, title: $0.title.htmlConvertedString, messageBody: $0.messageBody.htmlConvertedString)
      }
      .filter { !$0.title.isEmpty && !$0.messageBody.isEmpty }
  }
}
