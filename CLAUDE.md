# NetLens

Librería Swift Package Manager para inspección y mocking de red dentro de apps iOS.

## Reglas principales

1. **Comentarios mínimos.** No exagerar con los comentarios. Dentro del código solo se permiten comentarios cortos y no invasivos cuando expliquen algo que el código no deja claro por sí mismo. Nada de comentarios que repitan lo que hace el código ni bloques decorativos.
2. **Encabezado obligatorio en cada archivo `.swift`** (excepto `Package.swift`, cuya primera línea debe ser `swift-tools-version`), con el nombre del archivo y la fecha en que se crea (`dd/MM/yy`), seguido de una línea en blanco:

   ```swift
   //
   //  NombreDelArchivo.swift
   //  NetLens
   //
   //  Created by Uriel Rodriguez Sandoval on 23/12/26.
   //
   ```
3. **Sin atribución de Claude en Git.** Claude no es coautor. Nunca agregar `Co-Authored-By: Claude ...`, "Generated with Claude Code" ni ninguna referencia a Claude o Anthropic en commits, mensajes de commit, tags o descripciones de PR.

## Ramas

Se trabaja directamente sobre `main`. No crear ramas de feature ni usar los nombres de rama que sugiere Linear, salvo que el usuario lo pida.

## Convención de commits

Formato: `[tipo][ID-de-Linear] descripción breve`, en inglés y sin líneas adicionales de atribución.

- El tipo indica qué se hizo: `add` (se agregó algo), `create` (se creó algo nuevo), `update` (varios cambios a la vez: se actualizó, se agregó o se eliminó algo), `config` (configuración), `fix` (corrección), `delete` (se eliminó algo).
- El ID es la actividad de Linear (por ejemplo `IDE-904`).
- Ejemplo: `[add][IDE-001] initial commit`.

## Contexto y decisiones

- Especificación: `Sources/especificaci_n_t_cnica_y_arquitectura_netlens.md`. Revisarla antes de trabajar; su sección 8 resume los ADR.
- Linear (equipo Idevart): proyecto **NetLens**, issue raíz `IDE-903`, fases `IDE-904`–`IDE-908` y el documento *Architecture Decision Records — NetLens*. El contenido en Linear se escribe en inglés.
- No suponer decisiones de arquitectura: preguntar al usuario, con una opción recomendada, y registrar la respuesta como ADR en Linear y en la especificación.

## Stack

- Swift 6 (`swift-tools-version: 6.3`, modo de lenguaje v6, concurrencia estricta), iOS 17+.
- Foundation (`URLProtocol`), UIKit, SwiftUI + Observation.
- Cero dependencias de terceros. Pruebas con Swift Testing.
- NetLens se activa con `NetLensConfiguration.isEnabled` en tiempo de ejecución, no con `#if DEBUG`.

## Compilar y probar

```sh
xcodebuild -scheme NetLens -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
xcodebuild -scheme NetLens -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
```
