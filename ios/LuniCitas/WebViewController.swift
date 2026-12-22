// LuniCitas para iPhone — pantalla principal: la agenda y las reservas de lunicitas.com,
// con funciones del iPhone (avisos de citas nuevas, imprimir o guardar PDF, compartir,
// abrir WhatsApp, llamadas y mapas, y fotos desde la cámara o la galería).
// Licencia AGPL-3.0
import UIKit
import WebKit
import SafariServices

final class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    static let dominio = "lunicitas.com"
    static let inicio = URL(string: "https://lunicitas.com/app")!

    private var web: WKWebView!
    private let barra = UIProgressView(progressViewStyle: .bar)
    private let sinConexion = UIView()
    private var observacion: NSKeyValueObservation?
    private var tokenAvisos: String?
    private var pendiente: URL?
    private let tienda = Tienda()
    private let morado = UIColor(red: 123 / 255, green: 92 / 255, blue: 1, alpha: 1)
    private let fondo = UIColor(red: 247 / 255, green: 247 / 255, blue: 251 / 255, alpha: 1)

    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = fondo

        let ajustes = WKWebViewConfiguration()
        ajustes.websiteDataStore = .default()               // la sesión y los datos se guardan entre aperturas
        ajustes.allowsInlineMediaPlayback = true
        ajustes.applicationNameForUserAgent = "Version/18.0 Mobile/15E148 Safari/604.1 LuniCitasIOS/1"
        let control = WKUserContentController()
        control.add(WeakHandler(self), name: "lunicitas")
        // window.print() (guardar el análisis en PDF) usa la impresión del iPhone
        control.addUserScript(WKUserScript(source: "window.print=function(){window.webkit.messageHandlers.lunicitas.postMessage({tipo:'imprimir'})};",
                                           injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        ajustes.userContentController = control

        web = WKWebView(frame: .zero, configuration: ajustes)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = fondo
        web.scrollView.backgroundColor = fondo
        web.scrollView.contentInsetAdjustmentBehavior = .never
        let refrescar = UIRefreshControl()
        refrescar.addTarget(self, action: #selector(recargar(_:)), for: .valueChanged)
        web.scrollView.refreshControl = refrescar

        web.translatesAutoresizingMaskIntoConstraints = false
        barra.translatesAutoresizingMaskIntoConstraints = false
        barra.progressTintColor = morado
        barra.trackTintColor = .clear
        view.addSubview(web)
        view.addSubview(barra)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            barra.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            barra.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            barra.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        observacion = web.observe(\.estimatedProgress, options: [.new]) { [weak self] w, _ in
            self?.barra.progress = Float(w.estimatedProgress)
            self?.barra.isHidden = w.estimatedProgress >= 1
        }
        prepararSinConexion()
        prepararTienda()

        // Abre la última página usada (su agenda o la barbería donde reserva); si no, la bienvenida
        var destino = WebViewController.inicio
        if let s = UserDefaults.standard.string(forKey: "ultima"), let u = URL(string: s), esNuestro(u) { destino = u }
        if let p = pendiente { destino = p; pendiente = nil }
        web.load(URLRequest(url: destino))
    }

    // MARK: Navegación

    private func esNuestro(_ u: URL) -> Bool {
        guard let h = u.host?.lowercased(), u.scheme == "https" else { return false }
        return h == WebViewController.dominio || h == "www." + WebViewController.dominio
    }

    /// Descargas (Excel, cita para el calendario) se abren en Safari dentro de la app, que sabe guardarlas.
    private func esDescarga(_ u: URL) -> Bool {
        u.path.hasSuffix("calendario.php") || u.path.hasSuffix(".ics") || (u.query ?? "").contains("export=")
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = action.request.url else { return decisionHandler(.cancel) }
        let esquema = (u.scheme ?? "").lowercased()
        if ["about", "blob", "data"].contains(esquema) { return decisionHandler(.allow) }
        if esquema == "http" || esquema == "https" {
            if esNuestro(u) && !esDescarga(u) {
                if action.targetFrame == nil { webView.load(action.request); return decisionHandler(.cancel) }
                return decisionHandler(.allow)
            }
            // WhatsApp, Google Maps y otros sitios: su app o Safari
            if let h = u.host, ["wa.me", "api.whatsapp.com", "maps.apple.com", "maps.google.com"].contains(h) {
                UIApplication.shared.open(u)
            } else {
                present(SFSafariViewController(url: u), animated: true)
            }
            return decisionHandler(.cancel)
        }
        // tel:, mailto:, sms:, whatsapp:, maps:
        UIApplication.shared.open(u)
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        sinConexion.isHidden = true
        web.scrollView.refreshControl?.endRefreshing()
        if let u = webView.url, esNuestro(u), !u.path.hasSuffix("registro.php") {
            UserDefaults.standard.set(u.absoluteString, forKey: "ultima")
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fallo(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fallo(error) }

    private func fallo(_ error: Error) {
        web.scrollView.refreshControl?.endRefreshing()
        let e = error as NSError
        if e.code == NSURLErrorCancelled || e.domain == "WebKitErrorDomain" { return }
        sinConexion.isHidden = false
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    @objc private func recargar(_ sender: Any?) {
        sinConexion.isHidden = true
        if web.url == nil { web.load(URLRequest(url: WebViewController.inicio)) } else { web.reload() }
    }

    /// Abre la página de un aviso (por ejemplo "admin.php?v=dia&fecha=2026-12-22").
    func abrir(rutaDeAviso ruta: String?) {
        guard let ruta = ruta, !ruta.isEmpty,
              let u = URL(string: ruta, relativeTo: URL(string: "https://lunicitas.com/"))?.absoluteURL, esNuestro(u) else { return }
        if web == nil { pendiente = u } else { web.load(URLRequest(url: u)) }
    }

    // MARK: Mensajes desde la página

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let datos = message.body as? [String: Any], let tipo = datos["tipo"] as? String,
              let origen = message.frameInfo.request.url, esNuestro(origen) else { return }
        switch tipo {
        case "avisos":
            if let t = tokenAvisos { enviarToken(t) } else { (UIApplication.shared.delegate as? AppDelegate)?.pedirAvisos() }
        case "imprimir":
            let imp = UIPrintInteractionController.shared
            let info = UIPrintInfo(dictionary: nil)
            info.outputType = .general
            info.jobName = web.title ?? "LuniCitas"
            imp.printInfo = info
            imp.printFormatter = web.viewPrintFormatter()
            imp.present(animated: true)
        case "compartir":
            guard let texto = datos["texto"] as? String else { return }
            let hoja = UIActivityViewController(activityItems: [texto], applicationActivities: nil)
            hoja.popoverPresentationController?.sourceView = view
            present(hoja, animated: true)
        case "apple_info":
            Task { let i = await tienda.info(); if !i.isEmpty { llamar("window.lcAppleInfo && window.lcAppleInfo(i)", ["i": i]) } }
        case "apple_comprar":
            let token = datos["token"] as? String ?? ""
            Task { await tienda.comprar(token: token) }
        case "apple_restaurar":
            Task { await tienda.restaurar() }
        case "apple_gestionar":
            Task { await tienda.gestionar(desde: self) }
        default: break
        }
    }

    // MARK: Suscripción con Apple

    private func prepararTienda() {
        tienda.entregar = { [weak self] jws, restaurada in
            guard let web = self?.web else { return false }
            let r = try? await web.callAsyncJavaScript(
                "return window.lcAppleCompra ? await window.lcAppleCompra(jws, restaurada) : false",
                arguments: ["jws": jws, "restaurada": restaurada], contentWorld: .page)
            return (r as? Bool) ?? ((r as? NSNumber)?.boolValue ?? false)
        }
        tienda.avisar = { [weak self] texto, error in
            self?.llamar("window.lcAppleMensaje && window.lcAppleMensaje(t, e)", ["t": texto, "e": error])
        }
    }

    private func llamar(_ codigo: String, _ args: [String: Any]) {
        web?.callAsyncJavaScript(codigo, arguments: args, in: nil, in: .page, completionHandler: nil)
    }

    func registrarAvisos(token: String) {
        tokenAvisos = token
        enviarToken(token)
    }

    private func enviarToken(_ token: String) {
        #if DEBUG
        let entorno = "desarrollo"
        #else
        let entorno = "produccion"
        #endif
        let js = "window.lcRegistrarAvisos && window.lcRegistrarAvisos('\(token)','\(entorno)')"
        web?.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: Ventanas de la página (confirmar, avisos, preguntas)

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = navigationAction.request.url {
            if esNuestro(u) && !esDescarga(u) { webView.load(navigationAction.request) }
            else if u.scheme == "https" || u.scheme == "http" { present(SFSafariViewController(url: u), animated: true) }
            else { UIApplication.shared.open(u) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: NSLocalizedString("aceptar", comment: ""), style: .default) { _ in completionHandler() })
        mostrar(a) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: NSLocalizedString("cancelar", comment: ""), style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: NSLocalizedString("aceptar", comment: ""), style: .default) { _ in completionHandler(true) })
        mostrar(a) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: NSLocalizedString("cancelar", comment: ""), style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: NSLocalizedString("aceptar", comment: ""), style: .default) { _ in completionHandler(a.textFields?.first?.text) })
        mostrar(a) { completionHandler(nil) }
    }

    /// Si ya hay otra ventana abierta, responde enseguida para que la página no se quede esperando.
    private func mostrar(_ alerta: UIAlertController, siNoSePuede: () -> Void) {
        guard presentedViewController == nil, view.window != nil else { return siNoSePuede() }
        present(alerta, animated: true)
    }

    // MARK: Sin conexión

    private func prepararSinConexion() {
        sinConexion.backgroundColor = fondo
        sinConexion.isHidden = true
        sinConexion.translatesAutoresizingMaskIntoConstraints = false
        let icono = UIImageView(image: UIImage(systemName: "wifi.slash"))
        icono.tintColor = morado
        icono.contentMode = .scaleAspectFit
        let titulo = UILabel()
        titulo.text = NSLocalizedString("sin_conexion_titulo", comment: "")
        titulo.font = .preferredFont(forTextStyle: .title2)
        titulo.adjustsFontForContentSizeCategory = true
        titulo.textAlignment = .center
        titulo.numberOfLines = 0
        let texto = UILabel()
        texto.text = NSLocalizedString("sin_conexion_texto", comment: "")
        texto.font = .preferredFont(forTextStyle: .body)
        texto.adjustsFontForContentSizeCategory = true
        texto.textColor = .secondaryLabel
        texto.textAlignment = .center
        texto.numberOfLines = 0
        var conf = UIButton.Configuration.filled()
        conf.title = NSLocalizedString("reintentar", comment: "")
        conf.baseBackgroundColor = morado
        conf.cornerStyle = .large
        let boton = UIButton(configuration: conf, primaryAction: UIAction { [weak self] _ in self?.recargar(nil) })
        let pila = UIStackView(arrangedSubviews: [icono, titulo, texto, boton])
        pila.axis = .vertical
        pila.spacing = 14
        pila.alignment = .center
        pila.translatesAutoresizingMaskIntoConstraints = false
        sinConexion.addSubview(pila)
        view.addSubview(sinConexion)
        NSLayoutConstraint.activate([
            sinConexion.topAnchor.constraint(equalTo: view.topAnchor),
            sinConexion.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sinConexion.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sinConexion.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            icono.heightAnchor.constraint(equalToConstant: 48),
            icono.widthAnchor.constraint(equalToConstant: 48),
            pila.centerYAnchor.constraint(equalTo: sinConexion.centerYAnchor),
            pila.leadingAnchor.constraint(equalTo: sinConexion.leadingAnchor, constant: 32),
            pila.trailingAnchor.constraint(equalTo: sinConexion.trailingAnchor, constant: -32),
        ])
    }
}

/// Evita que el controlador de mensajes de la página retenga la pantalla para siempre.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var destino: WKScriptMessageHandler?
    init(_ destino: WKScriptMessageHandler) { self.destino = destino }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        destino?.userContentController(c, didReceive: m)
    }
}
