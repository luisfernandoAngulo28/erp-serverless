# Preguntas de Defensa — ERP Inteligente (Presentación 6)

Respuestas respaldadas con **fragmentos de código exactos y actualizados** del proyecto.

---

## 1. ¿Muéstreme el path donde tiene el modelo?

El proyecto tiene **dos modelos locales** — ambos corren en el dispositivo, sin internet.

### A. Modelo de Lenguaje (Qwen2.5-3B — LLM para ReAct)
`on_device_llm_service.dart` busca el archivo en múltiples rutas de forma automática:

```dart
// on_device_llm_service.dart
static const String _modelFileName = 'Qwen2.5-3B-Instruct-Q4_K_M.gguf';

static const List<String> _modelAltNames = [
  'Qwen2.5-3B-Instruct-Q4_K_M.gguf',
  'qwen2.5-3b-instruct-q4_k_m.gguf',
];

// Rutas donde busca automáticamente en el teléfono
static const List<String> _searchDirs = [
  '/storage/emulated/0/Download',
  '/sdcard/Download',
];
```

Orden de búsqueda: directorio privado → SharedPreferences → Descargas.

### B. Modelo de Voz (Whisper — Speech-to-Text local)
`whisper_service.dart` busca los archivos `.ggml` en la carpeta Descargas:

```dart
// whisper_service.dart
static const List<String> _modelNames = [
  'whisper-base.ggml',   // 74 MB — más rápido
  'whisper-small.ggml',  // 244 MB — más preciso
];

static const List<String> _searchDirs = [
  '/storage/emulated/0/Download',
  '/sdcard/Download',
];
```

**Ambos modelos corren 100% offline en el dispositivo.**

---

## 2. ¿Dónde guarda las respuestas que le pasa el modelo?

Las respuestas se guardan en **dos lugares**:

### A. En memoria (durante la sesión activa)
Los tokens se acumulan en un `StringBuffer` y el resultado se guarda en la lista de mensajes de la UI:

```dart
// on_device_llm_service.dart — acumulación de tokens
final buffer = StringBuffer();
sub = _llamaParent!.stream.listen(
  (token) => buffer.write(token),  // cada token llega aquí
);
_llamaParent!.completions.listen((event) {
  if (event.promptId == promptId) {
    completer.complete(buffer.toString().trim()); // respuesta completa
  }
});
```

```dart
// ia_chat_screen.dart — se agrega a la lista de mensajes
setState(() {
  for (final r in resultados) {
    _messages.add(
      r.exito ? IaMessage.resultado(r.mensaje) : IaMessage.error(r.mensaje),
    );
  }
});
```

### B. En disco (persistencia entre sesiones)
Al terminar cada mensaje, los últimos 60 mensajes se serializan a JSON y se guardan en `SharedPreferences`:

```dart
// ia_chat_screen.dart
static const _kHistorialKey = 'ia_chat_history';
static const _kMaxMensajes = 60;

Future<void> _guardarHistorial() async {
  final prefs = await SharedPreferences.getInstance();
  final visibles = _messages.where((m) => !m.isLoading).toList();
  final ultimos = visibles.length > _kMaxMensajes
      ? visibles.sublist(visibles.length - _kMaxMensajes)
      : visibles;
  await prefs.setString(_kHistorialKey,
      jsonEncode(ultimos.map((m) => m.toJson()).toList()));
}
```

Al abrir la app, `_cargarHistorial()` deserializa esos mensajes y los muestra inmediatamente. `IaMessage` tiene `toJson()` y `fromJson()` para soportar esto.

---

## 3. ¿Dónde hace el patrón ReAct y qué hace?

El patrón **ReAct (Reasoning + Acting)** está en `ejecutarReAct()` dentro de `ia_service.dart`.

Ciclo: el modelo **piensa** (Thought) → decide una herramienta (Action) → la app ejecuta el HTTP real → el resultado se inyecta de vuelta al contexto (Observation) → el modelo decide si hay más acciones.

