# Plan de portabilidad: Windows y Android

**Estado:** aparcado. Es un plan para el futuro; no hay trabajo en curso.

Objetivo: llevar FT Ham a Windows y Android con el mínimo mantenimiento, de forma que a largo plazo un solo código cubra todas las plataformas.

## Punto de partida (versión 1.3.3)

| Capa | Tamaño aprox. | Portabilidad |
|---|---|---|
| Motor FT8/FT4 (`ft8_ham/ft8_manager/ft8_lib`, KISS FFT), C | ~5.300 líneas | Portable tal cual |
| Envoltorios `ft8_Engine.mm` y `ft8_SlotMonitor.mm`, ObjC++ | ~1.300 líneas | Casi: usan `NSData`, `NSString`, `dispatch_*` y `mach_time` |
| Lógica de la app (`ft8_ham/Models`, `ft8_ham/Utils`), Swift | ~20.000 líneas | Solo Apple: Combine, AVFoundation, Accelerate, StoreKit, CloudKit |
| Interfaz (`ft8_ham/Views`), SwiftUI | ~18.000 líneas | Solo Apple |

Dependencias sin equivalente fuera de Apple: CloudKit (sincronización del logbook), StoreKit (paywall), MapKit, TipKit, y Firebase Analytics y Crashlytics, que no tienen soporte oficial en Windows desktop.

## Arquitectura elegida

**Un núcleo nativo común en C/C++ y la interfaz en Flutter.**

- **Núcleo en C/C++ con una API en C** (`ft_engine_*`), compilado con CMake para iOS, macOS, Windows, Android y Linux.
  - Contiene `ft8_lib` y los envoltorios reescritos en C++ puro: `std::vector` en lugar de `NSData`, `std::chrono` en lugar de `mach_time`, `std::thread` o una cola propia en lugar de `dispatch`.
  - **Audio:** [miniaudio](https://miniaud.io), un único archivo C que cubre WASAPI, AAudio/OpenSL y CoreAudio. La captura, el control del slot y la transmisión se escriben una sola vez.
  - **CAT y PTT:** el CAT por red (rigctld) ya es portable. Por puerto serie, `libserialport` en escritorio. Android necesita una capa nativa sobre la API USB Host (por ejemplo `usb-serial-for-android`).
  - Con el tiempo, mover aquí la lógica que no es interfaz: parseo de mensajes, la máquina de estados del QSO, ADIF y el codificador IPFIX de PSKReporter.
- **Interfaz en Flutter**, que llama al núcleo con `dart:ffi`. Tiene el soporte de escritorio Windows más maduro entre los frameworks multiplataforma, y Android es de primera clase.

### Alternativas descartadas

- **Kotlin Multiplatform con Compose Multiplatform:** igual de viable. Se descartó porque el escritorio Windows va sobre JVM (paquetes más grandes) y su soporte de escritorio es algo menos maduro. Reconsiderar si se prefiere Kotlin.
- **Swift en Android (Skip o el SDK oficial):** no cubre Windows con interfaz, y Combine no existe fuera de Apple.
- **Qt:** muy bueno en Windows (lo usa WSJT-X), pero la experiencia en móvil es pobre y la licencia complica la distribución en las tiendas.
- **Electron o Tauri:** no son adecuados para audio en tiempo real con temporización de slots de 15 s y 7,5 s.

## Fases

### Fase 1: extraer el núcleo (útil con cualquier framework de interfaz)

1. Crear `core/` con CMake, `ft8_lib` y una API en C para decodificar, codificar y monitorizar slots.
2. Reescribir `ft8_Engine.mm` y `ft8_SlotMonitor.mm` como C++ puro detrás de esa API. Dejar en iOS un envoltorio Swift fino.
3. Hacer que la app de iOS use el núcleo y comprobar que no hay regresiones con el benchmark actual (`scripts/benchmark.sh`) y los tests existentes.
4. Añadir CI que compile y pase tests del núcleo en Linux, Windows y macOS.

**Hecho cuando:** iOS funciona sobre el núcleo nuevo con el mismo rendimiento de decodificación, y el núcleo compila y pasa tests en las tres plataformas de escritorio.

### Fase 2: audio y CAT en el núcleo

1. Integrar miniaudio: selección de dispositivo (la tarjeta USB del equipo), captura a la frecuencia de muestreo del motor y reproducción para TX.
2. Añadir CAT y PTT: red (rigctld), serie en escritorio (`libserialport`) y PTT por RTS/DTR.
3. Sincronización de reloj: portar el cliente SNTP (hoy en `ft8_ham/Models/ClockSync`).

### Fase 3: app Flutter para Windows y Android

1. Primera versión mínima: cascada (waterfall), lista de decodificaciones, composición y TX de mensajes, y logbook local con exportación ADIF.
2. Después: mapa, estadísticas, PSKReporter, cambio de banda (band hop) y alertas.
3. iOS y macOS siguen en SwiftUI durante esta fase, compartiendo el núcleo.

### Fase 4: decidir si se unifica

Cuando Flutter tenga paridad funcional, decidir si se migran también iOS y macOS a Flutter. Es la única forma de tener un solo código de interfaz. Si no se migran, quedan dos interfaces que comparten núcleo.

## Servicios a sustituir

| Hoy (Apple) | Windows / Android |
|---|---|
| CloudKit (sincronización del logbook) | Firestore o un backend propio; o sincronizar con importación y exportación ADIF y servicios que ya usa el radioaficionado (QRZ, LoTW, Club Log) |
| StoreKit (paywall) | Google Play Billing; en Windows, Microsoft Store o licencia propia |
| Firebase Analytics y Crashlytics | Funcionan en Android; en Windows, Sentry o similar |
| MapKit | `flutter_map` con OpenStreetMap |
| Notificaciones, hápticos, TipKit | Equivalentes de cada plataforma o paquetes de Flutter |

La separación actual entre el código público (MIT) y el paquete premium privado se mantiene: las implementaciones premium pueden vivir en una biblioteca nativa aparte que se enlaza con el núcleo.

## Riesgos a vigilar

- **Temporización:** los slots exigen precisión de reloj y una latencia de audio estable. Medir en hardware real de gama baja en Android y con tarjetas de sonido USB en Windows.
- **USB en Android:** el soporte de audio USB y de serie varía según el fabricante del teléfono.
- **Doble mantenimiento** durante las fases 3 y 4: limitar lo que se añade a la app SwiftUI mientras tanto, o añadirlo primero en el núcleo.
