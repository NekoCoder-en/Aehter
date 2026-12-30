# Funcionamiento actual de Aether Player

**Proyecto:** Aehter  
**Versión declarada:** 1.2.0+3  
**Actualizado:** 29 de diciembre de 2026  
**Plataforma principal de trabajo:** Android / Flutter

Este documento describe el comportamiento que tiene actualmente el código. La disponibilidad de una descarga depende de YouTube, Internet Archive, la red y de que el contenido exista en esas fuentes.

## 1. Inicio y estructura general

Al abrir la aplicación:

1. Se inicializan los servicios de Flutter y la reproducción en segundo plano.
2. Se cargan las playlists guardadas.
3. Se registran con Provider los gestores de audio, descargas, playlists y torrents.
4. Se solicitan permisos de audio/almacenamiento y notificaciones.
5. Se carga la biblioteca local y se muestra `HomeScreen`.

La interfaz utiliza un tema oscuro y contiene principalmente:

- **Inicio:** música local, búsqueda dentro de la biblioteca, filtro por carpeta, orden alfabético e índice lateral.
- **Explorar:** búsqueda de canciones, videos y álbumes mediante YouTube Music, vistas previas y descargas.
- **Biblioteca:** playlists, favoritos, canciones ocultas y videos locales.
- **Reproductor:** mini-player, pantalla completa, cola, aleatorio, repetición, letras y reproducción en segundo plano.
- **Descargas:** tareas individuales y álbumes agrupados, con progreso, errores, cancelación y reintento.

## 2. Reproducción y biblioteca

`AudioManager` centraliza la reproducción para que la interfaz no manipule directamente el reproductor.

Funciones actuales:

- Reproducción local y controles desde la notificación de Android.
- Reproducción en segundo plano.
- Vista previa de resultados remotos sin sustituir permanentemente la música que estaba sonando.
- Cola basada en la lista y el filtro visibles en Inicio.
- Modo aleatorio y modos de repetición.
- Favoritos y playlists guardadas en `playlists.json`.
- Canciones ocultas o eliminadas registradas para que no reaparezcan al actualizar.
- Metadatos y portadas guardados en `metadata_registry.json` y en la carpeta local de portadas.
- Sincronización de portadas, actualización manual y respaldo/restauración.
- Letras y visualización sincronizada tipo karaoke cuando existe una letra compatible.
- Lista y reproducción de videos descargados.

## 3. Explorar y obtener calidades

Al buscar en Explorar, la aplicación consulta YouTube Music y presenta canciones, videos o álbumes.

Antes de descargar un resultado se puede:

- Reproducir una vista previa de audio.
- Abrir el selector de calidades de audio y video.
- Abrir un álbum para consultar sus pistas y descargarlas como un grupo.

Para obtener los streams de YouTube se prueban varias estrategias de extracción. Si YouTube responde con una restricción como **“Sign in to confirm you’re not a bot”**, se produce `YoutubeBlockedException` y se activa el respaldo directo de Internet Archive durante la descarga.

Si no se pueden cargar las calidades, la pantalla ofrece:

- **Reintentar** YouTube.
- **Descargar audio directo** mediante el flujo de respaldo.
- **Descargar video directo** mediante el flujo de respaldo.

Estas dos últimas opciones vuelven a entrar por el servicio normal de descarga; Internet Archive se utiliza cuando YouTube confirma el bloqueo.

## 4. Descarga de audio

### Ruta principal: YouTube

1. Se comprueban los permisos.
2. Se obtiene el manifiesto de streams.
3. Se selecciona la calidad pedida o la mejor pista de audio compatible disponible.
4. El contenido se descarga a un archivo temporal.
5. Se convierte o copia a **M4A**.
6. Se escriben título, artista, álbum y portada.
7. Se registra el archivo en `AudioManager`.
8. Se precarga la letra cuando sea posible.
9. Se notifica al escáner multimedia de Android.
10. La tarea se marca como completada.

En Android, el destino preferido es:

```text
/storage/emulated/0/Music/AppRec/
```

Si esa ubicación no está disponible, se utiliza almacenamiento de la aplicación.

### Respaldo: Internet Archive por HTTPS

El respaldo automático posterior a YouTube **ya no utiliza torrents**.

Cuando aparece `YoutubeBlockedException`:

1. Se construyen consultas con título, artista y, cuando existe, álbum.
2. Se consulta `archive.org/advancedsearch.php`.
3. Se obtienen los metadatos de los elementos candidatos.
4. Se revisan los archivos reales de cada elemento.
5. Se exige una coincidencia de título y artista suficientemente confiable.
6. Se elige un archivo de audio compatible: MP3, FLAC, M4A, OGG, Opus o WAV.
7. Se descarga por HTTPS con progreso y cancelación.
8. Se comprueba que el tamaño recibido coincida con los metadatos.
9. El archivo pasa por la misma finalización que una descarga de YouTube: M4A, etiquetas, portada, biblioteca y escáner multimedia.

Si no existe una coincidencia verificada o fallan los candidatos, la tarea termina con un mensaje de error. **No se descarga un resultado distinto solamente porque aparezca en la búsqueda.**

Internet Archive no contiene todas las canciones comerciales. Por tanto, un bloqueo de YouTube más una búsqueda sin coincidencias significa que ese intento no se puede completar con las fuentes actuales.

## 5. Descarga de video

### Ruta principal: YouTube

La aplicación admite:

- Un stream con video y audio ya combinados.
- Un stream de video y otro de audio separados, que se descargan y combinan antes de guardar.
- Selección de calidad cuando el manifiesto la proporciona.

El video se guarda y se envía al escáner multimedia. El destino preferido en Android es:

```text
/storage/emulated/0/Movies/AppRec/
```

### Respaldo: Internet Archive

Si YouTube bloquea el video:

1. Se elimina cualquier archivo parcial del intento anterior.
2. Se busca un elemento de tipo `movies`.
3. Se valida título y artista cuando este último se conoce.
4. Se acepta únicamente un MP4/M4V compatible con el guardado actual.
5. Se descarga por HTTPS, se verifica su tamaño y se copia al destino de videos.
6. Se escanea el archivo final y se completa el progreso.

Un MKV u otro contenedor no se renombra falsamente como MP4.

## 6. Descarga de álbumes

Los álbumes se gestionan como un grupo de tareas de audio:

1. Se crea el progreso agrupado del álbum.
2. Se agregan sus pistas a la cola.
3. Las canciones que ya existen en la biblioteca no se vuelven a descargar.
4. Cada pista pendiente intenta primero YouTube.
5. Si YouTube bloquea esa pista, intenta su propio respaldo directo en Internet Archive.
6. El progreso total combina canciones existentes, completadas, pendientes y fallidas.
7. Las pistas con error pueden reintentarse sin reiniciar todo el proceso manualmente.

**Ya no se invoca automáticamente un torrent para el álbum completo cuando YouTube falla.**

## 7. Cola, progreso, cancelación y errores

`DownloadManager` procesa la cola y evita duplicar tareas activas del mismo contenido.

- El progreso se actualiza cuando cambia el porcentaje visible.
- Cancelar utiliza `CancelToken` y retira la tarea correspondiente.
- Cancelar un álbum no debe cancelar una copia independiente agregada por separado.
- Reintentar restablece progreso, error y token de cancelación.
- Los errores de Internet Archive se muestran con un mensaje legible.
- Las descargas terminadas actualizan el índice local y recargan la biblioteca.

## 8. Estado del motor torrent

El motor torrent sigue existiendo como una funcionalidad independiente:

- `TorrentService` conserva el motor y las descargas manuales.
- `TorrentProvider` mantiene su estado para la interfaz.
- `TorrentScreen` permite trabajar con magnets y archivos `.torrent`.
- `TorrentSearchService` conserva las fuentes y los parsers implementados.
- `DownloadService.downloadAlbumViaTorrent()` sigue disponible como función pública para usos futuros.
- Las pruebas de búsqueda y emparejamiento de pistas torrent se conservaron.

Lo que se eliminó fue **su conexión automática con el respaldo posterior a YouTube**, tanto para canciones como para álbumes. Esto no impide usarlo manualmente o conectarlo después a otra función.

## 9. Persistencia local

Datos principales:

| Datos | Ubicación lógica |
|---|---|
| Audio descargado | `Music/AppRec/` en Android |
| Video descargado | `Movies/AppRec/` en Android |
| Playlists y favoritos | `playlists.json` en documentos de la aplicación |
| Metadatos de la biblioteca | `metadata_registry.json` |
| Portadas locales | Carpeta `covers/` en documentos de la aplicación |
| Eliminadas/ocultas y otras preferencias | `SharedPreferences` |
| Archivos temporales de descarga | Directorio temporal de la aplicación |

## 10. Limitaciones conocidas

- YouTube puede exigir verificación anti-bot y bloquear temporalmente la obtención de streams.
- Reintentar o cambiar de red puede ayudar, pero no garantiza el desbloqueo.
- Internet Archive tiene cobertura limitada y puede no contener una canción o video solicitado.
- Una búsqueda sin coincidencias termina con error; no existe actualmente una tercera fuente directa automática.
- Encontrar un torrent no garantiza que tenga fuentes activas ni que avance una descarga P2P.
- La validación de archivos reduce resultados incorrectos, pero ningún sistema de metadatos es infalible.
- Las pruebas de red dependen del estado de servicios externos y pueden variar con el tiempo.

## 11. Verificación realizada

Después de incorporar el respaldo directo:

- **36 pruebas aprobadas**, incluyendo las pruebas nuevas y las anteriores de torrent.
- Se comprobó una búsqueda y descarga real de un MP3 público de Internet Archive por HTTPS.
- El archivo de prueba transfirió **198 658 bytes** y superó la validación de tamaño.
- El análisis estático de los archivos revisados terminó **sin problemas**.
- `git diff --check` no encontró errores de espacio; Git solo mostró avisos informativos de conversión LF/CRLF.
- No se compiló ni se entregó un APK durante ese cambio.

## 12. Archivos principales del flujo actual

```text
lib/main.dart
lib/screens/home_screen.dart
lib/screens/explore_screen.dart
lib/screens/library_screen.dart
lib/screens/torrent_screen.dart
lib/services/audio_manager.dart
lib/services/download_manager.dart
lib/services/download_service.dart
lib/services/internet_archive_download_service.dart
lib/services/youtube_stream_service.dart
lib/services/torrent_service.dart
lib/services/torrent_search_service.dart
lib/services/playlist_manager.dart
lib/services/lyrics_service.dart
lib/services/cover_backup_service.dart
lib/providers/torrent_provider.dart
test/internet_archive_download_service_test.dart
test/torrent_search_service_test.dart
test/torrent_track_matcher_test.dart
```
