# Investigación de 50 fuentes torrent con música

**Fecha de la comprobación:** 29 de diciembre de 2026  
**Alcance:** fuentes e índices investigados para mejorar la búsqueda de canciones y álbumes en Aehter. No son 50 torrents concretos ni 50 proveedores integrados.

## Resultado ejecutivo

- **50 fuentes investigadas:** 8 integradas, 9 candidatas públicas, 21 manuales/caídas/bloqueadas/inestables, 6 retiradas o congeladas y 6 privadas.
- La aplicación consulta primero **PandaCD, Apibay, TheRARBG y Nyaa**. Si no hay una coincidencia fuerte de título o álbum, activa **TorrentsCSV, Knaben, TorrentDownload e Internet Archive**.
- Las canciones y los álbumes usan el mismo agregador; `searchAlbum()` delega en la búsqueda musical con el título del álbum.
- **No existe una fuente pública que garantice tener siempre cualquier canción.** El catálogo, la coincidencia de metadatos, las semillas, los pares y la red determinan el resultado.
- Las pruebas de búsqueda y de archivos `.torrent` no equivalen todavía a una descarga completa validada en el dispositivo.

## Integración realizada

| Etapa | Fuente | Formato | Función y evidencia |
|---|---|---|---|
| Primera | PandaCD | Torznab/XML | Música Creative Commons o autorizada; búsqueda por texto, artista y álbum. Se comprobó también un `.torrent` directo, HTTP 200 y contenido bencoded. |
| Primera | Apibay / The Pirate Bay | JSON | Catálogo general con categoría de audio; devolvió 20 filas para `Milo j`. |
| Primera | TheRARBG | JSON | Catálogo general; devolvió 50 filas y el álbum buscado de Milo J quedó primero. |
| Primera | Nyaa | RSS/XML | Medios asiáticos y música; útil para J-pop, anime y discografías relacionadas. |
| Respaldo | TorrentsCSV | JSON | Índice general; `Milo j` devolvió 0, mientras la consulta más amplia `Milo` devolvió 25. |
| Respaldo | Knaben | JSON mediante POST | Metabuscador; API válida con HTTP 200, aunque las consultas de Milo J probaron 0 coincidencias. |
| Respaldo | TorrentDownload | RSS/XML | Metabuscador general; el feed de `Milo j` respondió con 47 elementos. |
| Respaldo | Internet Archive | JSON + `.torrent` | Archivo digital; devolvió 30 elementos en la consulta general. Se validó un `.torrent` directo, HTTP 200 y bencoded. |

