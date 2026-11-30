# Launcher de Android

El launcher (`apps/launcher`, Tauri 2) también se compila como app de Android. En el teléfono hace lo mismo que en PC:
lee la imagen de disco del propio jugador con `dwx`, con las mismas pantallas, opciones y progreso, y deja el contenido
extraído listo para el juego. Nada del juego original va dentro de la app. La decisión está en la
[ADR 0027](../adr/0027-android-as-a-target.md). Ejecutar el propio juego en Android es otro trabajo: esta página
termina en el [traspaso](#traspaso-al-juego), el punto donde se conecta el juego.

## Qué lleva el APK

| Parte | En Android | De dónde sale |
|---|---|---|
| Launcher | `MainActivity`, la actividad de Tauri con la UI web del launcher | `apps/launcher` (el mismo crate que en PC, compilado como `libdwe_launcher.so`) |
| Lector de discos | `libdwx.so`: el programa `dwx` con nombre de biblioteca, uno por ABI | `apps/dwx`, compilado con el NDK |

Android solo deja que una app ejecute programas desde su propia carpeta de bibliotecas, así que `dwx` va empaquetado
como `lib/<abi>/libdwx.so` y el APK mantiene sus bibliotecas extraídas (`useLegacyPackaging`). Android lo instala en
la `nativeLibraryDir` de la app, desde donde el launcher lo ejecuta con `std::process::Command`, exactamente como en
PC: `dwx identify`, `dwx extract --progress` y `dwx cook-pak --progress`, con las mismas líneas de progreso.

La extracción es lo que hace necesario `useLegacyPackaging`. Sin ella, las bibliotecas se quedan comprimidas dentro del APK
y el enlazador de Android las carga desde ahí, lo que basta para la propia `libdwe_launcher.so` del launcher pero no para
`dwx`: un programa necesita un archivo real en disco para arrancar, y una app solo puede arrancar uno desde
`nativeLibraryDir`. La opción afecta a todas las bibliotecas del APK, así que la del launcher también se extrae;
instaladas, las dos ocupan unos 40 MB (25 MB el launcher, 15 MB `dwx`), frente a unos 20 MB del APK comprimido. Ejecutar
`dwx` como biblioteca por JNI dejaría las dos comprimidas, pero necesitaría una segunda entrada a `dwx` y perdería el
proceso aparte que evita que un fallo de `dwx` cierre el launcher.

## El disco del jugador

La pantalla *Instalar desde el disco* es la de PC. Solo cambia cómo llega el archivo:

1. **Elegir.** El botón abre el selector de archivos de Android (Storage Access Framework). Se pueden elegir varios
   archivos a la vez, para que una hoja CUE venga con sus BIN; un BIN o ISO suelto, o un archivo ZIP o 7z, funcionan
   como en PC.
2. **Copiar.** Android da a la app flujos de datos (direcciones `content://`), no rutas, y una hoja CUE nombra sus BIN
   por ruta, así que el launcher primero copia los archivos elegidos a `files/disc/`, tras comprobar el espacio libre.
   La copia aparece como un paso de la misma barra de progreso.
3. **Extraer.** Desde ahí es el flujo de PC sobre la copia: identificar, extraer, cocinar `base.pak`, los mismos
   errores (otra región, no es el juego, una imagen dañada) y los mismos resultados.
4. **Limpiar.** Al terminar la lectura, bien o mal, se borra la copia: ocupa lo mismo que el disco. El registro de
   instalación la sigue nombrando, así que cuando un `dwx` nuevo tiene que volver a leer el disco el launcher muestra
   el aviso de PC de que el disco se movió, y el jugador lo vuelve a elegir.

## Dónde viven los archivos

Todo está en el almacenamiento interno de la app (`Context.getFilesDir()`, privado y borrado con ella).
`MainActivity` pasa las carpetas a Rust por el entorno antes de que arranque el launcher (`DWE_ANDROID_FILES` y
`DWE_ANDROID_LIBS`), así que encontrarlas no necesita JNI.

| Ruta (dentro de `files/`) | Qué |
|---|---|
| `settings.json` | Los ajustes del launcher |
| `dwe/` | La carpeta de datos del launcher, fija en Android (la opción de PC de moverla se oculta) |
| `dwe/content/base.pak` | El contenido extraído del jugador, cocinado (ADR 0017) |
| `dwe/content/install.yaml` | El registro de instalación: la versión del extractor y el disco del que se leyó |
| `dwe/logs/launcher.log` | El registro del launcher; la salida de `dwx` también va ahí |
| `dwe/addons/` | Los add-ons instalados |
| `disc/` | La copia del disco mientras se lee |

## Traspaso al juego

El juego aún no está en el APK. Cuando llegue, será una actividad de esta misma app, así que leerá
`files/dwe/content` directamente. El contrato:

- **Descubrimiento.** La actividad del juego declara un intent filter con la acción
  `org.indiemoddinggames.dwe.action.PLAY` y la categoría `DEFAULT`. `MainActivity` la busca en su propio paquete
  (`setPackage`) al arrancar y se lo dice al launcher con `DWE_ANDROID_GAME` (`1` si la encuentra).
- **Jugar.** Con el juego encontrado, *Jugar* arranca esa actividad con el extra de tipo array de cadenas
  `org.indiemoddinggames.dwe.extra.ARGS`: la línea de órdenes que el launcher de PC pasa a `dwe-game`, es decir
  `--content <files>/dwe/content`, las opciones gráficas que eligió el jugador y `--mods <pack>` cuando las imágenes
  propias están activas. El juego guarda sus partidas y ajustes por su cuenta, como en PC.
- **Sin el juego.** *Jugar* se sustituye por un botón desactivado *Aún no disponible en este dispositivo* y un aviso
  dice que el disco está leído y guardado. Instalar desde el disco sigue funcionando, así que el contenido espera al
  juego.
- **Salida.** El juego cuenta sus problemas en su propio registro; el launcher lee `files/dwe/logs/game.log` como en
  PC cuando el juego escribe ahí.

Un juego publicado como otro paquete podría usar la misma acción sin `setPackage`, pero no podría leer el
almacenamiento privado del launcher: necesitaría un permiso de `FileProvider` sobre `dwe/content`. Un solo APK lo
evita.

## Qué es solo de escritorio

| Función de PC | En Android |
|---|---|
| Descargar, actualizar y volver atrás el juego | Oculto: no hay paquetes del juego para Android que descargar; el juego vendrá en el APK |
| Que el launcher se actualice solo | Oculto: el APK se actualiza entero, fuera del launcher |
| La comprobación de la GPU, los pasos gráficos, el modo de arranque y las páginas de controladores | Oculto: arrancan el juego como otro programa; el juego comprueba su GPU por su cuenta |
| Argumentos y variables de entorno extra para el juego | Oculto |
| Mover la carpeta de datos, abrir la carpeta de registros | Oculto: el almacenamiento es privado y fijo |
| La clave de la beta guardada en el llavero del sistema por launchers antiguos | No se lee: Android no tiene ese llavero; funciona una clave incluida en el launcher |
| Noticias, la búsqueda de versiones, los ajustes, los idiomas | Como en PC |
| Add-ons | Se listan, se activan y desactivan y funcionan como en PC; instalar uno desde un archivo necesita la misma copia que el disco y llega después |
| Las imágenes propias del jugador | Después: necesitan un selector de carpetas |

El backend del launcher decide esto por plataforma (`cfg(target_os = "android")`) y el estado que envía a la página
dice que corre en Android (`platform` es `android-aarch64` o `android-x86_64`), que la página usa para ocultar lo que
no aplica. Cada texto nuevo está en los nueve idiomas.

## Compilación

`.github/workflows/android.yml` genera el APK en los runners de GitHub; los contenedores del proyecto no tienen el SDK
de Android. Se ejecuta con cada push a `main` que toque el launcher, `dwx` o sus bibliotecas, y a mano (`workflow_dispatch`):

1. **dwx** (un trabajo por ABI): el NDK y dos triplets propios de vcpkg (`arm64-android-libcxx`,
   `x64-android-libcxx`) compilan solo `dwx` y las bibliotecas que necesita (`DWE_DWX_ONLY`, con el manifiesto
   `tooling/android/vcpkg.json`): `core`, `assets`, `scene`, `field` (las reglas de mapa que lee la comprobación de alcance), `formats`, libyaml, EnTT, glm, lodepng, cgltf, zstd, Opus, libopusenc,
   KTX, AV1 y Lua.
2. **apk**: JDK 17, el SDK de Android, los targets de Rust para Android y la CLI de Tauri compilan el launcher
   (`tauri android build --debug`) con `libdwx.so` en `jniLibs`, firmado con la clave de depuración y sin la información de depuración de Rust. Un APK por ABI
   (`arm64-v8a`, `x86_64`) forma el artefacto `dwe-android-launcher`.

## El NDK y C++26

`dwx` es C++26 compilado con Clang y libc++ 22 en PC ([ADR 0002](../adr/0002-cpp26.md)). El NDK trae su propio
Clang y su libc++ de una misma revisión de LLVM; se usa el **NDK r30** (`30.0.16248370`, LLVM `clang-r574158c`, la
rama de desarrollo de LLVM 22), con `c++_static` (libc++ enlazada dentro de `libdwx.so`, como libc++ se enlaza
estática en Linux y macOS), Android 10 (API 29) como mínimo y páginas de 16 KB. Cuando va por detrás de lo que usa el
código, en este orden: un shim pequeño en `core`, como el que el motor tiene para `std::from_chars` de coma flotante
con la libc++ antigua de Apple (`core/number_text.hpp`); un NDK más nuevo; o nuestro propio Clang y libc++ compilados
para Android contra el sysroot del NDK, como hace `scripts/package/macos_cross_libs.sh` para los Mac Intel.

## Versiones y dispositivos

| Elemento | Elección | Por qué |
|---|---|---|
| ABI | `arm64-v8a`; `x86_64` para el emulador | Los teléfonos son ARM de 64 bits; el emulador de la CI es x86_64 |
| Android mínimo | API 29 (Android 10) | La regla de que solo la carpeta de bibliotecas puede tener programas (W^X) está asentada desde la API 29, y `posix_spawn` está en bionic desde la API 28 |
| Objetivo | API 37 | La más nueva, como la pone la plantilla de Tauri; las tiendas piden al menos la 35 |