```dart
// ia_service.dart
Future<List<ToolActionResult>> ejecutarReAct(String userPrompt, ...) async {

  // Contexto que crece en cada vuelta del bucle
  final historial = StringBuffer()
    ..writeln(_systemPromptReAct)   // Especificación OpenAPI 3.0
    ..writeln('Instrucción del usuario: $userPrompt');

  for (var i = 0; i < 8; i++) {    // máx 8 iteraciones — evita bucles infinitos

    // ── THOUGHT: el LLM lee el historial y decide qué herramienta usar
    final respuestaLlm = await _llamarLlm(historial.toString());
    final action = jsonDecode(_extraerJson(respuestaLlm));

    if (action['tool'] == 'finalizado') break;  // el modelo terminó

    // ── ACTION: ejecutar la herramienta → llamada HTTP real al ERP
    historial.writeln('Action: ${jsonEncode(action)}');
    final resultado = await executor.ejecutar(action);

    // ── OBSERVATION: inyectar resultado para que el LLM continúe
    historial.writeln('Observation: ${resultado.mensaje}');
    final id = resultado.data?['id']?.toString();
    if (id != null) historial.writeln('id=$id'); // pasa el ID al siguiente turno
  }
}
```

---

## 4. ¿En qué momento hacemos la consulta con el modelo?

Exactamente cuando el usuario pulsa **Enviar** en la pantalla de chat (`ia_chat_screen.dart`):

```dart
// ia_chat_screen.dart
Future<void> _enviar() async {
  final texto = _controller.text.trim();
  if (texto.isEmpty || _cargando) return;

  setState(() {
    _messages.add(IaMessage.user(texto));
    _cargando = true;
  });

  // AQUÍ se activa el bucle ReAct con el LLM on-device
  final resultados = await _service.ejecutarReAct(
    texto,
    executor: _executor,
    onStep: (stepMsg, esDecisionLlm, actionData) {
      // Muestra en tiempo real cada Thought y cada resultado del ERP
      setState(() => _messages.add(IaMessage.pensando(stepMsg)));
    },
  );

  // Al terminar, guardar el historial en SharedPreferences
  await _guardarHistorial();
}
```

---

## 5. ¿Dónde guarda los turnos conversacionales?

Los turnos del ciclo ReAct se guardan temporalmente en el `StringBuffer historial` dentro de `ejecutarReAct`. Crece en cada iteración y se destruye al terminar la instrucción.

```dart
// ia_service.dart — el historial crece turno a turno
final historial = StringBuffer()
  ..writeln(_systemPromptReAct)          // Turno 0: specs OpenAPI
  ..writeln('Instrucción del usuario: $userPrompt');

// Turno 1 (dentro del for):
historial
  ..writeln('Thought: LLM eligió cliente.crear')
  ..writeln('Action: {"tool":"cliente","action":"crear",...}')
  ..writeln('Observation: ✅ Cliente creado')
  ..writeln('id=uuid-abc-123');           // ID para el siguiente turno

// Turno 2: el LLM ve TODO el historial anterior y decide la siguiente acción
```

---

## 6. ¿Qué pasa si el LLM falla en tiempo de ejecución?

Existe un **fallback automático al Parser local** (100% Dart, sin modelo ni servidor):

```dart
// ia_service.dart
try {
  respuestaLlm = await _llamarLlm(historial.toString());
} catch (e) {
  if (modoActivo == IaMode.onDevice) {
    onDeviceFailed = true;
    onFallbackToParser?.call('⚠️ LLM falló. Usando Parser local.');
    // Fallback: el Parser Dart procesa la instrucción sin LLM
    return _ejecutarConParserLocal(userPrompt, executor: executor, onStep: onStep);
  }
}
```

La UI muestra un banner naranja "Fallback activo: usando Parser local" para que sea transparente al usuario.

---

## 7. ¿Cómo funciona el micrófono / Whisper?

