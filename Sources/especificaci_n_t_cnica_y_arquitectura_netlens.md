# Especificación Técnica y Arquitectura: NetLens (Inspector y Mocking de Red Nativo para iOS)

**Nombre del paquete:** `NetLens`
**Plataforma:** iOS 17.0+ *(ADR-001)*
**Distribución:** Swift Package Manager (SPM) — Open source, licencia Apache 2.0 *(ADR-009)*
**Stack Tecnológico:** Swift 6 (`swift-tools-version: 6.3`, Strict Concurrency), `Foundation` (`URLProtocol`), `UIKit` (`UIWindow` dedicada), `SwiftUI` + `Observation` (`@Observable`). Sin dependencias de terceros; pruebas con Swift Testing *(ADR-007)*.

> **Contexto en Linear:** proyecto **NetLens** (equipo Idevart) — issue raíz `IDE-903` y documento *Architecture Decision Records — NetLens*. Las decisiones de la sección 8 prevalecen sobre cualquier texto anterior de este documento.

---

## 1. Definición de la Problemática

Durante el desarrollo, depuración y pruebas (QA) de aplicaciones móviles en iOS, los equipos enfrentan fricciones críticas al inspeccionar y manipular el tráfico de red (`HTTP`/`HTTPS`):

1. **Dependencia de herramientas de escritorio (Proxies externos):** Herramientas como Charles Proxy o Proxyman requieren configurar certificados SSL en el dispositivo, compartir la misma red Wi-Fi, lidiar con *SSL Pinning* y estar atado a una computadora. Esto vuelve inviable depurar problemas en movimiento, en redes celulares o durante sesiones rápidas de QA.
2. **Limitaciones de las librerías *In-App* actuales:**
   * **Wormholy:** Es fácil de integrar, pero su interfaz es limitada, depende del gesto *shake* (incómodo en simuladores y dispositivos físicos), carece de actualizaciones activas y es estrictamente de **solo lectura**.
   * **Pulse:** Es potente para *logging* estructurado, pero requiere instrumentación explícita en la capa de red (`URLSessionProxy` / loggers personalizados) y no ofrece intercepción interactiva ni modificación de peticiones al vuelo.
3. **Imposibilidad de simular escenarios límite en el dispositivo:** Probar cómo reacciona la interfaz de usuario ante un error `500 Internal Server Error`, un token expirado (`401`), campos nulos inesperados o payloads modificados obliga actualmente a pedir cambios temporales en el servidor o recompilar la app con datos *hardcodeados*.
4. **Impacto en el rendimiento:** Un inspector mal diseñado que procesa JSON pesados o actualiza la interfaz en el *Main Thread* por cada petición degrada los FPS de la aplicación host y genera picos de memoria (*OOM crashes*).

---

## 2. Propuesta de Solución y Diferenciadores Clave

**NetLens** es una librería distribuida mediante **Swift Package Manager (SPM)** de **cero configuración** (inicializable con 1 sola línea de código en el `AppDelegate` o `@main App`), que combina la facilidad de acceso *in-app* con las capacidades avanzadas de manipulación de tráfico de Proxyman/Charles, pero **100% autónoma dentro del dispositivo iOS**.

### Ventajas competitivas frente a soluciones existentes

| Capacidad | Wormholy | Pulse | NetLens (Nuestra Herramienta) |
| :--- | :--- | :--- | :--- |
| **Integración Zero-Config (1 línea SPM)** | Sí | Parcial (requiere wrapper) | **Sí (Intercepción automática global)** |
| **Acceso UI** | Gesto *Shake* | Manual / Menú | **Botón flotante magnético (Izquierda/Derecha)** |
| **Mocking Persistente (Reglas fijas)** | No | No | **Sí (Respuesta fija hasta apagar/eliminar regla)** |
| **Breakpoints Interactivos (Al vuelo)** | No | No | **Sí (Pausa la petición, edita Request/Response y continúa)** |
| **Detección de llamadas duplicadas & GraphQL** | No | Parcial | **Sí (Alertas de doble disparo en SwiftUI y `operationName`)** |
| **Generador de `Codable` y `cURL` / `.har`** | Solo `cURL` | Exportación de logs | **Sí (`cURL`, `.har` y generación de `struct Codable`)** |
| **Redacción automática de datos sensibles (PII)** | No | Configurable | **Sí (Enmascaramiento de tokens y headers sensibles)** |

