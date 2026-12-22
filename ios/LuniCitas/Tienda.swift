// LuniCitas para iPhone — suscripción LuniCitas Pro con compras dentro de la app (StoreKit 2).
// La app solo compra y entrega la transacción firmada por Apple a la página; el servidor la verifica
// (cadena de certificados de Apple) y activa el plan. Las renovaciones y cancelaciones llegan también
// al servidor por las notificaciones del App Store (apple.php), aunque la app esté cerrada.
// Licencia AGPL-3.0
import StoreKit
import UIKit

@MainActor
final class Tienda {
    static let producto = "com.lunicitas.app.pro.mensual"

    /// Entrega a la página una transacción firmada (JWS). Devuelve true si el servidor la aceptó.
    var entregar: ((_ jws: String, _ restaurada: Bool) async -> Bool)?
    /// Muestra un mensaje en la página (texto, ¿es error?).
    var avisar: ((_ texto: String, _ error: Bool) -> Void)?

    private var escucha: Task<Void, Never>?

    init() {
        // Renovaciones, compras aprobadas por un padre o pendientes que terminan más tarde
        escucha = Task { [weak self] in
            for await resultado in Transaction.updates {
                await self?.procesar(resultado, restaurada: false)
            }
        }
    }

    deinit { escucha?.cancel() }

    private func cargar() async -> Product? {
        (try? await Product.products(for: [Tienda.producto]))?.first
    }

    /// Precio en la moneda de la tienda del usuario y, si le toca, la oferta de prueba.
    func info() async -> [String: String] {
        guard let p = await cargar() else { return [:] }
        var r = ["precio": p.displayPrice]
        let elegible = await p.subscription?.isEligibleForIntroOffer ?? false
        if elegible, let intro = p.subscription?.introductoryOffer, intro.paymentMode == .freeTrial {
            r["oferta"] = String(format: NSLocalizedString("oferta_prueba", comment: ""), Tienda.periodo(intro.period))
        }
        return r
    }

    func comprar(token: String) async {
        guard let p = await cargar() else { avisar?(NSLocalizedString("tienda_no_disponible", comment: ""), true); return }
        var opciones: Set<Product.PurchaseOption> = []
        if let u = UUID(uuidString: token) { opciones.insert(.appAccountToken(u)) }
        do {
            switch try await p.purchase(options: opciones) {
            case .success(let resultado): await procesar(resultado, restaurada: false)
            case .pending: avisar?(NSLocalizedString("compra_pendiente", comment: ""), false)
            case .userCancelled: avisar?("", false)
            @unknown default: break
            }
        } catch {
            avisar?(NSLocalizedString("compra_error", comment: "") + " " + error.localizedDescription, true)
        }
    }

    /// Restaurar compras: sincroniza con el App Store y entrega la suscripción vigente, si hay.
    func restaurar() async {
        try? await AppStore.sync()
        var encontrada = false
        for await resultado in Transaction.currentEntitlements {
            if case .verified(let t) = resultado, t.productID == Tienda.producto {
                encontrada = true
                await procesar(resultado, restaurada: true)
            }
        }
        if !encontrada { avisar?(NSLocalizedString("sin_compras", comment: ""), true) }
    }

    func gestionar(desde vista: UIViewController) async {
        guard let escena = vista.view.window?.windowScene else { return }
        try? await AppStore.showManageSubscriptions(in: escena)
    }

    private func procesar(_ resultado: VerificationResult<Transaction>, restaurada: Bool) async {
        guard case .verified(let t) = resultado else {
            avisar?(NSLocalizedString("compra_no_verificada", comment: ""), true); return
        }
        // La transacción se cierra solo cuando el servidor la guardó; si falla, StoreKit la vuelve a entregar.
        if let entregar = entregar, await entregar(resultado.jwsRepresentation, restaurada) {
            await t.finish()
        } else if t.revocationDate != nil || (t.expirationDate ?? .distantFuture) < Date() {
            await t.finish()
        }
    }

    private static func periodo(_ p: Product.SubscriptionPeriod) -> String {
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        var c = DateComponents()
        switch p.unit {
        case .day: c.day = p.value
        case .week: c.day = 7 * p.value
        case .month: c.month = p.value
        case .year: c.year = p.value
        @unknown default: c.day = p.value
        }
        return f.string(from: c) ?? ""
    }
}