Whisper corre **completamente local** con whisper.cpp vía el paquete `whisper_flutter_new`. No hay llamadas a internet.

```dart
// whisper_service.dart — grabación con record (16kHz mono WAV)
await _recorder.start(
  const RecordConfig(
    encoder: AudioEncoder.wav,
    sampleRate: 16000,  // whisper.cpp requiere 16kHz
    numChannels: 1,
  ),
  path: _archivoTemporal!,
);

// Transcripción local con el modelo .ggml descargado
Future<String?> transcribir(String rutaArchivo) async {
  final whisper = Whisper(
    model: modeloInfo.model,   // WhisperModel.base o WhisperModel.small
    modelDir: modeloInfo.dir,  // directorio privado de la app
  );
  final result = await whisper.transcribe(
    transcribeRequest: TranscribeRequest(
      audio: rutaArchivo,
      language: 'es',        // español
      isTranslate: false,
    ),
  );
  return result.text.trim(); // texto transcrito — sin internet
}
```

El texto transcrito se pasa directamente al bucle ReAct como si el usuario lo hubiera escrito.

---

## 8. ¿Por qué Qwen2.5-3B en vez de Gemma?

Qwen2.5-3B tiene **tool calling nativo** — su arquitectura fue entrenada específicamente para generar llamadas a herramientas estructuradas en JSON. Gemma 2B solo puede imitar ese formato mediante prompt engineering, lo que es menos confiable.

```dart
// on_device_llm_service.dart
// Qwen usa ChatML: <|im_start|>system/user/assistant<|im_end|>
_llamaParent = LlamaParent(loadCommand, ChatMLFormat());

// Gemma usaba: <start_of_turn>user\n...<end_of_turn>
// _llamaParent = LlamaParent(loadCommand, GemmaFormat()); ← anterior
```

El system prompt le entrega la especificación OpenAPI 3.0 y Qwen decide autónomamente qué endpoint invocar.

---

## 9. ¿Dónde está la especificación OpenAPI?

El archivo `openapi.yaml` (raíz del proyecto) define todos los endpoints en OpenAPI 3.0.3. Una versión condensada de esa spec se inyecta al inicio del system prompt del LLM:

```dart
// ia_service.dart — _systemPromptReAct (resumen)
static const String _systemPromptReAct = '''
Eres un agente ERP. Lees la especificación OpenAPI y eliges UN tool action por turno.
Responde SOLO con JSON. Sin texto adicional.

OPENAPI 3.0 ENDPOINTS:
POST /clientes {nombre:str,apellido:str} → {"tool":"cliente","action":"crear",...}
GET  /clientes                           → {"tool":"cliente","action":"listar",...}
POST /ventas {producto,cantidad,clienteId} → {"tool":"venta","action":"registrar",...}
FIN  → {"tool":"finalizado","action":"ninguna","payload":{}}
''';
```

El modelo no tiene las acciones hardcodeadas — las infiere leyendo la especificación en cada llamada.

---

## 10. ¿Cómo funciona el ToolActionExecutor? ¿Por qué tiene un mapa?

`ToolActionExecutor` es el puente entre el JSON del LLM y las llamadas HTTP reales al ERP. Usa un **registro `Map`** en lugar de un `switch` gigante — eso es el **Principio Open/Closed de SOLID**:

```dart
// tool_action_executor.dart — antes: 500 líneas con switch; ahora: 60 líneas con mapa
class ToolActionExecutor {
  late final Map<String, BaseToolExecutor> _executors;

  ToolActionExecutor() {
    final clientes  = ClientesService();   // implements IClientesService
    final productos = ProductosService();  // implements IProductosService

    _executors = {
      'sistema':    const SistemaExecutor(),
      'cliente':    ClienteExecutor(clientes),
      'producto':   ProductoExecutor(productos),
      'inventario': InventarioExecutor(InventarioService(), productos),
      'compra':     CompraExecutor(ComprasService(), productos),
      'venta':      VentaExecutor(VentasService(), productos, clientes),
    };
  }

  Future<ToolActionResult> ejecutar(Map<String, dynamic> action) async {
    final tool    = action['tool'].toString().toLowerCase();
    final executor = _executors[tool]; // busca en el mapa O(1)
    if (executor == null) return ToolActionResult.error('Tool desconocido: "$tool"');
    return await executor.ejecutar(action['action'], action['payload']);
  }
}
```