---

## 3. Arquitectura de Captura de Red (Alto Rendimiento y Cero Bloqueo)

Para garantizar que la aplicación host mantenga sus **60/120 FPS** y no sufra fugas de memoria, la capa de red opera bajo un modelo estrictamente asíncrono y desacoplado del hilo principal.

### 3.1. Intercepción Transparente (`URLProtocol` + *Method Swizzling*)

* **Subclase `NetworkInterceptorProtocol: URLProtocol`:** Intercepta todas las peticiones `http` y `https` realizadas mediante `URLSession.shared`.
* **Inyección en sesiones personalizadas (`URLSessionSwizzler`):** Dado que librerías como Alamofire o clientes propios crean instancias con `URLSessionConfiguration.default` o `.ephemeral`, se realiza un *method swizzling* seguro (activo únicamente cuando NetLens se inicia con `isEnabled == true`, sin depender de `#if DEBUG` — ver ADR-002) sobre la propiedad `protocolClasses` de `URLSessionConfiguration` para anteponer `NetworkInterceptorProtocol.self`.
* **Prevención de bucles infinitos:** Cada `URLRequest` interceptado se marca mediante `URLProtocol.setProperty(true, forKey: "NetLensHandled", in: mutableRequest)` para evitar que la sesión interna que ejecuta la petición real vuelva a ser interceptada.

### 3.2. Gestión de Memoria y Concurrencia (`Swift Concurrency`)

* **Almacenamiento Thread-Safe (`actor NetworkStore`):** Todo el registro de transacciones vive dentro de un `actor` aislado, eliminando condiciones de carrera (*data races*) y cumpliendo con **Swift 6 Strict Concurrency**.
* **Ring Buffer (Búfer circular):** Se establece un límite configurable de registros en memoria (por defecto `maxRecords: 150`). Al superar el límite, se descarta automáticamente la transacción más antigua ($O(1)$).
* **Truncado inteligente de payloads:** Si una respuesta supera un umbral configurable (ej. `1 MB`, común en descargas de video o archivos binarios), se almacena únicamente la metadata y un marcador de *"Payload truncado por tamaño"*, evitando saturar la RAM.
* **Streaming sin doble bloqueo:** Durante `URLSessionDataDelegate`, los *chunks* de datos se envían de inmediato al cliente original (`client?.urlProtocol(self, didLoad: data)`) mientras una copia ligera se acumula en segundo plano (`Task.detached(priority: .utility)`).

---

## 4. Sistema de Mocking y Breakpoints (Estilo Charles / Proxyman en el Dispositivo)

Este es el diferenciador principal de **NetLens**. Opera bajo un motor de reglas (`MockRuleEngine` implementado como `actor`) que evalúa cada petición antes de enviarla a la red y/o antes de entregarla a la app.

### 4.1. Dos modos de operación

#### Modo A: Breakpoint Interactivo (Edición al vuelo)
1. El usuario activa un **Breakpoint** sobre un endpoint o patrón de URL (desde la vista de detalle de una petición previa o desde el panel de reglas).
2. Cuando la aplicación dispara una petición que coincide con la regla:
   * El hilo de red (`URLProtocol`) suspende la ejecución de esa tarea específica usando `withCheckedContinuation` (sin bloquear el *Main Thread* de la app).
   * En la ventana flotante (`PassthroughWindow`), se levanta automáticamente un modal interactivo sobre la app: **"Breakpoint Interceptado: [MÉTODO] /endpoint"**.
   * El usuario visualiza y puede editar en tiempo real:
     * **Request:** Headers, Query Params y JSON Body antes de que salgan hacia el servidor.
     * **Response (opcional):** O bien dejar que vaya al servidor y pausar al volver para editar el *Status Code* (ej. cambiar `200` a `401`/`500`) y el JSON de respuesta.
   * Al pulsar el botón **"Continuar"**, se reanuda la `Continuation`, desaparece el modal y la aplicación recibe los datos alterados como si vinieran del servidor real.

