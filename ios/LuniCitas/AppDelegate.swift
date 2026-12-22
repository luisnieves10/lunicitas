// LuniCitas para iPhone — arranque de la app y notificaciones.
// Licencia AGPL-3.0
import UIKit
import UserNotifications

@main
final class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    var window: UIWindow?
    private let web = WebViewController()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = web
        window?.makeKeyAndVisible()
        // La app se abrió tocando una notificación con la app cerrada
        if let aviso = launchOptions?[.remoteNotification] as? [AnyHashable: Any] {
            web.abrir(rutaDeAviso: aviso["url"] as? String)
        }
        return true
    }

    // MARK: Notificaciones (APNs)

    /// El portal pide avisos cuando el dueño ya entró: se pide permiso una sola vez y se registra el iPhone.
    func pedirAvisos() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { concedido, _ in
            guard concedido else { return }
            DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        web.registrarAvisos(token: token)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Sin avisos la app funciona igual; no se molesta al usuario.
    }

    // Aviso con la app abierta: se muestra igual arriba de la pantalla
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    // Tocar el aviso abre la agenda del día de esa cita
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        web.abrir(rutaDeAviso: response.notification.request.content.userInfo["url"] as? String)
        completionHandler()
    }
}
