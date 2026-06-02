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

// Nombres alternativos que puede tener el archivo descargado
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

// Busca y copia al directorio privado con el nombre que espera whisper.cpp
static Future<String?> encontrarModelo() async { ... }
```

**Ambos modelos corren 100% offline en el dispositivo.**

---

## 2. ¿Dónde guarda las respuestas que le pasa el modelo?

El modelo responde token a token. Los tokens se acumulan en un `StringBuffer` dentro del servicio y el resultado se guarda en la lista de mensajes de la UI.

```dart
// on_device_llm_service.dart — acumulación de tokens
final buffer = StringBuffer();
sub = _llamaParent!.stream.listen(
  (token) => buffer.write(token),  // cada token llega aquí
);
final promptId = await _llamaParent!.sendPrompt(prompt);
_llamaParent!.completions.listen((event) {
  if (event.promptId == promptId) {
    completer.complete(buffer.toString().trim()); // respuesta completa
  }
});
```

```dart
// ia_chat_screen.dart — se guarda en la lista de mensajes de la UI
setState(() {
  _messages.removeWhere((m) => m.isLoading);
  _cargando = false;
  for (final r in resultados) {
    _messages.add(
      r.exito ? IaMessage.resultado(r.mensaje) : IaMessage.error(r.mensaje),
    );
  }
});
```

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

  for (var i = 0; i < 8; i++) {    // máx 8 iteraciones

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
Future<void> _enviar([String? textoFijo]) async {
  final texto = (textoFijo ?? _ctrl.text).trim();
  if (texto.isEmpty || _cargando) return;

  setState(() {
    _messages.add(IaMessage.user(texto));
    _cargando = true;
  });

  // AQUÍ se activa el bucle ReAct con el LLM on-device
  final resultados = await _service.ejecutarReAct(
    texto,
    executor: _executor,
    onStep: (stepMsg, esDecisionLlm) {
      // Muestra en tiempo real cada Thought y cada resultado
      setState(() => _messages.add(IaMessage.pensando(stepMsg)));
    },
  );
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

La UI muestra un banner naranja "Fallback activo: usando Parser local" para que sea transparente.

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
  final modeloInfo = await _prepararModelo(); // busca whisper-base.ggml en Descargas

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

OPENAPI 3.0 ENDPOINTS:
POST /clientes {nombre:str,apellido:str} → {"tool":"cliente","action":"crear",...}
GET  /clientes                           → {"tool":"cliente","action":"listar",...}
POST /ventas   {producto,cantidad,clienteId} → {"tool":"venta","action":"registrar",...}
...
''';
```

El modelo no tiene las acciones hardcodeadas — las infiere leyendo la especificación en cada llamada.