#### Modo B: Mock Persistente (Respuesta fija)
1. Desde el detalle de una petición, el usuario pulsa **"Crear Mock"** (o transforma una petición editada en Mock).
2. Define el **Status Code** deseado (ej. `200`, `400`, `500`), las **cabeceras** y el **cuerpo JSON**.
3. Mientras el interruptor (*Toggle*) del Mock esté encendido:
   * `NetworkInterceptorProtocol` detecta la coincidencia en `MockRuleEngine` y **ni siquiera realiza la llamada a internet** (latencia simulada configurable, ej. `150 ms`).
   * Devuelve siempre los mismos datos mockeados en cada invocación hasta que el usuario apague el switch o elimine la regla.

### 4.2. Indicadores Visuales en la Interfaz

* **En la lista de peticiones:** Toda transacción que haya sido alterada por un Breakpoint o servida por un Mock muestra un **badge/ícono distintivo** (por ejemplo, un ícono de máscara/varita `theatermasks.fill` o `bolt.badge.a.fill` en color púrpura/ámbar junto al status code) para que el desarrollador o QA sepa inmediatamente que esa respuesta no vino intacta del backend.
* **En el botón flotante:** Si hay al menos un Mock o Breakpoint activo, el botón flotante muestra un pequeño indicador de estado (ej. un anillo o punto púrpura) recordando que hay reglas de intercepción activas.

---

## 5. Arquitectura Visual y Navegación

### 5.1. Botón Flotante Magnético (`PassthroughWindow`)

Para no interferir con la jerarquía de vistas (`UIViewController` / `SwiftUI NavigationStack`) de la app host ni desaparecer durante transiciones modales:

* **Ventana dedicada:** Se crea una `PassthroughWindow: UIWindow` con `windowLevel = .statusBar + 1` asociada al `UIWindowScene` activo.
* **Detección de toques selectiva (`hitTest`):** Sobrescribe `hitTest(_:with:)` devolviendo `nil` para cualquier toque fuera del área del botón flotante (cuando el inspector está colapsado). De este modo, la aplicación host recibe el 100% de los gestos normalmente.
* **Física magnética lateral (`UIPanGestureRecognizer`):**
  * El usuario puede arrastrar el botón libremente por toda la pantalla.
  * Al terminar el gesto (`.ended`), el botón calcula el centro horizontal (`center.x < screenWidth / 2`) y se adhiere automáticamente con una animación *spring* (`usingSpringWithDamping: 0.75`) al borde **izquierdo** o **derecho**, respetando siempre los `safeAreaInsets` (Dynamic Island, Notch y barra inferior).
* **Throttling de actualización:** El contador de peticiones o pulso de actividad en el botón se actualiza mediante un *debouncer* de `200 ms` para evitar redibujados innecesarios durante ráfagas de red.

### 5.2. Flujo de Pantallas (SwiftUI)

Al hacer **Tap** sobre el botón flotante, la `PassthroughWindow` expande su vista raíz a pantalla completa (`Full Screen`) con un `NavigationStack`:

1. **Pantalla 1: Lista de Tráfico (Master)**
   * **Barra superior:** Buscador por URL/Endpoint (`.searchable`), filtros rápidos (`Todos`, `Errores 4xx/5xx`, `Mockeados`), acceso al **Gestor de Mocks/Breakpoints** y botón de limpiar historial.
   * **Diseño de celda:**
     * **Izquierda:** Badge del método HTTP (`GET`, `POST`, `PUT`, `DELETE`, `PATCH`) con color semántico + hora de ejecución.
     * **Centro/Derecha:** URL completa o *path* destacado arriba; inmediatamente debajo, el **Código de Estado HTTP** (`200`, `400`, `500`), la latencia en `ms`, el tamaño del payload y el ícono indicador si fue **Mockeada**.
2. **Pantalla 2: Detalle de Petición (Push en `NavigationStack`)**
   * **Encabezado fijo:** Método + Status Code + URL + Menú de acciones rápidas (*Crear Mock*, *Activar Breakpoint*, *Copiar cURL*, *Generar Struct Codable*).
   * **Control Segmentado (`Picker` con `.pickerStyle(.segmented)`):**
     * **`Response`:** Visor JSON formateado (*Pretty Print* con resaltado de sintaxis y búsqueda interna) o vista previa si es imagen.
     * **`Request`:** Cuerpo enviado (JSON formateado o parámetros *Form/Query*).
     * **`Headers`:** Listado estructurado clave-valor separado en *Request Headers* y *Response Headers*.
