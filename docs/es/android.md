# Launcher de Android

El launcher (`apps/launcher`, Tauri 2) también se compila como app de Android. En el teléfono hace lo mismo que en PC:
lee la imagen de disco del propio jugador con `dwx`, con las mismas pantallas, opciones y progreso, y deja el contenido
extraído listo para el juego. Nada del juego original va dentro de la app. La decisión está en la
[ADR 0027](../adr/0027-android-as-a-target.md). El juego va en el mismo APK, como segunda actividad en su propio
proceso: esta página termina en el [traspaso](#traspaso-al-juego), y
[android-launcher-bridge.md](android-launcher-bridge.md) describe la compilación de una sola app, la escritura del
contenido y el lado del juego.

## Qué lleva el APK

| Parte | En Android | De dónde sale |
|---|---|---|
| Launcher | `MainActivity`, la actividad de Tauri con la UI web del launcher | `apps/launcher` (el mismo crate que en PC, compilado como `libdwe_launcher.so`) |
| Lector de discos | `libdwx.so`: el programa `dwx` con nombre de biblioteca, uno por ABI | `apps/dwx`, compilado con el NDK |
| Juego | `DweActivity` (SDL, proceso `:game`) con `libdwe-game.so` y los paquetes del equipo | `apps/game`, preparado por `packages/tooling/stage_android_game.sh` |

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
   por ruta, así que el launcher primero copia los archivos elegidos, con su nombre, a `files/tmp/disc/`, tras comprobar
   el espacio libre (`GamePlugin.pickedOpen` entrega a Rust un descriptor por cada dirección). Una hoja CUE de la que no
   se eligieron todos los BIN se rechaza con los nombres que faltan. La copia aparece como un paso de la misma barra de
   progreso.
3. **Extraer.** Desde ahí es el flujo de PC sobre la copia: identificar, extraer, cocinar `base.pak`, los mismos
   errores (otra región, no es el juego, una imagen dañada) y los mismos resultados.
4. **Escribir.** El resultado cocinado se escribe en `files/content` con `DirectStorage` (hashes, diario, vuelta
   atrás: [android-launcher-bridge.md](android-launcher-bridge.md#escritura-del-contenido-directstorage)).
5. **Limpiar.** Al terminar la lectura, bien o mal, se borra la copia: ocupa lo mismo que el disco. El registro de
   instalación la sigue nombrando, así que cuando un `dwx` nuevo tiene que volver a leer el disco el launcher muestra
   el aviso de PC de que el disco se movió, y el jugador lo vuelve a elegir.

## Dónde viven los archivos

Todo está en el almacenamiento interno de la app (`Context.getFilesDir()`, privado y borrado con ella).
`MainActivity` pasa las carpetas a Rust por el entorno antes de que arranque el launcher (`DWE_ANDROID_FILES`,
`DWE_ANDROID_LIBS` y `DWE_ANDROID_GAME`), así que encontrarlas no necesita JNI. La carpeta de datos del launcher **es**
la propia `files/` (no una carpeta `dwe/` dentro), de modo que launcher y juego ven la misma estructura y una
instalación que ya tenía los datos del juego los conserva (decisión del 2026-11-30, véase la página del puente).

| Ruta (dentro de `files/`) | Qué |
|---|---|
| `config/indie-modding-games/dwe-launcher/settings.json` | Los ajustes del launcher (y el estado de add-ons y de la clave de la beta) |
| `content/base.pak` | El contenido extraído del jugador, cocinado (ADR 0017) |
| `content/install.yaml` | El registro de instalación: la versión del extractor y el disco del que se leyó |
| `packs/` | Los paquetes del equipo, copiados del APK por `DweActivity` |
| `logs/launcher.log` | El registro del launcher; la salida de `dwx` también va ahí |
| `saves/`, `settings.yaml` | Lo propio del juego |
| `tmp/disc/`, `stage/`, `retired/` | El trabajo del launcher mientras se lee y se escribe un disco |
| `game.running` | El bloqueo del juego: su pid mientras corre |

## Traspaso al juego

El juego es una actividad de esta misma app, así que lee `files/content` directamente. El contrato:

- **Descubrimiento.** La actividad del juego (`DweActivity`) declara un intent filter con la acción
  `org.indiemoddinggames.dwe.action.PLAY` y la categoría `DEFAULT`. `MainActivity` la busca en su propio paquete
  (`setPackage`) al arrancar y se lo dice al launcher con `DWE_ANDROID_GAME` (`1` si la encuentra **y** `libdwe-game.so`
  está en la carpeta de bibliotecas: un APK compilado sin el juego, como una ejecución a mano de la CI cuya compilación
  del juego falló, lleva solo el launcher y `dwx`).
- **Jugar.** Con el juego encontrado, *Jugar* (`GamePlugin.launchGame`) arranca esa actividad con el extra de tipo array
  de cadenas `org.indiemoddinggames.dwe.extra.ARGS`: la línea de órdenes que el launcher de PC pasa a `dwe-game`, es
  decir `--content <files>/content`, las opciones gráficas que eligió el jugador (o las del preajuste automático) y los
  argumentos extra. `DweActivity.getArguments()` entrega ese array al `main` del juego. El juego guarda sus partidas y
  ajustes por su cuenta, como en PC.
- **Sin el juego.** *Jugar* se sustituye por un botón desactivado *Aún no disponible en este dispositivo* y un aviso
  dice que el disco está leído y guardado. Instalar desde el disco sigue funcionando, así que el contenido espera al
  juego.
- **Al arrancar el juego** (`apps/game/src/launcher_hand_off.cpp`): un contenido que falta, o de otra versión del
  extractor, devuelve al jugador al launcher; si no, las imágenes propias del jugador (Ajustes > Imágenes) se suman a
  los mods y se pide a la pantalla la frecuencia de refresco elegida en el launcher.
- **Salida.** El juego cuenta sus problemas en su propio registro; al salir vuelve al launcher (`RestartActivity`).

Un juego publicado como otro paquete podría usar la misma acción sin `setPackage`, pero no podría leer el
almacenamiento privado del launcher: necesitaría un permiso de `FileProvider` sobre `content`. Un solo APK lo evita.

### Las elecciones del launcher en `settings.yaml`

El launcher escribe algunas elecciones del jugador en el `settings.yaml` del juego, y el juego las lee al empezar
(`apps/game/src/launcher_choices/`). Una clave que falta deja el valor por defecto.

| Clave | Valores | Por defecto | Qué hace el juego |
|---|---|---|---|
| `fps_limit` | `0` (ninguno), `30`, `60`; cualquier otro es ninguno | ninguno | Espera el resto de cada fotograma |
| `low_power` | `true`, `false` | apagado | Limita los fotogramas a 30 |
| `refresh_rate` | `0` (elige el sistema), `60`, `120`; cualquier otro es `0` | `0` | Pide esa frecuencia a Android |
| `touch_scale` | porcentaje, entre 70 y 130 | 100 | Tamaño de los botones en pantalla |
| `touch_opacity` | porcentaje, entre 30 y 100 | 100 | Opacidad de los botones en pantalla |
| `launcher_auto_start`, `launcher_download_on_notice` | `true`, `false` | sin escribir | Solo se conservan, para que el juego no las pierda al guardar el archivo |

Ninguna página del launcher escribe `refresh_rate`, `touch_scale` ni `touch_opacity`: las escribe la página de
opciones del propio juego (Tamaño de los botones y Opacidad de los botones en Interfaz, Frecuencia de actualización en
Gráficos, cada una solo donde aplica), que aplica el cambio al momento y lo guarda en el archivo.

## La activity del juego (`apps/game/android`)

`DweActivity` es la activity de SDL, a la que se le dice qué biblioteca tiene el juego (`dwe-game`; SDL va enlazado
dentro de forma estática, como en las otras plataformas) y que su punto de entrada es el `main` del propio juego (SDL
busca `SDL_main` por defecto). Es una fachada delgada: cada tarea vive en su propia clase del mismo paquete.

| Clase | Tarea |
|---|---|
| `DweActivity` | Ciclo de vida, enganches de SDL y los métodos que el juego llama por JNI |
| `PackInstaller` | Copia `assets/packs` del APK a `files/packs/` |
| `GameLock` | Escribe y borra `files/game.running` |
| `OrientationPolicy` | Elige la orientación que SDL puede pedir |
| `SensorSubscription` | Base de los dos oyentes de sensores: se registran al reanudar y se dan de baja al pausar |
| `HingeSensor` | El ángulo de la bisagra de un plegable |
| `ShakeDetector` | Cuenta las sacudidas del teléfono |
| `BatteryStatus` | El nivel de batería para el icono de la esquina del juego |
| `WindowSettings` | Pantalla completa y la frecuencia de refresco preferida |
| `Streams` | El único bucle de copia (sincronizado a disco) y archivos de texto pequeños |
| `DweConstants` | Valores compartidos con el launcher y el juego: la etiqueta del log, `game.running`, `packs` |
| `RestartActivity` | Vuelve al launcher cuando el juego termina |

El juego los llama por nombre y firma JNI (`apps/game/src/platform/android/ActivityMethods.hpp`), así que renombrar uno rompe
el juego sin aviso. Cada llamada pasa por `callActivity` (`platform/android/AndroidActivity.cpp`), que guarda la clase de la
actividad como referencia global y el id de cada método tras la primera búsqueda (ambos valen en cualquier hilo; el
`JNIEnv` se pide a SDL en cada llamada, porque es por hilo), limpia cualquier excepción de Java y libera sus
referencias locales. Una llamada fallida da lo que leen los sensores sin bisagra ni batería
(`platform/android/SensorFallbacks.hpp`); fuera de Android cada llamada dice que no hay actividad:

| Método | Firma | Respuesta |
|---|---|---|
| `tick` | `()V` | Una vibración corta al pulsar un botón táctil |
| `foldAngle` | `()F` | Grados, 180 abierto del todo y 0 cerrado; -1 sin sensor de bisagra |
| `shakeCount` | `()I` | Sacudidas desde que arrancó la app |
| `batteryState` | `()I` | Carga en porcentaje, más 1000 mientras carga; -1 si no se sabe |
| `setPreferredRefreshRate` | `(Ljava/lang/String;)Ljava/lang/String;` | `""` si se pidió, si no el problema |
| `restartToLauncher` | `()Ljava/lang/String;` | `""` si se lanzó, si no el problema |

- **Packs.** El juego lee archivos, así que antes de que arranque SDL los packs se copian a `files/packs/`, donde los
  busca `content::teamPacksCandidates`. La copia se salta mientras `files/packs/.installed` guarde el
  `lastUpdateTime` del APK, que cambia con cada instalación o actualización. Se borran los packs que traía un APK
  anterior y este ya no. Cada pack se escribe en `<nombre>.partial`, se sincroniza y se renombra, así que una copia
  cortada o un apagón nunca deja medio pack bajo un sello válido. Si la copia falla el juego arranca igual y su
  pantalla de primer arranque dice qué falta; la causa queda en logcat.
- **Cerrojo.** `files/game.running` guarda el pid del proceso del juego mientras corre. Se toma antes de reescribir
  los packs, así que el launcher (otro proceso de la app) nunca sustituye contenido ni packs bajo un juego en marcha;
  `android_content.rs` comprueba que el pid siga siendo el proceso `:game` de la app, así que el cerrojo que deja un
  proceso matado no cuenta.
- **Fin del proceso.** Cuando la activity termina se mata su proceso: un proceso en caché arrancaría la siguiente
  partida con los estáticos del motor de esta.
- **Volumen.** Las teclas de volumen mueven el volumen multimedia, no el del timbre.
- **Orientación.** Un teléfono, o la pantalla exterior de un plegable, se juega solo en horizontal (en cualquiera de
  los dos sentidos, nunca en vertical); una tableta o un plegable abierto gira libremente. La regla mira la pantalla
  entera (lado corto por debajo de 600 dp es pequeña), no la ventana: una ventana con bandas en la pantalla interior
  de un plegable se bloquearía en horizontal para siempre. SDL pide sus orientaciones en cada cambio de superficie,
  así que la regla sustituye lo que pida, y un cambio de configuración (plegar o desplegar) la vuelve a aplicar.
- **Bisagra.** El ángulo deja al juego reconocer la postura de DS (medio abierto, juego arriba, panel abajo). Es un
  sensor de cambios: tras una pausa se queda el ángulo anterior hasta que la bisagra se mueve.
- **Sacudida.** Sacudir carga el remate de combate (el machaqueo de L1/R1). Un filtro de paso bajo quita la gravedad
  del acelerómetro; cuenta un tirón por encima de 7 m/s², como mucho uno cada 120 ms.
- **Batería.** Se lee de la difusión fija `ACTION_BATTERY_CHANGED`, así que no se registra ningún receptor.
- **Pantalla completa.** Las barras del sistema se ocultan cada vez que la ventana gana el foco (deslizar desde el
  borde las muestra un momento); el juego dibuja bajo el recorte de la cámara (`layoutInDisplayCutoutMode` del tema).
- **Frecuencia de refresco.** 60 o 120 Hz, o 0 para que el sistema vuelva a elegir. Es una preferencia: una pantalla
  sin esa frecuencia mantiene la suya.
- **Vuelta al launcher.** `RestartActivity` corre en su propio proceso (`:restart`) con un tema transparente. El juego
  guarda, la lanza con su pid y termina; ella consulta `/proc/<pid>` cada 100 ms y detiene el juego a los 4 s si sus
  hilos de audio o red lo retienen, después trae al frente la activity de inicio de la app con `REORDER_TO_FRONT` (no
  `CLEAR_TASK`: el proceso y la página del launcher siguen como los dejó el jugador) y mata su propio proceso.

## Qué es solo de escritorio

| Función de PC | En Android |
|---|---|
| Descargar, actualizar y volver atrás el juego | Oculto: no hay paquetes del juego para Android que descargar; el juego va en el APK |
| Que el launcher se actualice solo | Oculto: el APK se actualiza entero, fuera del launcher |
| La comprobación de la GPU, los pasos gráficos, el modo de arranque y las páginas de controladores | Sustituido: la versión de Vulkan que declara el teléfono y el nombre de su GPU dan la comprobación, y un preajuste gráfico automático (`graphics_preset/`) las opciones; sin páginas de controladores ni pasos |
| Argumentos y variables de entorno extra para el juego | Los argumentos llegan al juego; las variables de entorno no (el juego arranca por un intent) |
| Mover la carpeta de datos, abrir la carpeta de registros | Desactivado: el almacenamiento es privado y fijo |
| La clave de la beta guardada en el llavero del sistema por launchers antiguos | No se lee: Android no tiene ese llavero; funciona una clave incluida en el launcher |
| Noticias, la búsqueda de versiones, los ajustes, los idiomas | Como en PC |
| Add-ons | Se listan, se activan y desactivan y funcionan como en PC; instalar uno desde un archivo necesita la misma copia que el disco y llega después |
| Las imágenes propias del jugador | Después: necesitan un selector de carpetas |

El backend del launcher decide esto por plataforma (`cfg(target_os = "android")`) y el estado que envía a la página
dice que corre en Android (`platform` es `android-aarch64` o `android-x86_64`), que la página usa para ocultar lo que
no aplica. Cada texto nuevo está en los nueve idiomas.

## Compilación

`.github/workflows/android.yml` genera los APK en los runners de GitHub; los contenedores del proyecto no tienen el SDK
de Android. No tiene disparador propio en `main`: `release.yml` lo llama (`workflow_call`) en cada release cuyos APK
cambiaron, así que un merge los compila una sola vez, y *Actions → Android → Run workflow* los compila a mano.

El APK de la CI es la app entera, como la compila `packages/tooling/android.sh` en la máquina de quien desarrolla: el launcher,
la biblioteca del motor, el `dwx` del teléfono y los paquetes del equipo cocinados. Cada trabajo de compilación ejecuta
`packages/tooling/android/build_ci.sh <preset>` en la imagen de desarrollo, con su propia caché binaria de vcpkg y su caché del
compilador (`vcpkg-android-<abi>-`, `ccache-android-<abi>-`; las copias más viejas se borran, así que queda una por
trabajo):

1. **build** (tres trabajos en paralelo):
   - `arm64-v8a` y `x86_64` (presets `android-arm64-game`, `android-x64-game`): el NDK y los triplets propios de vcpkg
     `arm64-android-libcxx` y `x64-android-libcxx` compilan `libdwe-game.so` y el `dwx` del teléfono (targets `game` y
     `dwx_cli`, con `DWE_PACKAGE`, el manifiesto raíz con SDL3 y el resto de las bibliotecas del juego). Las
     herramientas del host (slangc para los shaders) salen del triplete `x64-linux-libcxx-release`.
   - `host` (preset `linux-dwx`): un `dwx` para el runner, `DWE_DWX_ONLY` con el manifiesto `packages/tooling/android/vcpkg.json`,
     cocina los paquetes del equipo en archivos `.pak` (`packages/tooling/package/cook_team_packs.sh`); no llevan nada leído de un
     disco, así que los mismos bytes sirven para los dos ABI.
2. **apk**: `packages/tooling/stage_android_game.sh <build> <abi>` prepara para cada ABI `libdwe-game.so` y `libdwx.so` sin
   símbolos en `jniLibs/<abi>`, y los paquetes y `EXTRACTOR_VERSION` en los assets. Después JDK 17, el SDK de Android,
   los targets de Rust para Android y la CLI de Tauri compilan el launcher (`tauri android build --debug`) alrededor,
   firmado con la clave de depuración y sin la información de depuración de Rust.
   Como los launchers de los ordenadores, lleva la pasarela de la beta, la clave de la beta, los enlaces y la clave pública que
   comprueba los paquetes del equipo (las variables del repositorio y `DWE_BETA_KEY`), y un paso comprueba que estén en
   `libdwe_launcher.so`. Un APK por ABI forma el artefacto `launcher-android`:
   `dwe-launcher_<versión del launcher>_android-arm64.apk` y `dwe-launcher_<versión del launcher>_android-x86_64.apk`.

### En las releases

Cada release (`release.yml`, apps/docs/es/modules/apps/launcher.md) lleva los dos APK, cada uno con su `.sig` como los demás
archivos del launcher, y promoverla a la release estable los conserva. Plan decide con
`packages/tooling/ci/launcher_reuse.sh --android` si se compilan de nuevo: solo cuando cambió algo de lo que se compilan desde la
release anterior (el launcher, los paquetes del juego y de `dwx` con todo aquello de lo que dependen, como los lista
`packages/tooling/packages.py inputs 'game...' 'dwx...'` sin sus pruebas, el contenido, los archivos de la toolchain, la imagen de
desarrollo, los scripts de Android, `android.yml` o `release.yml`), o cuando esa release no los tiene o no llevan los
valores de esta ejecución. Si no, se publican otra vez sus APK tal cual. Como los APK llevan el juego, la mayoría de los
merges los recompilan: los trabajos de compilación corren junto a los demás de la release, así que con las cachés
calientes esa release dura unos 20 minutos, y con la caché de vcpkg fría (un port, un triplete o una imagen nuevos) cerca
de una hora, una vez. El trabajo `android` corre en ubuntu
junto a los demás, y solo el trabajo publish tiene el keystore: firma otra vez con la clave de release (`apksigner`) los APK
compilados en esa ejecución, comprueba que todos, también los reutilizados, llevan el juego (`libdwe-game.so`,
`libdwx.so`, `assets/packs/game.pak`, `assets/EXTRACTOR_VERSION`) y solo el certificado de esa clave,
y después los firma para la release como los demás archivos. Siguen siendo compilaciones de depuración (el tipo `debug` de
Gradle, depurable) con otra firma: el tipo `release` activa R8, que necesitaría reglas para conservar el Java al que SDL y el
juego llaman por JNI y una prueba en un teléfono.

Android solo instala una actualización firmada con la misma clave que la app instalada. La clave de depuración es nueva en
cada ejecución de la CI, así que un APK firmado con ella nunca actualiza al anterior; la clave de release es fija.

**El keystore de release**, creado una vez, en un ordenador de confianza y fuera del repositorio:

```bash
keytool -genkeypair -keystore dwe-release.jks -storetype PKCS12 -alias dwe -keyalg RSA -keysize 4096 \
  -validity 36500 -dname "CN=dwe"
```

Pide una contraseña; un keystore PKCS12 la usa también para la clave, como espera `release.yml`. Después, en GitHub
(*Settings → Secrets and variables → Actions*):

- `DWE_ANDROID_KEYSTORE`: el keystore en base64, en una línea (`base64 -w0 dwe-release.jks`);
- `DWE_ANDROID_KEYSTORE_PASSWORD`: su contraseña.

Mientras falte alguno, el plan de `release.yml` se detiene con un mensaje que los nombra y no se publica nada.

**Guarda una copia del keystore y de su contraseña** (un gestor de contraseñas, una copia sin conexión). Si se pierde,
ningún APK nuevo puede actualizar la app instalada: cada jugador tiene que desinstalarla, perdiendo lo que guarda la app (el
contenido, las partidas y los paquetes), e instalar la nueva. Si se filtra, cualquiera puede publicar una actualización para
las apps instaladas: hay que cambiarlo, con el mismo coste de desinstalar.

### La compilación de desarrollo (`packages/tooling/android.sh`)

`packages/tooling/android.sh` es la entrada (comandos `doctor`, `build`, `package`, `install`, `run`, `log` y `all`, el de
por defecto; `--help` lista las opciones). Sus partes viven en `packages/tooling/android/`, un archivo por tarea:

| Archivo | Tarea |
|---|---|
| `lib.sh` | Constantes (paquete, activity, preset, ABI, rutas) y búsqueda de herramientas: SDK, NDK, `llvm-strip`, `dwx` del equipo, CLI de Tauri, el APK más nuevo, el cerrojo de compilación |
| `doctor.sh` | La comprobación de herramientas: una tabla de filas etiqueta, sonda, necesidad y pista que recorre un solo bucle |
| `build.sh` | `cmake --build` de `game` y `dwx_cli` |
| `package.sh` | Prepara las fuentes, el `dwx` del teléfono y el juego, ejecuta `tauri android build` y comprueba el APK |
| `device.sh` | Elige el teléfono, instala, arranca y lee su registro |
| `build_ci.sh` | Las compilaciones de la CI en la imagen de desarrollo: el juego y `dwx` de un ABI, o el `dwx` del host que cocina los paquetes |

`packages/tooling/stage_android_game.sh` también carga `lib.sh`. De qué protegen los scripts:

- cmake quiere el NDK en la forma del sistema (`C:\...` en Windows) y el empaquetador en la del shell (`/c/...`);
  se desactiva la reescritura de rutas de Git Bash (`MSYS_NO_PATHCONV`) para que las rutas reales de Windows lleguen
  a las herramientas del SDK.
- Una compilación que falla en silencio dejaría el APK viejo: cada paso falla en voz alta, y el APK tiene que ser más
  nuevo que la biblioteca del motor, su Java, los packs preparados y las fuentes del launcher.
- Dos compilaciones a la vez se rompen entre sí: `build/android.lock` deja correr una.
- Solo instala el paquete de esta app, encima de sí mismo (`adb install -r`): nunca borra datos ni desinstala. Los
  paquetes antiguos de este trabajo (`com.indiemoddinggames.dwe`, `org.indie_modding_games.dwe_launcher`) no se tocan.
- Sin dispositivo listado busca la depuración inalámbrica por mDNS, cuyo puerto cambia.
- El CLI de Tauri es `cargo tauri`, `tauri` en el `PATH`, `DWE_TAURI_CLI=<ruta>` o `~/.dwe-tools/tauri-cli`
  (`npm install @tauri-apps/cli@2`); la tarea de Rust de Gradle ejecuta `tauri` por nombre, así que un CLI hallado
  por ruta se pone en el `PATH`. Cargo necesita el destino `aarch64-linux-android`.
- Entorno: `ANDROID_HOME` / `ANDROID_SDK_ROOT` (o la carpeta de Android Studio), `DWE_ANDROID_NDK` /
  `ANDROID_NDK_HOME` (si no, el NDK más nuevo del SDK), `VCPKG_ROOT`, `ANDROID_SERIAL`, `DWE_DWX`.
- El launcher ejecuta su propio `dwx`: el del teléfono, sin símbolos, va a `jniLibs` como `libdwx.so` (una app solo
  puede ejecutar programas de su carpeta de bibliotecas) y su versión del extractor a `assets/EXTRACTOR_VERSION`. Las
  fuentes del launcher se copian del pack del juego. Nada de eso está versionado (`gen/android/app/.gitignore`).

## El NDK y C++26

`dwx` es C++26 compilado con Clang y libc++ 22 en PC ([ADR 0002](../adr/0002-cpp26.md)). El NDK trae su propio
Clang y su libc++ de una misma revisión de LLVM; se usa el **NDK r30** (`30.0.16248370`, LLVM `clang-r574158c`, la
rama de desarrollo de LLVM 22), con `c++_static` (libc++ enlazada dentro de `libdwx.so`, como libc++ se enlaza
estática en Linux y macOS), Android 13 (API 33) como mínimo de la app (el del juego) y páginas de 16 KB. Cuando va por detrás de lo que usa el
código, en este orden: un shim pequeño en `core`, como el que el motor tiene para `std::from_chars` de coma flotante
con la libc++ antigua de Apple (`core/number_text.hpp`); un NDK más nuevo; o nuestro propio Clang y libc++ compilados
para Android contra el sysroot del NDK, como hace `packages/tooling/package/macos_cross_libs.sh` para los Mac Intel.

La parte de CMake vive en `packages/tooling/cmake/toolchains/android-ndk-libcxx.cmake`, compartida por los presets del motor
y los tripletes `arm64-android-libcxx` y `x64-android-libcxx`:

- `packages/tooling/cmake/find_android_ndk.cmake` busca el NDK: `DWE_ANDROID_NDK`, luego `ANDROID_NDK_HOME`, luego el NDK más
  nuevo del SDK (`ANDROID_HOME`, `ANDROID_SDK_ROOT` o la carpeta de Android Studio en Windows). Se detiene con un
  mensaje claro antes de que la detección de compiladores de CMake o de vcpkg falle con otro que no tiene que ver, y
  exporta `ANDROID_NDK_HOME`, que lee el toolchain de Android del propio vcpkg.
- Para un port de vcpkg el toolchain hace lo que hace `scripts/toolchains/android.cmake` de vcpkg, porque vcpkg no
  pasa `VCPKG_ROOT` al proceso que compila un port. El ABI sale del triplete y el nivel de API de su
  `VCPKG_CMAKE_SYSTEM_VERSION`. El ensamblador de los ports (el código NEON de aom) se compila con el Clang del NDK,
  que no trae un `as` suelto; `find_library` ignora la carpeta `lib` del propio NDK; y las opciones del triplete
  llegan a los proyectos de prueba de compilación.
- La compilación propia del motor no tiene triplete: el toolchain fija la API 33 (el motor llama directamente a
  funciones de Vulkan 1.3, que el `libvulkan.so` del NDK exporta desde ese nivel) y `arm64-v8a` salvo que el preset
  nombre otro ABI (`android-x64-game` nombra `x86_64`).
- Los tripletes añaden `-ffile-prefix-map` para dejar fuera de los programas la carpeta de la máquina que compila,
  salvo si esa carpeta tiene un espacio: la opción llega al compilador sin comillas y se partiría.

## Versiones y dispositivos

| Elemento | Elección | Por qué |
|---|---|---|
| ABI | `arm64-v8a`; `x86_64` para el emulador | Los teléfonos son ARM de 64 bits; el emulador de la CI es x86_64 |
| Android mínimo | API 33 (Android 13) | El juego necesita Vulkan 1.3, que traen los teléfonos con Android 13. El launcher solo funcionaría desde la API 29 (la regla de que solo la carpeta de bibliotecas puede tener programas está asentada ahí, y `posix_spawn` está en bionic desde la API 28): la API 29 de la ADR 0027 es la del launcher solo |
| Objetivo | API 37 | La más nueva, como la pone la plantilla de Tauri; las tiendas piden al menos la 35 |
