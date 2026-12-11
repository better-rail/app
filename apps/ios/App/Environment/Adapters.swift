import BetterRailKit
import BetterRailUI
import Foundation
import StoreKit

/// The arrival alarm's view of the live ride store. Writes before the store loads are dropped, as nothing can be
/// written then.
@MainActor
final class LiveRideAlarmAdapter: ArrivalAlarmRideStore {
    private let store: LiveRideStore

    init(store: LiveRideStore) {
        self.store = store
    }

    var arrivalAlarmRide: ArrivalAlarmRideState {
        get { store.ride.arrivalAlarmRide }
        set { try? store.update { $0.arrivalAlarmRide = newValue } }
    }
}

/// `ride.alarmStop`, `ride.alarmTitle`, `ride.alarmTitleTransfer` with the station's name in the app's language
struct AlarmTexts: ArrivalAlarmTexts {
    let stations: Stations

    func stopText() -> String { Localized.string("ride.alarmStop") }

    func stopTitle(stationId: Int, isTransfer: Bool) -> String {
        let name = stations.name(of: stationId, in: AppLanguage(locale: .current)) ?? ""
        return Localized.string(isTransfer ? "ride.alarmTitleTransfer" : "ride.alarmTitle", name)
    }
}

/// StoreKit 2 for the tip jar (react-native-iap's `fetchProducts`, `finishTransaction`, `getPendingTransactionsIOS`)
struct StoreKitTipStore: TipStore {
    func product(id: String) async throws -> TipProduct? {
        guard let product = try await Product.products(for: [id]).first else { return nil }
        return TipProduct(
            id: product.id, title: product.displayName,
            price: NSDecimalNumber(decimal: product.price).doubleValue,
            currency: product.priceFormatStyle.currencyCode)
    }

    func finish(_ purchase: TipPurchase) async throws {
        for await result in Transaction.unfinished {
            if case .verified(let transaction) = result, String(transaction.id) == purchase.transactionId {
                await transaction.finish()
                return
            }
        }
    }

    func unfinishedPurchases() async throws -> [TipPurchase] {
        var purchases: [TipPurchase] = []
        for await result in Transaction.unfinished {
            if case .verified(let transaction) = result { purchases.append(TipPurchase(transaction)) }
        }
        return purchases
    }
}

extension TipPurchase {
    init(_ transaction: Transaction) {
        self.init(transactionId: String(transaction.id), productId: transaction.productID)
    }
}