3. **Pantalla 3: Gestor de Mocks & Breakpoints**
   * Lista de todas las reglas guardadas con un `Toggle` individual para activar/desactivar cada Mock o Breakpoint sin borrarlo, y opción para crear reglas nuevas desde cero.

---

## 6. Estructura Modular del Swift Package

```text
NetLens/
├── Package.swift
├── Sources/
│   └── NetLens/
│       ├── Public/
│       │   └── NetLens.swift                      // API pública: NetLens.start(config:)
│       ├── Core/
│       │   ├── NetworkInterceptorProtocol.swift   // Subclase de URLProtocol
│       │   ├── URLSessionSwizzler.swift           // Swizzling seguro #if DEBUG
│       │   ├── NetworkStore.swift                 // Actor thread-safe (Ring Buffer)
│       │   └── Mocking/
│       │       ├── MockRuleEngine.swift           // Actor evaluador de Mocks y Breakpoints
│       │       └── MockRule.swift                 // Modelo de regla (URL pattern, método, payload, activo)
│       ├── Models/
│       │   ├── HTTPTransaction.swift              // Struct Sendable (Request, Response, Metrics, isMocked)
│       │   └── NetLensConfiguration.swift         // Límite de memoria, headers sensibles a enmascarar
│       ├── FloatingUI/
│       │   ├── PassthroughWindow.swift            // UIWindow transparente con hitTest selectivo
│       │   └── FloatingBubbleController.swift     // Física magnética izquierda/derecha y badge
│       └── Screens/
│           ├── TransactionListView.swift          // Pantalla principal con filtros y búsqueda
│           ├── TransactionDetailView.swift        // Push + Segmented Control (Response | Request | Headers)
│           ├── BreakpointEditorModal.swift        // Modal emergente al interceptar un Breakpoint
│           ├── MockRulesListView.swift            // Gestión de Mocks persistentes (ON/OFF/Eliminar)
│           └── Helpers/
│               ├── BodyViewer.swift               // Formateo y resaltado del body (JSON, texto, imagen)
│               ├── CodableGenerator.swift         // Conversor de JSON a Swift Codable struct
│               ├── PostmanExporter.swift          // Colección Postman v2.1, un request por endpoint (ADR-031)
│               └── NetLensTheme.swift             // Paleta oscura de NetLens, fondo con cuadrícula y estilos (ADR-030)
└── Tests/
    └── NetLensTests/
        ├── MockRuleEngineTests.swift
        └── NetworkStoreTests.swift
```

---

## 7. Plan de Implementación por Fases (Roadmap para Desarrollo / IA)

Este plan está diseñado para ejecutarse de manera incremental y verificable, permitiendo construir cada módulo de forma aislada y probarlo antes de pasar al siguiente.

### Fase 1: Fundación del Swift Package y Motor de Captura de Red
* **Objetivo:** Interceptar peticiones HTTP/HTTPS sin bloquear el *Main Thread* y almacenarlas en memoria de forma segura.
* **Tareas:**
  1. Crear estructura inicial de `Package.swift` (iOS 17+, Swift 6).
  2. Definir los modelos `Sendable`: `HTTPTransaction`, `HTTPMethodType` y `NetLensConfiguration`.
  3. Implementar `NetworkStore` (`actor`) con soporte para *Ring Buffer* (`maxRecords`) y suscripción reactiva (`AsyncStream` o `@MainActor ObservableObject` con *throttling*).
  4. Implementar `NetworkInterceptorProtocol` (`URLProtocol`) y `URLSessionSwizzler`, activados por el flag de runtime `isEnabled` (ADR-002).
  5. Exponer `NetLens.start()` como punto de entrada público.
* **Criterio de aceptación:** Al hacer peticiones con `URLSession.shared` o una sesión personalizada, las transacciones aparecen registradas en `NetworkStore` con su URL, método, status code, headers, request body, response body y duración en ms.