La selección de APIs parte de implementaciones públicas ya documentadas: FrostWire incluye Apibay, TorrentsCSV, Knaben, Nyaa, Internet Archive, BitSearch, TheRARBG y TorrentDownload; PandaCD aporta una API Torznab específica de música autorizada. [FrostWire](kimi-cite://web?url=https%3A%2F%2Fdocs.frostwire.com%2Ffrostwire-cli%2Flatest%2Fsrc%2Ffrostwire%2Fsearch.rs.html&text=Each%20engine%20is%20a%20URL%20for%20a%20query%20and%20a%20parser%20of%20the%20answer "citation"), [Prowlarr — PandaCD](kimi-cite://web?url=https%3A%2F%2Fraw.githubusercontent.com%2FProwlarr%2FIndexers%2Fmaster%2Fdefinitions%2Fv11%2Fpandacd.yml&text=PandaCD%20is%20a%20Public%20Tracker%20for%20MUSIC%20%28Creative%20Commons%20and%20artist-permitted%20content%29 "citation")

### Flujo de búsqueda

1. Construye consultas con `artista + título`, `título`, `artista + álbum` y `álbum`, además de variantes limitadas.
2. Ejecuta como máximo **tres consultas en la primera etapa**; los cuatro proveedores de cada consulta se ejecutan en paralelo.
3. Si no encuentra una coincidencia fuerte de título o álbum, ejecuta como máximo **dos consultas de respaldo** con los otros cuatro proveedores.
4. Deduplica por info hash, filtra coincidencias débiles, ordena por relevancia y semillas y conserva hasta 60 resultados.
5. La confirmación definitiva de una canción debe hacerse contra los archivos internos del torrent, no solamente contra el nombre del lanzamiento.

El filtro exige todas las palabras significativas y los números exactos; solo tolera una palabra ausente cuando hay cuatro o más términos significativos. Así se evita aceptar `ANTES DE LOS 20` como si fuera `Alejo ANTES DE 2024`.

## Las 50 fuentes investigadas

**Lectura de la tabla:** «catálogo oficial, sin prueba directa» significa que la fuente y su especialidad constan en una definición o catálogo mantenido por terceros, pero no se hizo una petición HTTP funcional a esa fuente durante esta investigación. «Integrada» describe código y pruebas actuales de Aehter, no disponibilidad permanente.

| # | Fuente | URL o catálogo | Tipo de música / acceso | Evidencia / estado | Decisión |
|---:|---|---|---|---|---|
| 1 | PandaCD | `pandacd.io`; Prowlarr | Creative Commons y música permitida; pública | Torznab HTTP 200; `.torrent` directo validado | **Integrada, primera etapa** |
| 2 | Apibay / The Pirate Bay | `apibay.org`; FrostWire | General y audio; pública | API JSON HTTP 200, 20 resultados | **Integrada, primera etapa** |
| 3 | TheRARBG | `therarbg.to`; FrostWire | General y música; pública | API JSON HTTP 200, 50 resultados | **Integrada, primera etapa** |
| 4 | Nyaa | `nyaa.si`; Prowlarr/FrostWire | Música y medios asiáticos; pública | Adaptador RSS integrado y ejercitado en pruebas reales | **Integrada, primera etapa** |
| 5 | TorrentsCSV | `torrents-csv.com`; Prowlarr/FrostWire | General; pública | HTTP 200; resultados variables según consulta | **Integrada, respaldo** |
| 6 | Knaben | `api.knaben.org`; Prowlarr/FrostWire | Metabúsqueda general; pública | HTTP 200 y esquema válido; 0 para los casos Milo J | **Integrada, respaldo** |
| 7 | TorrentDownload | `torrentdownload.info`; Prowlarr/FrostWire | Metabúsqueda general; pública | RSS HTTP 200, 47 elementos | **Integrada, respaldo** |
| 8 | Internet Archive | `archive.org`; Prowlarr/FrostWire | Audio histórico, directos y archivo; pública | JSON HTTP 200; `.torrent` directo validado | **Integrada, respaldo** |
| 9 | BitSearch | `bitsearch.eu`; FrostWire | General, incluida música; pública | Primer intento agotó tiempo; reintento HTTP 522 | No integrada por inestabilidad |
| 10 | SolidTorrents | `solidtorrents.eu`; FrostWire | General, música y libros; pública | HTTP 522 en la comprobación | No integrada por inestabilidad |
| 11 | Tokyo Toshokan | `tokyo-tosho.net`; Prowlarr | Medios japoneses y música; pública | Prueba directa HTTP 403 | **Candidata**, pendiente de acceso y adaptador |
| 12 | AniRena | Catálogo de investigación | Anime y música japonesa; pública | Catálogo investigado, sin prueba directa | **Candidata**, requiere validar endpoint |
| 13 | ACG.RIP | Prowlarr | Anime y contenido japonés; pública | Catálogo oficial, sin prueba directa | **Candidata**, nicho útil |
| 14 | Bangumi Moe | Prowlarr | Anime y música asociada; pública | Catálogo oficial, sin prueba directa | **Candidata**, nicho útil |
| 15 | Anime Tosho | `animetosho.org`; Prowlarr | Anime y música asociada; pública | Cierre anunciado: sin altas nuevas desde mayo de 2026; web/feed temporalmente con datos antiguos | **Congelada**, no construir integración nueva |
| 16 | BT.etree | `bt.etree.org`; Prowlarr | Bootlegs FLAC; pública | Definición oficial disponible; prueba directa HTTP 403 | **Candidata**, pendiente de acceso |
| 17 | Nipponsei | `nipponsei.minglong.org`; Prowlarr | Música japonesa; pública | Respondió una página de tracker, sin resultados útiles para la consulta | **Candidata**, requiere parser y caso válido |
| 18 | MixtapeTorrent | `mixtapetorrent.com`; Prowlarr | Mixtapes; pública | Catálogo oficial, sin prueba directa; definición basada en HTML y HTTP | **Candidata**, prioridad media-baja |
| 19 | 52BT | Prowlarr | Música y general; pública | Catálogo oficial, sin prueba directa; dominios variables y protección registrada | **Candidata**, pendiente de estabilidad |
| 20 | Uindex | `uindex.org`; Prowlarr | Música y general; pública | Catálogo oficial, sin prueba directa; protección Cloudflare documentada | **Candidata**, pendiente de acceso |
| 21 | NoNaMe Club | Prowlarr | Música, cine y TV; pública con variante de acceso | Catálogo oficial, sin prueba directa; requeriría adaptador HTML | No integrada; búsqueda manual/posterior |
| 22 | LimeTorrents | Prowlarr / Torrent-Api-py | General y música; pública | Scraper de terceros disponible; sin prueba directa | No integrada por frágil scraping/protecciones |
| 23 | 1337x | `1337x.to`; Prowlarr / Torrent-Api-py | General y música; pública | Cloudflare documentado; sin prueba directa | No integrada; no se eludió la protección |
| 24 | BTDigg | Directorios de buscadores torrent | DHT, general y música; pública | Directorio de investigación, sin prueba directa ni API estable validada | No integrada; solo referencia manual |
| 25 | EXT | `ext.to`; Torrent-Api-py | General y música; pública | Cloudflare documentado; sin prueba directa | No integrada; no se eludió la protección |
| 26 | Torlock | `torlock.com`; Torrent-Api-py | General y música; pública | Scraper de terceros disponible; sin prueba directa | No integrada por dependencia de HTML |
| 27 | TorrentFunk | `torrentfunk.com`; Torrent-Api-py | General y música; pública | Scraper de terceros disponible; sin prueba directa | No integrada por dependencia de HTML |
| 28 | YourBittorrent | `yourbittorrent.com`; Torrent-Api-py | General y música; pública | Scraper de terceros disponible; sin prueba directa | No integrada por dependencia de HTML |
| 29 | KickassTorrents.to | `kickasstorrents.to`; Prowlarr / Torrent-Api-py | General y música; clon público | Scraper de terceros disponible; sin prueba directa | No integrada; estabilidad y scraping pendientes |
| 30 | TorrentGalaxyClone | `torrentgalaxy.one`; Torrent-Api-py | General y música; clon público | Comparte software y gran parte del enfoque de TheRARBG; sin prueba directa | No integrada; redundante y dependiente de scraping |
| 31 | Snowfl | Directorios de buscadores torrent | Metabúsqueda general; pública | Listado de terceros, sin prueba directa ni API pública validada | No integrada; referencia manual |
| 32 | Torrends | `torrends.to`; directorios de buscadores | Metabúsqueda general; pública | Listado de terceros, sin prueba directa; dominios históricamente variables | No integrada; referencia manual |
| 33 | iDope | Directorios de buscadores torrent | Índice general y música; público | Listado de terceros, sin prueba directa ni API pública validada | No integrada; referencia manual |
| 34 | AIO Search | Directorios de buscadores torrent | Metabúsqueda general; pública | Listado de terceros, sin prueba directa; automatización no validada | No integrada; referencia manual |
| 35 | XTORX | `xtorx.com`; directorios de buscadores | Metabúsqueda general; pública | Listado de terceros, sin prueba directa; resultados redirigen a otros sitios | No integrada; referencia manual |
| 36 | TorrentSeeker | `torrentseeker.com`; directorios de buscadores | Metabúsqueda general; pública | Listado de terceros, sin prueba directa; búsqueda web agregada | No integrada; referencia manual |
| 37 | Veoble | Directorios de buscadores torrent | Metabúsqueda general; pública | Listado de terceros, sin prueba directa; dependencia histórica de búsqueda web | No integrada; referencia manual |
| 38 | Toorgle | Directorios de buscadores torrent | Metabúsqueda general; pública | Listado de terceros, sin prueba directa ni API pública validada | No integrada; referencia manual |
| 39 | Torrentz2 | Directorios de buscadores torrent | Metabúsqueda general; dominios/clones | Listados de terceros contradictorios; sin dominio oficial y API estable validados | No integrada por identidad/estabilidad incierta |
| 40 | Zooqle | Torrent-Api-py | General y música; histórica | El adaptador investigado la marca retirada, HTTP 410 en esa capa | **Retirada**, no integrar |
| 41 | MagnetDL | Torrent-Api-py | General y música; histórica | El adaptador investigado la marca retirada | **Retirada**, no integrar |
| 42 | GloDLS | Torrent-Api-py | General y música; histórica | El adaptador investigado la marca retirada | **Retirada**, no integrar |
| 43 | TorrentProject | Torrent-Api-py | Metabúsqueda general; histórica | El adaptador investigado la marca retirada | **Retirada**, no integrar |
| 44 | RARBG original | TorrentFreak | General y música; histórica | Cierre del servicio original en 2023; no confundir con TheRARBG o sucesores de marca | **Retirada**, no integrar |
| 45 | Redacted | Prowlarr | Música; privada | Catálogo oficial, sin prueba directa; requiere cuenta y credenciales | **Privada**, fuera del alcance anónimo |
| 46 | Orpheus | Prowlarr | Música; privada | Catálogo oficial, sin prueba directa; requiere cuenta y credenciales | **Privada**, fuera del alcance anónimo |
| 47 | JPopsuki | Prowlarr | Música asiática; privada | Catálogo oficial, sin prueba directa; requiere cuenta y credenciales | **Privada**, fuera del alcance anónimo |
| 48 | OpenCD | Prowlarr | Música asiática lossless; privada | Catálogo oficial, sin prueba directa; requiere cuenta y credenciales | **Privada**, fuera del alcance anónimo |
| 49 | DICMusic | Prowlarr | Música; privada | Catálogo oficial, sin prueba directa; requiere cuenta y credenciales | **Privada**, fuera del alcance anónimo |
| 50 | DimeADozen | Prowlarr | Bootlegs musicales; privada | Catálogo oficial, sin prueba directa; requiere cuenta y credenciales | **Privada**, fuera del alcance anónimo |

Prowlarr documenta las fuentes públicas especializadas y los trackers privados; el repositorio Torrent-Api-py aporta evidencia sobre scrapers, Cloudflare, redundancia y fuentes retiradas. Estas referencias no sustituyen las pruebas HTTP individuales. [Prowlarr](kimi-cite://web?url=https%3A%2F%2Fwiki.servarr.com%2Fprowlarr%2Fsupported-indexers&text=Indexers%20currently%20named%20as%20supported%20in%20the%20current%20nightly%20build%20of%20Prowlarr "citation"), [Torrent-Api-py](kimi-cite://web?url=https%3A%2F%2Fgithub.com%2FRyuk-me%2FTorrent-Api-py&text=Retired%20sites "citation")

## Distribución de la investigación

```mermaid
pie showData
    "Integradas" : 8
    "Candidatas públicas" : 9
    "Manuales, caídas, bloqueadas o inestables" : 21
    "Retiradas o congeladas" : 6
    "Privadas" : 6
```

## Caso Milo J: qué quedó demostrado y qué no

### Canción `ANTES DE LOS 20`

La búsqueda activó correctamente el respaldo general. El único candidato que superó el filtro fue:

```text
Milo J - La Vida Era Más Corta (2025) [MP3 320]
```

Ese torrent fue inspeccionado: info hash `AC1AF725E843DA1E1A2C51D022B5EBFCDF4B63B3`, 14 pistas, y **ninguna es `ANTES DE LOS 20`**. Por tanto, no se encontró una coincidencia exacta adicional para esa canción y no debe presentarse ese álbum como solución de descarga.

### Álbum `La Vida Era Más Corta`

La búsqueda por álbum sí encontró ese lanzamiento mediante TheRARBG. Esto valida la ruta de búsqueda de álbumes, no la presencia de cualquier canción atribuida al artista ni la finalización de su descarga.

### Control positivo autorizado

PandaCD encontró el álbum autorizado `Milo - bLACK`, incluida una versión MP3 con URL directa. La URL entregó un archivo `.torrent` válido; esto valida búsqueda y obtención de metadatos, pero **todavía no una descarga P2P completa en el dispositivo**.

## Verificación técnica

- **22 pruebas aprobadas**, incluidas búsquedas reales de canción y álbum, parsers y coincidencia de pistas.
- `flutter analyze` sobre los archivos modificados: **sin problemas**.
- `git diff --check`: sin errores de espacio; solo avisos de conversión futura LF/CRLF en archivos existentes.
- Evidencia local: `.debug/priority-source-probes.json`, `.debug/retry-source-probes.json`, `.debug/pandacd-probe.xml` y `.debug/torrent-url-verification.json`.
- No se compiló ni entregó un APK.

## Limitaciones y criterio de uso

1. **Encontrar no es descargar.** Un resultado puede carecer de semillas, tener metadatos incompletos, contener otra edición o no incluir la pista solicitada.
2. **Cero resultados no prueba que la fuente esté caída.** Puede significar que esa consulta no está indexada; por eso se distinguen HTTP válido, catálogo vacío, bloqueo y error de red.
3. **Los catálogos cambian.** Dominios, APIs, CAPTCHA y disponibilidad pueden variar después de esta comprobación.
4. **No se eludieron CAPTCHA, Cloudflare ni controles de acceso.** Los trackers privados quedaron documentados, pero no se probaron sin credenciales.
5. **Usar solo contenido autorizado.** PandaCD e Internet Archive permiten construir pruebas positivas con material Creative Commons, de dominio público o compartido con permiso; la tecnología BitTorrent no convierte cualquier contenido indexado en autorizado.

## Fuentes consultadas

- [Prowlarr — catálogo oficial de indexadores](kimi-cite://web?url=https%3A%2F%2Fwiki.servarr.com%2Fprowlarr%2Fsupported-indexers&text=Supported%20Trackers%20and%20Indexers%20as%20of "citation")
- [FrostWire — motores y parsers de búsqueda](kimi-cite://web?url=https%3A%2F%2Fdocs.frostwire.com%2Ffrostwire-cli%2Flatest%2Fsrc%2Ffrostwire%2Fsearch.rs.html&text=Engines%20run%20in%20parallel "citation")
- [Magneto — proveedor Knaben](kimi-cite://web?url=https%3A%2F%2Fdocs.rs%2Fmagneto%2Flatest%2Fsrc%2Fmagneto%2Fsearch_providers%2Fknaben.rs.html&text=The%20Knaben%20provider%20handles%20querying%20and%20parsing%20data%20from%20the%20Knaben%20API "citation")
- [Prowlarr — definición PandaCD](kimi-cite://web?url=https%3A%2F%2Fraw.githubusercontent.com%2FProwlarr%2FIndexers%2Fmaster%2Fdefinitions%2Fv11%2Fpandacd.yml&text=music-search%3A%20%5Bq%2C%20artist%2C%20album%2C%20genre%5D "citation")
- [Prowlarr — definición MixtapeTorrent](kimi-cite://web?url=https%3A%2F%2Fraw.githubusercontent.com%2FProwlarr%2FIndexers%2Fmaster%2Fdefinitions%2Fv11%2Fmixtapetorrent.yml&text=MixtapeTorrent%20is%20a%20Public%20Music%20site%20for%20MixTapes "citation")
- [Prowlarr — definición 52BT](kimi-cite://web?url=https%3A%2F%2Fraw.githubusercontent.com%2FProwlarr%2FIndexers%2Fmaster%2Fdefinitions%2Fv11%2F52bt.yml&text=52BT%20is%20a%20Public%20tracker%20for%20MOVIES%20%2F%20TV%20%2F%20MUSIC%20%2F%20GENERAL "citation")
- [Prowlarr — definición Uindex](kimi-cite://web?url=https%3A%2F%2Fraw.githubusercontent.com%2FProwlarr%2FIndexers%2Fmaster%2Fdefinitions%2Fv11%2Fuindex.yml&text=Uindex%20is%20a%20Public%20Torrent%20Tracker%20for%20MOVIES%20%2F%20TV%20%2F%20MUSIC%20%2F%20GENERAL "citation")
- [Prowlarr — definición BT.etree](kimi-cite://web?url=https%3A%2F%2Fraw.githubusercontent.com%2FProwlarr%2FIndexers%2Fmaster%2Fdefinitions%2Fv11%2Fbtetree.yml&text=BT.etree%20is%20a%20Public%20Tracker%20dedicated%20to%20Bootleg%20FLAC%20MUSIC "citation")
- [Prowlarr — definición Nipponsei](kimi-cite://web?url=https%3A%2F%2Fraw.githubusercontent.com%2FProwlarr%2FIndexers%2Fmaster%2Fdefinitions%2Fv11%2Fnipponsei.yml&text=Nipponsei%20is%20a%20Public%20site%20for%20MUSIC%20fresh%20from%20JAPAN "citation")
- [Anime Tosho — aviso oficial de cierre](kimi-cite://web?url=https%3A%2F%2Fanimetosho.org%2Fabout%2Fshutdown&text=This%20is%20advance%20notice%20that%20Anime%20Tosho%20will%20start%20shutting%20down%20permanently%2C%20beginning%20in%20May%202026 "citation")
- [Torrent-Api-py — scrapers, Cloudflare y fuentes retiradas](kimi-cite://web?url=https%3A%2F%2Fgithub.com%2FRyuk-me%2FTorrent-Api-py&text=An%20Unofficial%20API%20for%201337x%2C%20Piratebay%2C%20Nyaasi%2C%20Torlock "citation")
- [TorrentFreak — panorama y cierre de RARBG](kimi-cite://web?url=https%3A%2F%2Ftorrentfreak.com%2Ftop-torrent-sites%2F&text=The%20site%20gained%20popularity%20after%20the%20RARBG%20shutdown%20in%202023 "citation")
- [TechNadu — directorio de metabuscadores](kimi-cite://web?url=https%3A%2F%2Fwww.technadu.com%2Fbest-torrent-search-engines%2F31712%2F&text=Based%20on%20the%20criteria%20mentioned%20above%2C%20here%20are%20the%2016%20best%20torrent%20search%20engine%20sites%20in%202026 "citation")
