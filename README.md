# Cougar Config

App de barra de menú para macOS que configura el mouse **COUGAR DUALBLADER** (USB, VID `0x12CF` / PID `0x0436`) más allá de lo que permite Ajustes del Sistema. Todos los ajustes afectan solo a este mouse; el trackpad no cambia.

## Qué hace

- **Puntero:** sensibilidad lineal (0.2×–4×), aceleración activable o desactivable (movimiento 1:1) y curva ajustable.
- **Rueda:** invertir la dirección solo en el mouse (vertical y horizontal), velocidad con aceleración o un número fijo de líneas por muesca.
- **Botones:** reasignar el clic de rueda y los laterales a Atrás/Adelante, Mission Control, escritorios, copiar/pegar, captura o cualquier atajo de teclado.
- **Detector:** muestra en vivo la señal HID de cada botón, rueda y movimiento.
- **Automático:** se abre sola en la barra de menú al conectar el mouse y se cierra al desconectarlo (agente de `launchd` con evento IOKit).
- Ícono de barra de menú en naranjo o en gris del sistema.

El DPI, la iluminación RGB y la tasa de sondeo viven en la memoria del mouse y usan un protocolo privado de Cougar; esta app no los modifica.

## Compilar e instalar

Requiere macOS 15+ y Xcode (solo `swiftc`, sin proyecto de Xcode).

```bash
./build.sh            # crea build/Cougar Config.app
./build.sh --install  # además la copia a /Applications y la abre
```

La primera vez, da permiso de **Accesibilidad** (para la rueda y los botones). Como la app se firma localmente (ad-hoc), cada recompilación pide ese permiso de nuevo.

## Cómo funciona

- Ajustes de puntero y rueda: propiedades por dispositivo (`HIDMouseAcceleration`, `HIDPointerResolution`, `HIDMouseScrollAcceleration`) escritas con la API privada `IOHIDEventSystemClient`.
- Rueda y botones: un `CGEventTap` que solo modifica eventos cuyo origen (`IOHIDEventGetSenderID`) es el Cougar.
- Apertura automática: `~/Library/LaunchAgents/local.cougarconfig.autolaunch.plist` con `LaunchEvents` → `com.apple.iokit.matching`.

## Estructura

| Archivo | Contenido |
| --- | --- |
| `Sources/HIDPrivate.swift` | Declaraciones de la API privada de IOKit/CoreGraphics |
| `Sources/DeviceManager.swift` | Detección del mouse, ajustes por dispositivo y monitor HID |
| `Sources/EventTap.swift` | Rueda, botones y acciones |
| `Sources/AutoLaunch.swift` | Agente de `launchd` para abrir al conectar |
| `Sources/Config.swift` | Modelo de configuración guardado |
| `Sources/Views.swift`, `CougarConfigApp.swift` | Interfaz SwiftUI y barra de menú |
| `Resources/` | Ícono de la app y del menú |

COUGAR y su logo son marcas de su dueño; este es un proyecto personal sin relación con la marca.