### Fase 2: Ventana Flotante Magnética (`PassthroughWindow`)
* **Objetivo:** Mostrar el botón flotante sobre cualquier pantalla de la app host sin bloquear interacciones de usuario y con imán a los bordes laterales.
* **Tareas:**
  1. Implementar `PassthroughWindow` sobrescribiendo `hitTest(_:with:)`.
  2. Crear `FloatingBubbleController` con un botón circular/píldora que muestre contador de peticiones e indicador de actividad.
  3. Implementar `UIPanGestureRecognizer` con cálculo de borde más cercano (`left` vs `right`), animación *spring* y respeto a `safeAreaInsets`.
  4. Conectar el gesto *Tap* del botón para alternar entre modo colapsado (solo botón) y modo expandido (`Full Screen` montando un `UIHostingController`).
* **Criterio de aceptación:** El botón se mueve libremente, siempre se pega al borde izquierdo o derecho al soltarlo, deja interactuar con la app host cuando está colapsado y abre la vista en pantalla completa al tocarlo.

### Fase 3: Interfaz de Inspección (Lista y Detalle con Segmentos)
* **Objetivo:** Construir la experiencia visual de navegación y lectura de peticiones.
* **Tareas:**
  1. Construir `TransactionListView` con `NavigationStack`, barra de búsqueda, filtros por estado/método y celdas con el diseño definido (Badge de método a la izquierda, URL arriba y Status Code + latencia abajo).
  2. Construir `TransactionDetailView` accesible mediante `NavigationLink` (*push*).
  3. Implementar el `Picker` con `.pickerStyle(.segmented)` con las tres pestañas: **`Response`**, **`Request`** y **`Headers`**.
  4. Crear `JSONPrettyView` para formatear JSON válido con indentación y botón de copiado rápido, además de un generador básico de `cURL`.
* **Criterio de aceptación:** El desarrollador puede navegar fluido entre la lista y el detalle, alternar entre Response, Request y Headers, y copiar el contenido sin bloqueos visuales incluso con JSON grandes.

### Fase 4: Motor de Mocking Persistente y Breakpoints Interactivos
* **Objetivo:** Permitir la modificación de peticiones/respuestas al vuelo y la creación de respuestas fijas persistentes.
* **Tareas:**
  1. Implementar `MockRule` y el actor `MockRuleEngine` (matching por URL exacta o *contains* + método HTTP).
  2. Integrar `MockRuleEngine` dentro de `NetworkInterceptorProtocol`:
     * Si existe un **Mock activo**, retornar inmediatamente la respuesta mockeada y marcar `transaction.isMocked = true`.
     * Si existe un **Breakpoint activo**, suspender con `withCheckedContinuation`, disparar la presentación de `BreakpointEditorModal` en la `PassthroughWindow`, esperar a que el usuario edite los campos y pulse **"Continuar"**, y reanudar el flujo con los datos modificados.
  3. Agregar en `TransactionDetailView` las acciones **"Mockear esta petición"** y **"Activar Breakpoint"**.
  4. Añadir el distintivo visual (ícono/badge de Mock) en las celdas de `TransactionListView` y crear `MockRulesListView` para encender, apagar o eliminar reglas existentes.
* **Criterio de aceptación:** Al activar un Breakpoint, aparece la pantalla de edición antes de completar la llamada, permite alterar cuerpo/cabeceras/status, desaparece al pulsar *Continuar* y refleja el ícono de *Mockeada* en la lista. Al guardar un Mock, todas las llamadas subsecuentes devuelven los datos fijos hasta desactivarlo.

### Fase 5: Pulido, Características Avanzadas y Documentación Open Source
* **Objetivo:** Preparar el paquete para uso en equipos reales y publicación en GitHub.
* **Tareas:**
  1. Añadir enmascaramiento de headers sensibles (`Authorization`, `Cookie`, etc.) configurable desde `NetLensConfiguration`.
  2. Agregar detección automática de peticiones duplicadas (misma URL y método en `< 500 ms`) y soporte de visualización de `operationName` para GraphQL.
  3. Implementar utilidad `CodableGenerator` para exportar un JSON de respuesta como `struct` en Swift.
  4. Escribir pruebas unitarias para `NetworkStore` y `MockRuleEngine`.
  5. Redactar `README.md` con guía de instalación en SPM, capturas de pantalla y ejemplos de uso.

