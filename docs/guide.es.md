# Reel

Editor de vídeo para macOS 15 o posterior, escrito en SwiftUI y AVFoundation.

[Descargar para Mac](https://marcopatino.dev/reel) · [Ver el ejemplo interactivo](https://marcopatino.dev/reel#internals) · [English guide](guide.md)

## Compilar

Con Xcode 16.4 y las herramientas de línea de comandos disponibles, ejecuta desde el directorio raíz.

```sh
swift test
bash scripts/build.sh
open output/Reel.app
```

La compilación usa Swift Package Manager, genera el icono, incluye los dos clips de ejemplo y firma localmente la app. Para desarrollo también puedes abrir Package.swift en Xcode. La compilación local no está notarizada.

## Primer proyecto

La guía de inicio permite probar **Low Tide** sin cuenta. Puedes volver a verla desde **Help → How Reel Works**. La edición manual, la reproducción y la exportación funcionan sin iniciar sesión. Las capas 3D generadas requieren Blender.

## Conectar ChatGPT

1. Abre **output/Reel.app**. En el inicio o sobre la barra de mensajes, pulsa **Connect ChatGPT**. También puedes pulsar ⌘, desde el editor.
2. Pulsa **Continue with ChatGPT**. En el navegador elige tu cuenta y permite a Reel usar tu plan. Si tu cuenta lo permite, puedes usar tu plan sin introducir una clave de API.
3. Vuelve a Reel. Comprueba el modelo y pulsa **Got it**. Reel elige GPT-6.3 Astra si aparece en tu catálogo. Si no figura, elige otro modelo de la lista. **Manage usage** abre los límites del plan en ChatGPT.
4. Si necesitas empezar otra vez, pulsa el nombre del modelo y elige **Sign out**. El navegador y Reel deben estar abiertos en el mismo Mac. Si caduca el proceso, vuelve a pulsar **Continue with ChatGPT**.

## Un proyecto y un chat de Codex

Con **Codex** activado, pulsa **Send** y después **Open in Codex** para seguir en el escritorio. También puedes empezar desde ese botón y enviar allí el primer mensaje. Espera a que termine cada petición antes de cambiar de aplicación. Reel recuerda el hilo al volver a abrir el proyecto. **Activity** muestra las peticiones de esta sesión de Reel. En el escritorio puedes consultar la conversación completa.

Necesitas un CLI de Codex reciente, conectado con `codex login`, y la misma carpeta local de Codex en ambas aplicaciones. Reel activa Codex al detectar la sesión local y recuerda tu elección. Usa **Project files → New Chat** para empezar otra conversación con los mismos archivos.

Reel mantiene una copia de trabajo en `~/Movies/Reel`. Al guardar actualiza el montaje, las versiones, las notas y la biblioteca. Codex tiene acceso a los medios completos, incluidas las partes recortadas, las capas ocultas, las pistas silenciadas, los adjuntos originales y las escenas de Blender disponibles. La selección indica sobre qué notas trabajar. El resto de notas también está en el proyecto. El CLI puede enviar contexto y resultados de comandos al modelo.

Con Codex activo, importa una carpeta dedicada al proyecto para incluir sus archivos auxiliares. Al importar un vídeo también se recogen archivos del mismo nombre como `toma.blend` y `toma.srt`. Arrastra archivos al mensaje o usa **+ → Add Project Files…** para añadir otros recursos. Elige solo material de confianza que quieras compartir. Se omiten archivos ocultos, algunas credenciales y cachés. Un MP4 por sí solo no contiene los modelos.

Abre **Project files → Show Project Folder** para acceder a la copia. Guarda en `Sources/` las escenas, scripts, texturas o fuentes que quieras reutilizar. Ambos clientes trabajan sobre la misma copia. Los cambios se mantienen separados de los originales externos. Las sesiones, adjuntos y renders se conservan en disco. **File → Disconnect Codex Folder** detiene las actualizaciones y conserva la carpeta.

Para las ediciones de escritorio, el README explica cómo devolver las pistas mediante `Inbox/Tracks.json`. Cuando Reel está libre y tienes abierta la versión correspondiente, aparece una vista previa. Compara con **Show original** y elige **Apply** o **Discard**. En las peticiones desde Reel, la herramienta de Blender permite inspeccionar la escena, ajustar transformaciones y renderizar los fotogramas necesarios. Usa **Show Blender File** en la pista para ver la escena devuelta.

Desde **Export → Share with ChatGPT…** puedes seguir exportando un vídeo con un acceso de vuelta. Elige **Video only** para compartir solo el vídeo, fotogramas de referencia y tiempos.

## Recuperar medios movidos

Cuando falte un archivo de la versión que abres, Reel te pedirá localizar el original. **File → Relink Media…** incluye también otras versiones y la biblioteca. Reel comprueba la compatibilidad de las pistas y los intervalos usados. Elige el original correcto, ya que otros vídeos de duración similar pueden ser compatibles. Las rutas se actualizan en todas las versiones al terminar. Cancelar la selección deja el proyecto intacto. Los archivos eliminados requieren una copia de seguridad.

## Medios y reproducción

1. Crea un proyecto con al menos un vídeo. En **Media** puedes importar vídeos, audio o una carpeta sin cambiar el montaje.
2. Pulsa **+** en la fila de un vídeo para añadirlo al final. Los dos cuadrados lo superponen en el instante actual. El **+** de un audio lo añade en ese instante. También puedes arrastrar la miniatura a un punto de la línea de tiempo para crear una pista nueva.
3. Pulsa o arrastra sobre las pistas para recorrer el vídeo. Los botones a los lados del reproductor permiten avanzar por fotogramas o saltar entre cortes. El zoom del visor es independiente del de la línea de tiempo.
4. Usa la cabecera de una pista adicional para ir a su inicio, ocultar el vídeo, ajustar el sonido, moverla al cabezal o quitarla. Cada cambio del montaje se guarda como una versión.

## Edición manual

- Haz clic derecho en el instante exacto del clip. Puedes dividirlo ahí, recortar desde el inicio hasta ese punto, recortar el final o eliminar el clip. También puedes pulsar las tijeras o ⌘B. Para quitar una escena dentro de una grabación larga, divide al inicio y al final, selecciona el fragmento central y pulsa borrar.
- En la pista de vídeo, el corte afecta también a su sonido vinculado. Para conservarlo, elige **Detach Audio** antes de cortar el vídeo. Puedes recortar, dividir, silenciar o eliminar solo el sonido haciendo clic derecho directamente en la forma de onda. Los fragmentos independientes aparecen en filas adicionales.
- Al eliminar un clip principal se cierra el hueco y se ajustan las notas. Pistas adicionales y música permanecen en sus tiempos y la salida termina al final de la pista principal. Si quitas el último vídeo, sigue disponible la biblioteca para añadir uno nuevo. Cada cambio crea una versión. ⌘Z recupera la anterior. Los originales se conservan.

## Editar por texto y anotaciones

- Abre tu proyecto desde **Recent Projects** para conservar sus notas. Pulsar el proyecto de ejemplo crea otra copia. Para empezar un vídeo nuevo arrastra los archivos al inicio.
- Arrastra sobre el visor para señalar una zona. Para anotar el instante actual, usa el botón de burbuja con **+** o pulsa ⇧⌘M. Para un intervalo, arrastra sobre la regla de tiempo o pulsa **Range** y arrastra sobre una pista. También puedes mantener Mayús mientras arrastras. Pulsa **Save** o Intro para guardar, o **Send** para enviar la nota junto a tu mensaje y los adjuntos seleccionados. Escape cancela la edición de esa nota.
- Todas las notas aparecen en la barra. Pulsa una para ir a su fotograma. Usa el círculo para incluirla o excluirla del mensaje y **…** para editarla o eliminarla. Puedes desplazarte en horizontal si hay muchas.
- En el **+** del chat elige **Attach Photos or Videos…** o arrastra los archivos a la barra. Puedes combinar hasta seis referencias con texto y notas. Comprueba las miniaturas y quita cualquier archivo con la ×. Si envías solo archivos, la IA los describe. Para usar un vídeo como clip, añádelo desde **Media**.
- Desde **+** también puedes adjuntar el fotograma actual o los de las notas solo para ese mensaje. Revisa el resumen sobre la barra y pulsa enviar. Si falta autorización, el borrador se conserva y puedes enviarlo al volver.
- En la misma barra verás la respuesta según llegue, las fases del trabajo y el tiempo transcurrido. En los renders de Blender verás también el número de fotogramas terminados y una miniatura del último. **Detener** conserva el mensaje y las notas. **Activity** permite revisar las últimas 30 peticiones mientras el proyecto permanezca abierto.
- Reel espera la respuesta completa y valida las operaciones antes de mostrar la vista previa. Usa **Show original** para comparar. **Apply** crea una versión y **Discard** vuelve al corte anterior.
- En **Export**, elige **Export Video…** para elegir resolución, formato (MP4 o MOV), fotogramas por segundo y códec (H.264 o HEVC). La ventana muestra las dimensiones reales antes de guardar. También puedes guardar una revisión HTML con el vídeo completo de esa versión y todas las notas. La selección de la barra solo filtra lo enviado a la IA.

## Consulta automática del montaje con Codex desactivado

Escribe directamente lo que quieres. La IA decide si necesita ver imágenes. «Quita los últimos dos segundos» se puede resolver con la duración. Para «Coloca una corona sobre el abejorro» el modelo puede pedir los instantes que necesita y continuar en el mismo mensaje.

- Reel empieza con el texto, los tiempos, las notas seleccionadas y tus adjuntos explícitos. El modelo puede pedir una sola tanda de hasta doce fotogramas concretos. Reel los reduce a un máximo de 960 píxeles de lado mayor e incluye el código de las capas generadas del corte activo. La barra indica el número de fotogramas y **Activity** muestra los instantes consultados.
- El modelo puede escribir un programa JavaScript para dibujar sobre una capa transparente. Cada capa puede durar hasta 15 segundos a un máximo de 30 fps. El movimiento se estima a partir de muestras. Los trazos, polígonos, elipses y textos permiten representar profundidad mediante proyección. No hay reconstrucción del fondo, máscaras automáticas, acceso a cada píxel o ejecución libre de Python.
- Reel compone la nueva pista y envía al modelo tres fotogramas de la composición. Se admite una corrección y otra revisión. Cada mensaje consume hasta cuatro consultas de la conexión seleccionada. Puedes detenerlo, comparar, descartar o aplicar para crear una versión. Después de aplicar, pide cambios sobre esa capa en el mismo chat.
- El programa se calcula en ReelDraw, un proceso independiente con JavaScriptCore, perfil de cómputo puro y límites de tiempo y tamaño. Solo devuelve instrucciones de dibujo. Reel las valida, las dibuja con Core Graphics y guarda un MOV ProRes 4444 en ~/Library/Application Support/Reel/Drawings. El proyecto conserva el código, los tiempos de las muestras y la evaluación del modelo. Abrir o exportar un proyecto reproduce las capas guardadas sin ejecutar su código.
- Para reproducir la prueba se utilizaron siete segundos desde el segundo 60,5 de [Bees on flowers](https://commons.wikimedia.org/wiki/File:Bees_on_flowers.webm), de J. M. Pearson, CC0. El vídeo se convirtió a H.264 a 25 fps.

### Capas 3D con Blender

Con Blender instalado en Aplicaciones, pide en el chat por ejemplo «Crea en Blender una abeja 3D que vuele por la parte superior durante 4 segundos». El modelo puede programar el movimiento y la forma de hasta 64 sólidos por fotograma. ReelDraw calcula sus posiciones, rotaciones, escalas y colores. Reel valida esos datos y el guion incluido construye una escena animada con fondo transparente en Blender. La aplicación conserva el archivo .blend junto a la capa de vídeo. Pulsa **…** en la cabecera de la pista y elige **Show Blender File**.

El motor admite esferas, cajas, cilindros, conos, toros e icosaedros con cámara ortográfica. La geometría se superpone a la grabación. El motor desconoce la profundidad y las oclusiones de los objetos filmados. Solo ejecuta en Blender el guion incluido en la aplicación.

## Vista previa rápida

Con Codex desactivado, activa **Fast preview** encima del mensaje para ver capas generadas y escenas de Low Tide a la mitad de la resolución de previsualización. **Render & Apply** genera la versión final en el Mac usando la misma geometría. **Discard** elimina el borrador sin renderizarlo de nuevo. Los cortes y las pistas importadas no requieren este paso.

## Versiones y anotaciones

- **Apply** crea una versión nueva. Las notas utilizadas se quedan en la barra como **Sent**. Pulsa su círculo para incluirlas de nuevo. Editar una nota vuelve a seleccionarla.
- Si envías únicamente notas, Reel inicia una petición sin arrastrar propuestas anteriores. Comprueba que cada nota tenga una operación asociada antes de preparar la vista previa. Una operación sin efecto o una respuesta incompleta conserva el borrador.
- Las flechas junto a la versión permiten deshacer y rehacer incluso al reabrir el proyecto. El menú muestra la duración y la versión de origen. Si editas V3 después de crear V4, el resultado es V5 y deshacer vuelve a V3. V4 sigue accesible. Al rehacer sin una rama elegida se abre la hija más reciente. En proyectos antiguos se toma la versión inmediatamente anterior como origen.

## Teclado

| Teclas | Función |
| --- | --- |
| ⌘N / ⌘O / ⌘I | Proyecto nuevo con archivos, abrir proyecto, importar a Medios |
| ⌘B / ⌫ | Dividir en el cabezal o eliminar la selección de la línea de tiempo |
| ⌘K / ⌃K | Buscar acciones de Reel para crear, abrir o guardar proyectos, exportar y gestionar la cuenta. Usa ↑ y ↓ para elegir, Intro para abrir y Esc para cerrar. |
| ⌘L | Escribir una petición |
| Espacio / ← / → | Reproducir o pausar y avanzar por fotogramas cuando no estás escribiendo |
| ⇧← / ⇧→ | Retroceder o avanzar cinco fotogramas |
| ⌘+ / ⌘− | Acercar o alejar la línea de tiempo |
| ⇧Z / ⌘0 | Encajar toda la línea de tiempo |
| A / ⇧⌘M | Marcar una zona o anotar el instante actual |
| ⌘Z / ⇧⌘Z | Deshacer o rehacer versiones, fuera del campo de texto |
| ⌘[ / ⌘] | Cambiar de versión |
| ⇧⌘S / ⌘E | Guardar el proyecto como archivo o abrir el menú de exportación |

## Privacidad y consumo

La sesión de ChatGPT usa el flujo oficial [OAuth con PKCE para aplicaciones de código abierto](https://developers.openai.com/siwc/token-sharing-open-source/sign-in). Reel verifica la respuesta, guarda la sesión en el llavero de macOS y permite renovarla o cerrarla. No accede a tus conversaciones de ChatGPT. Las peticiones se hacen a la API Responses con el modelo del catálogo de tu cuenta y la opción de almacenamiento desactivada.

Con Codex desactivado, en cada envío se incluyen la instrucción, hasta cuatro mensajes anteriores de la sesión, la estructura y los tiempos del montaje y las notas seleccionadas. La IA puede solicitar hasta doce imágenes del montaje automáticamente. Desde **+** también puedes adjuntar el fotograma actual o uno por instante anotado, hasta doce. Cada foto adjunta se convierte a JPEG. Cada vídeo adjunto aporta hasta seis fotogramas con sus tiempos. La IA no recibe el audio ni el vídeo completo. Consulta los [límites del plan](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations).

La alternativa de **Advanced options** utiliza una clave de API propia, que se conserva en memoria durante la sesión. Esa vía tiene facturación independiente. Reel nunca cambia automáticamente entre ambas.

Los proyectos se guardan automáticamente en \`~/Library/Application Support/Reel/Projects\` o donde elijas al guardar como. Contienen rutas a los medios, versiones y notas. Conserva los originales en su ubicación. Para revisar con otra persona usa el HTML, que excluye las rutas y otras versiones. La revisión admite hasta 90 MB de vídeo codificado.

## Escena 3D del ejemplo

En **Low Tide** puedes sustituir la tabla por otro objeto o añadir efectos en notas de tiempo. Se admiten rayo con trueno, estallido del objeto, ambos juntos y salida del sol. Se usa el fotograma más cercano a cada marca, a 24 fps.

Por ejemplo, marca un momento y escribe «Que caiga un rayo y estalle la botella». Añade una segunda nota al final con «Que aparezca el sol y dure un segundo más». Envía ambas. Para corregir una versión ya aplicada puedes escribir «Mueve el sol al segundo 3,5» o «Quita el sol». Se mantiene un evento de cada tipo. Se puede ampliar el final hasta tres segundos por petición y la duración máxima del render es de 15 segundos.

La escena sigue siendo editable si la divides o cambias la velocidad de los trozos del mismo plano con el mismo ajuste de sonido. Se conserva la música. Para combinar efectos con cortes, hazlo en dos mensajes. El rayo, la rotura del objeto y el amanecer de Marea baja necesitan la escena original. En vídeos importados se pueden generar nuevas capas 3D desde el chat. Los objetos generados se describen con geometría y colores validados. Reel ejecuta el guion incluido en la app.

Se requiere Blender 5 en /Applications y FFmpeg con libx264 en /opt/homebrew/bin o /usr/local/bin. Los renders se guardan en ~/Library/Application Support/Reel/Scenes. Se reutilizan fotogramas previos al efecto cuando es posible. El proceso puede tardar varios minutos.

## Alcance

La pista de vídeo principal marca la duración. Las capas adicionales conservan su instante de inicio y se recortan al final del montaje. Se editan desde la línea de tiempo. La IA edita la pista principal y la música. También puede crear y revisar sus propias capas desde el chat. El lienzo sigue la orientación del primer vídeo. La vista previa limita el lado mayor a 1920 píxeles y la exportación a 3840 píxeles. Quedan pendientes Claude, transcripción, generación 3D libre y seguimiento automático fotograma a fotograma.

El código de la aplicación se ofrece con la [licencia Apache 2.0](../LICENSE).