**¿Por qué el mapa y no el switch?**
Si añado un nuevo dominio "factura", solo agrego una línea:
```dart
'factura': FacturaExecutor(FacturaService()),
```
No modifico ningún `switch`, no rompo nada existente. Abierto para extensión, cerrado para modificación.

---

## 11. ¿Qué son los Executors y por qué existen separados?

Cada dominio del ERP tiene su propio `Executor` en `lib/services/executors/`. Todos implementan `BaseToolExecutor`:

```dart
// base_executor.dart — contrato común
abstract class BaseToolExecutor {
  Future<ToolActionResult> ejecutar(String action, Map<String, dynamic> payload);
}
```

**Ejemplo — VentaExecutor:** resuelve nombres a UUIDs antes de llamar al backend:

```dart
// venta_executor.dart
class VentaExecutor implements BaseToolExecutor {
  final IProductosService _productos;  // abstracción, no concreto
  final IClientesService  _clientes;   // abstracción, no concreto

  Future<ToolActionResult> _registrar(Map<String, dynamic> p) async {
    // El usuario dice "arroz" — el executor busca el UUID real en DynamoDB
    final prod = ErpUtils.buscarProducto(p['producto'], await _productos.listar());
    if (prod == null) return ToolActionResult.error('Producto no encontrado.');

    // El usuario dice "Juan" — el executor busca el UUID real del cliente
    final cli = await _resolverClientePorNombre(p['clienteNombre']);

    // Solo entonces llama al Lambda con IDs reales
    final venta = await _ventas.crear({
      'clienteId': cli!.id,
      'productos': [{'productoId': prod.id, 'cantidad': p['cantidad']}],
    });
    return ToolActionResult.ok('✅ Venta registrada.', venta.toJson());
  }
}
```

**¿Por qué separar Executor de Service?**
- El **Executor** contiene la lógica de negocio: resolver nombres, validar, construir el payload correcto.
- El **Service** contiene solo el transporte HTTP.
- Si el backend cambia, solo cambias el Service. Si la lógica cambia, solo cambias el Executor.

---

## 12. ¿Aplicaste principios de diseño de software?

Sí, apliqué los **5 principios SOLID**:

| Principio | Aplicación en el proyecto |
|-----------|--------------------------|
| **S** — Single Responsibility | Cada executor maneja solo su dominio. `ErpUtils` solo normaliza y busca. `ToolActionResult` solo transporta resultados. |
| **O** — Open/Closed | `ToolActionExecutor` tiene un `Map`. Agregar dominio nuevo = 1 línea. Sin tocar código existente. |
| **L** — Liskov | Todos los executors implementan `BaseToolExecutor`. El orchestrator los usa sin saber cuál es cuál. |
| **I** — Interface Segregation | `IClientesService` e `IProductosService` son interfaces pequeñas y específicas. |
| **D** — Dependency Inversion | Los executors reciben `IClientesService` (abstracción) por constructor, no `ClientesService` (concreto). |

```dart
// ClientesService implementa la interfaz — Principio D
class ClientesService implements IClientesService {
  @override Future<List<Cliente>> listar() async { ... }
  @override Future<Cliente> crear(Cliente c) async { ... }
}

// VentaExecutor depende de la abstracción, no del concreto
class VentaExecutor implements BaseToolExecutor {
  final IClientesService _clientes; // ← interfaz, no ClientesService
  VentaExecutor(this._ventas, this._productos, this._clientes);
}
```

