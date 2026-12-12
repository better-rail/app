import Foundation

extension String {
  var htmlConvertedString: String {
    self
      .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression, range: nil)
      .removingHTMLEntities()
  }
}
