import SwiftUI
import SustitutoSeguroCore

@main
struct SustitutoSeguroApp: App {
    @State private var catalogo = Catalogo()
    @State private var almacen = Capturas.activo ? Capturas.almacen() : Almacen()
    @State private var cuenta = Cuenta()

    var body: some Scene {
        WindowGroup {
            Raiz()
                .environment(catalogo)
                .environment(almacen)
                .environment(cuenta)
                .task {
                    cuenta.vincular(almacen)
                    await catalogo.cargar()
                    Capturas.preparar(almacen, catalogo)
                }
        }
    }
}

enum Pestana: Hashable { case inicio, rutina, entrenar, progreso, mas }

/// Las cinco secciones de la app, las mismas de la página: Inicio, Mi rutina, Entrenar,
/// Progreso y Más (cuenta, sustituir, nuevo ejercicio, aportes y cómo funciona). El modelo y
/// las recomendaciones se cargan una vez al abrir; mientras tanto se muestra un indicador.
struct Raiz: View {
    @Environment(Catalogo.self) private var catalogo
    @Environment(Almacen.self) private var almacen
    @Environment(Cuenta.self) private var cuenta
    @Environment(\.scenePhase) private var fase
    @State private var pestana: Pestana = Capturas.pestana

    var body: some View {
        if let error = catalogo.error {
            ContentUnavailableView("No se pudieron cargar los datos", systemImage: "exclamationmark.triangle",
                                   description: Text(error))
        } else if catalogo.recomendador == nil || catalogo.perfilador == nil || catalogo.generador == nil {
            ProgressView("Cargando el modelo…")
        } else {
            TabView(selection: $pestana) {
                NavigationStack { InicioView { pestana = $0 } }
                    .tabItem { Label("Inicio", systemImage: "house") }.tag(Pestana.inicio)
                NavigationStack { RutinaView() }
                    .tabItem { Label("Mi rutina", systemImage: "list.bullet.clipboard") }.tag(Pestana.rutina)
                NavigationStack { EntrenarView() }
                    .tabItem { Label("Entrenar", systemImage: "figure.strengthtraining.traditional") }.tag(Pestana.entrenar)
                NavigationStack { ProgresoView() }
                    .tabItem { Label("Progreso", systemImage: "chart.xyaxis.line") }.tag(Pestana.progreso)
                NavigationStack { MasView() }
                    .tabItem { Label("Más", systemImage: "ellipsis.circle") }.tag(Pestana.mas)
            }
            .tint(.teal)
            .onChange(of: fase) { _, nueva in
                // Al volver a la app se baja lo nuevo de la cuenta (por ejemplo, una sesión de la web)
                if nueva == .active && cuenta.conectada { Task { await cuenta.actualizar() } }
            }
            .onAppear { almacen.nombres = Dictionary(catalogo.recomendador!.ejercicios.map { ($0.id, catalogo.nombre($0.id)) }, uniquingKeysWith: { a, _ in a }) }
        }
    }
}

/// Modo capturas (solo para las fotos del README): `-capturas` usa datos de ejemplo en un
/// archivo temporal, sin tocar los de la persona; `-pestana rutina|entrenar|progreso|mas`
/// abre esa pestaña, `-encurso` deja una sesión a medias y `-abrir cuenta|como` abre esa
/// pantalla dentro de «Más». Lo usa `.github/workflows/capturas.yml`.
enum Capturas {
    static let activo = ProcessInfo.processInfo.arguments.contains("-capturas")
    private static let ajustes = UserDefaults.standard

    static var pestana: Pestana {
        guard activo else { return .inicio }
        switch ajustes.string(forKey: "pestana") {
        case "rutina": return .rutina
        case "entrenar": return .entrenar
        case "progreso": return .progreso
        case "mas": return .mas
        default: return .inicio
        }
    }

    static var abrir: String? { activo ? ajustes.string(forKey: "abrir") : nil }

    static func almacen() -> Almacen {
        let url = FileManager.default.temporaryDirectory.appending(path: "capturas.json")
        try? FileManager.default.removeItem(at: url)
        return Almacen(archivo: url)
    }

    @MainActor
    static func preparar(_ almacen: Almacen, _ catalogo: Catalogo) {
        guard activo, let g = catalogo.generador else { return }
        let p = Perfil(edad: 24, peso: 78, altura: 176, deporte: "futbol", nivel: "intermedio", objetivo: "musculo",
                       dias: 4, minutos: 60, equipo: ["pesas", "gym"], lesiones: ["rodilla"])
        let r = g.generar(p, hoy: Fechas.iso())
        var c = Almacen.Contenido()
        c.perfil = p
        c.rutina = r
        let hace = [33, 31, 28, 26, 24, 21, 19, 17, 14, 12, 10, 7, 5, 3]
        let dolor = [5, 5, 4, 5, 4, 4, 3, 4, 3, 3, 2, 3, 2, 2]
        for (n, dias) in hace.enumerated() where !r.dias.isEmpty {
            let fecha = Fechas.iso(Calendar.current.date(byAdding: .day, value: -dias, to: Date())!)
            let d = n % r.dias.count
            let dia = r.dias[d]
            let ejercicios = dia.ejercicios.enumerated().map { k, e in
                EjercicioHecho(id: e.id, series: (0..<e.series).map { _ in
                    SerieHecha(kg: e.iso ? nil : Double(12 + 6 * (k % 4)) + 1.25 * Double(n / r.dias.count * 2), reps: e.iso ? 40 : 10)
                })
            }
            c.entrenamientos.append(Sesion(fecha: fecha, dia: d, titulo: dia.titulo, minutos: 50 + 5 * (n % 3),
                                           esfuerzo: 6 + n % 3, dolor: ["rodilla": dolor[n]], ejercicios: ejercicios))
        }
        c.pesos = [(30, 79.6), (23, 79.1), (16, 78.8), (9, 78.3), (2, 78.0)].map {
            Pesaje(fecha: Fechas.iso(Calendar.current.date(byAdding: .day, value: -$0.0, to: Date())!), kg: $0.1)
        }
        if ProcessInfo.processInfo.arguments.contains("-encurso"), !r.dias.isEmpty {
            var s = EnCurso(rutina: r, dia: Progreso.diaSugerido(c.entrenamientos, dias: r.dias.count), sesiones: c.entrenamientos,
                            inicio: Date().addingTimeInterval(-14 * 60))
            for k in s.ejercicios[0].series.indices { s.ejercicios[0].series[k].hecho = true }
            if s.ejercicios.count > 1 { s.ejercicios[1].series[0].hecho = true }
            c.enCurso = s
        }
        almacen.contenido = c
    }
}