---

## 8. Decisiones Técnicas de Arquitectura (ADR)

Registro completo (en inglés) en Linear: documento *Architecture Decision Records — NetLens*, proyecto **NetLens**. Resumen:

| ADR | Decisión |
| :--- | :--- |
| **ADR-001** | Swift 6 (`swift-tools-version: 6.3`, modo de lenguaje v6) e **iOS 17.0+**. Estado de UI con `@Observable`. |
| **ADR-002** | NetLens se activa con un **flag de runtime** (`NetLensConfiguration.isEnabled`), no con `#if DEBUG`, para poder usarlo en builds Ad-Hoc/TestFlight. La app host es responsable de no activarlo en App Store. |
| **ADR-003** | Mocks guardados **en disco** (`Application Support/NetLens/rules.json` con `schemaVersion`) desde la Fase 4; **import/export** `.netlens-mocks.json` en la Fase 5. |
| **ADR-004** | Matching de reglas: URL **exacta**, **contains** y **wildcard** (`*` dentro de un segmento de path) + método HTTP opcional. Sin regex en v1. Los mocks tienen prioridad sobre los breakpoints; si hay empate, gana la regla actualizada más recientemente. *Ampliado por ADR-028.* |
| **ADR-005** | Breakpoints con **timeout configurable** (60 s por defecto); al vencer, la petición continúa sin modificaciones. |
| **ADR-006** | Alcance v1: solo **data tasks HTTP(S)**. Fuera de alcance: upload/download, sesiones en background, WebSockets y stream tasks. *Ampliado por ADR-025.* |
| **ADR-007** | Pruebas con **Swift Testing**; **cero dependencias** de terceros. |
| **ADR-008** | Headers sensibles **guardados en crudo** y **enmascarados al mostrar y exportar** (botón "Revelar"; los exports se enmascaran por defecto). |
| **ADR-009** | Open source con licencia **Apache 2.0**. |
| **ADR-010 / 011** | Arquitectura de captura y de la UI flotante según las secciones 3 y 5 (ring buffer con desalojo O(1) real). |
| **ADR-012** | Los **redirects** se registran salto por salto: cada 3xx es su propia transacción y la sesión de la app decide si lo sigue. |
| **ADR-013** | Los **challenges de autenticación** (SSL pinning, Basic, etc.) se reenvían a la sesión de la app, así su lógica de pinning sigue funcionando. |
| **ADR-014** | La sesión interna usa la configuración `.default`: no copia cookies, caché ni timeouts propios de la sesión de la app (limitación de la v1, documentada en el README). *Reemplazado por ADR-029.* |
| **ADR-015** | Botón flotante: círculo de 52 pt con contador. La primera vez aparece a la derecha, a media altura, y después recuerda su posición. Se muestra solo al llamar `start()` (con `showsFloatingButton`, `show()` y `hide()` para controlarlo) y abre el inspector a pantalla completa. |
| **ADR-016** | Visor de cuerpos JSON con un `UITextView` de solo lectura (TextKit 2) envuelto para SwiftUI. El formato y resaltado se calculan fuera del hilo principal en un solo paso que conserva el orden de las llaves; la búsqueda usa `UIFindInteraction`. Si el JSON no es válido, se muestra como texto plano. |
| **ADR-017** | El filtro rápido **Errores** incluye respuestas con status ≥ 400 y transacciones terminadas sin respuesta por fallo de red (timeout, sin conexión, cancelación, TLS). |
| **ADR-018** | Las reglas comparan solo **host + path**; esquema, query y fragmento se ignoran (exact, contains y wildcard). El host no distingue mayúsculas; `contains` tampoco. *Ampliado por ADR-028.* |
| **ADR-019** | Editor de breakpoints: el cuerpo se edita como texto libre (botón *Format*) y, si el `Content-Type` es JSON, no se puede continuar con JSON inválido. Varios breakpoints pendientes se atienden **en cola, uno por uno**, con contador y botón *Continue All* que los suelta sin cambios. |
| **ADR-020** | *Mockear esta petición* y *Activar Breakpoint* abren el editor de reglas **prellenado** con la URL exacta, el método y la respuesta capturada (sin `Content-Length`/`Content-Encoding`); la regla se guarda solo al pulsar *Save*. |
| **ADR-021** | El export **HAR 1.2** incluye las peticiones **visibles en la lista** (respeta filtro y búsqueda; sin filtro es todo el historial). Headers sensibles enmascarados salvo que se elija *Export HAR with Secrets* (con confirmación). |
| **ADR-022** | Importar `.netlens-mocks.json` **suma** las reglas; si una tiene el mismo ID que una existente, la **reemplaza**. Se informa cuántas se agregaron y cuántas se actualizaron; versiones de esquema más nuevas se rechazan. |
| **ADR-023** | `CodableGenerator` genera `struct … : Codable` con propiedades **`let` en camelCase** y `CodingKeys` cuando alguna llave difiere; structs anidados nombrados por su llave (singular en arrays), opcionales para `null` o llaves ausentes, y nombres que no tapan tipos de Foundation (`Data` → `DataModel`). |
| **ADR-024** | Peticiones duplicadas (mismo método, URL y body en `< 500 ms`) se marcan con un **ícono de alerta** en la fila y un aviso en el detalle; sin filtro adicional. |
| **ADR-025** | También se capturan las **download tasks en memoria** (p. ej. `AsyncImage` de SwiftUI y `downloadTask`), igual que las data tasks y dentro del mismo buffer. Siguen fuera de alcance upload tasks, sesiones en background, WebSockets y stream tasks (IDE-955). |
| **ADR-026** | Los breakpoints solo pausan mientras el botón flotante está visible; con `showsFloatingButton: false` o tras `NetLens.hide()` las peticiones continúan sin cambios en lugar de esperar el timeout sin editor en pantalla (revisión previa a 1.0.0). |
| **ADR-027** | Se capturan las **upload tasks** (body desde datos o archivo, vía `httpBodyStream`), con mocks y breakpoints. Mientras se capturan, la app no recibe progreso de subida (`didSendBodyData`); `NetLensConfiguration.capturesUploadTasks` (por defecto `true`) permite desactivarlo (IDE-990). |
| **ADR-028** | Una regla puede exigir **query items** (`nombre=valor`, `*` en el valor = cualquier texto); el request debe contenerlos y se permiten parámetros extra. Sin query items la regla funciona como antes. Precedencia: mock > breakpoint; dentro del mismo tipo gana la regla con **más query items**, luego la más reciente. El campo es opcional en el archivo, que sigue en `schemaVersion: 1` (IDE-991). |
| **ADR-029** | El reenvío usa una **copia de la configuración de la sesión de la app** (timeouts, caché, cookies, TLS, `waitsForConnectivity`), obtenida con la clave no documentada `session` de `URLSessionTask`; si no existe, se usa `.default`. Se mantienen como máximo 8 sesiones espejo (LRU); la expulsada se invalida con `finishTasksAndInvalidate()` (IDE-992). |
| **ADR-030** | Las pantallas de NetLens se muestran **siempre en modo oscuro** con la paleta del arte de NetLens (fondo azul marino con cuadrícula, acento azul `#3FB8F0`, coral `#FF6B57`, píldoras de método y de estado). Se fuerza con `overrideUserInterfaceStyle = .dark` en la ventana propia de NetLens, así que no afecta a la app anfitriona. Se conservan los SF Symbols existentes. |
| **ADR-031** | Export **Postman Collection v2.1** junto al HAR, con las peticiones visibles en la lista (como ADR-021). Las llamadas repetidas se **agrupan por endpoint**: método + host/puerto + path + **nombres** de query items (los valores no cuentan) + operación GraphQL. Se guarda la llamada **más reciente**, con su respuesta como *example* y una nota de cuántas veces se llamó. Una **carpeta por host**, con su origen como variable de colección (`{{baseUrl}}`; `{{baseUrl_<host>}}` si hay varios hosts). Los headers sensibles se exportan como **variables de Postman vacías** (`{{Authorization}}`); *with Secrets* (con confirmación) escribe los valores reales. Se omite `Content-Length` del request (IDE-1025). |