---

## 13. ¿Cómo funciona el Parser local cuando no hay LLM?

El `LocalNlpService` convierte texto a JSON con reglas Dart puras en 5 pasos:

```
"hola registra cliente Juan Perez y venta arroz 5 unidades porfavor"
       ↓
1. _quitarSaludo()   → elimina "hola", "porfavor"
       ↓
2. _preprocesar()    → convierte "diez"→"10", "cincuenta"→"50"
       ↓
3. _dividirSegmentos() → ["registra cliente Juan Perez", "venta arroz 5 unidades"]
       ↓
4. _parsearSegmento() × 2 → detecta intención + extrae entidades
       ↓
5. _vincularClienteAVenta() → inyecta clienteNombre:"Juan Perez" en la venta
```

```dart
// local_nlp_service.dart — conversión de números escritos
static String _preprocesar(String seg) {
  const nums = {
    r'\bdiez\b': '10', r'\bveinticinco\b': '25',
    r'\bcincuenta\b': '50', r'\bcien(to)?\b': '100',
  };
  var s = seg;
  nums.forEach((pat, rep) =>
    s = s.replaceAll(RegExp(pat, caseSensitive: false), rep));
  return s;
}
```

El resultado es el mismo formato JSON `{tool, action, payload}` que usa el LLM, por lo que `ToolActionExecutor` lo procesa exactamente igual.

---

## 14. ¿Cómo mejoraste la experiencia de usuario (UX)?

Implementé dos componentes reutilizables:

### A. AppSnackbar — mensajes con color e ícono
```dart
// widgets/app_snackbar.dart
class AppSnackbar {
  static void exito(BuildContext context, String mensaje) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Row(children: [
        Icon(Icons.check_circle, color: Colors.white),
        SizedBox(width: 8),
        Expanded(child: Text(mensaje)),
      ]),
      backgroundColor: Colors.green.shade700,
      behavior: SnackBarBehavior.floating,
    ));
  }
  // También: error() (rojo), info() (azul), aviso() (naranja)
}
```

### B. SkeletonList — animación de carga mientras espera datos
```dart
// widgets/skeleton_card.dart
class SkeletonList extends StatelessWidget {
  final int count;         // cuántas tarjetas mostrar
  final double tileHeight; // altura configurable por pantalla

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: count,
      itemBuilder: (_, __) => _SkeletonCard(height: tileHeight),
    );
  }
}
// _SkeletonCard: pulsa con flutter_animate (.fadeIn().custom())
// mientras la pantalla espera la respuesta del API Gateway
```

Todos los listados (clientes, productos, ventas, compras, inventario) muestran el skeleton mientras cargan, en lugar de una pantalla vacía.

---

## 15. ¿El Home muestra datos reales o datos de prueba?

Datos reales. `home_screen.dart` llama a todos los servicios en paralelo con `Future.wait` y calcula los totales desde las respuestas:

```dart
// home_screen.dart
Future<void> _cargarStats() async {
  final results = await Future.wait([
    ClientesService().listar().then<int>((l) => l.length).catchError((_) => 0),
    ProductosService().listar().catchError((_) => <Producto>[]),
    VentasService().listar().catchError((_) => <Venta>[]),
    ComprasService().listar().catchError((_) => <Compra>[]),
    InventarioService().listarAlertas().catchError((_) => <dynamic>[]),
  ]);

  final ventas  = results[2] as List<Venta>;
  final compras = results[3] as List<Compra>;

  setState(() {
    _ventasBs  = ventas.fold(0.0, (s, v) => s + (v.total));   // suma reales
    _comprasBs = compras.fold(0.0, (s, c) => s + (c.total));  // suma reales
    _alertasStock = (results[4] as List).length;
    _ultimaActualizacion = DateTime.now();
  });
}
```

Muestra: total de ingresos (ventas), total de gastos (compras), balance, número de alertas de stock bajo, y la hora de la última actualización.
