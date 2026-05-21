# Preguntas de Defensa (Clases) - ERP Inteligente

Este documento contiene las respuestas a las preguntas del ingeniero, **respaldadas con fragmentos de código exactos** de tu proyecto para que puedas visualizarlas y mostrarlas en clase si te lo piden.

---

### 1. ¿Muéstreme el path donde tiene el modelo?
Tenemos distintos modelos alojados en distintas partes. 

**A. El Modelo Local (Gemma GGUF):**
En `on_device_llm_service.dart`, busca el archivo en el directorio privado o en la carpeta Descargas.
```dart
// on_device_llm_service.dart
static const String _modelFileName = 'gemma-2-2b-it-Q4_K_M.gguf';

// Buscamos primero en el directorio privado de la App
static Future<String> _privateModelPath() async {
  final dir = await getApplicationDocumentsDirectory();
  return '${dir.path}/$_modelFileName';
}

// O rutas automáticas en descargas
static const List<String> _rutasDescargas = [
  '/storage/emulated/0/Download/$_modelFileName',
];
```

**B. El Modelo de Voz (Whisper):**
En `whisper_service.dart`, apunta directamente a la URL de Hugging Face.
```dart
// whisper_service.dart
static const String _modelId = 'openai/whisper-large-v3';
final url = Uri.parse('https://api-inference.huggingface.co/models/$_modelId');
```

---

### 2. ¿Dónde guarda las respuestas que le pasa el modelo?
Cuando el modelo responde, nos entrega un texto crudo que es procesado y luego enviado a la interfaz gráfica.

1. En `ia_service.dart`, se extrae el JSON usando la función `_extraerJson`.
2. Una vez ejecutada la orden en el backend, el resultado se guarda en la memoria de la interfaz usando Provider.

```dart
// ia_service.dart
// 1. Obtenemos el texto crudo de Gemini/Ollama
String respuestaLlm = await _llamarLlm(historial.toString());

// 2. Extraemos solo el JSON de la respuesta
final jsonStr = _extraerJson(respuestaLlm);

// 3. El ToolActionExecutor lo ejecuta y devuelve un ToolActionResult
final resultado = await executor.ejecutar(action);
resultados.add(resultado);
```

Para que se vea en pantalla, se almacena en la lista de mensajes:
```dart
// chat_provider.dart
final List<IaMessage> _mensajes = [];

void addMensaje(IaMessage msg) {
  _mensajes.insert(0, msg);
  notifyListeners(); // Actualiza la pantalla
}
```

---

### 3. ¿Dónde hace el patrón ReAct y qué hace?
El patrón ReAct está implementado en la función **`ejecutarReAct`** del archivo `ia_service.dart`. 
Ejecuta un bucle `for` donde el modelo "Piensa", ejecuta una "Acción", y guarda la "Observación".

```dart
// ia_service.dart
Future<List<ToolActionResult>> ejecutarReAct(...) async {
  final resultados = <ToolActionResult>[];
  final historial = StringBuffer()..writeln(_systemPromptReAct);

  for (var i = 0; i < maxIteraciones; i++) {
    // THOUGHT: El modelo lee el historial y decide qué herramienta usar
    String respuestaLlm = await _llamarLlm(historial.toString());
    
    // ACTION: Extraemos la herramienta ("crear cliente")
    final action = jsonDecode(_extraerJson(respuestaLlm));
    if (action['tool'] == 'finalizado') break;

    // Ejecutamos la herramienta en nuestro backend
    final resultado = await executor.ejecutar(action);

    // OBSERVATION: Guardamos el resultado de vuelta en el historial
    historial.writeln('Observation: ${resultado.mensaje}');
  }
  return resultados;
}
```

---

### 4. ¿En qué momento hacemos la consulta con el modelo?
Ocurre exactamente cuando el usuario **envía el mensaje de texto** en la pantalla del Chat (`ia_chat_screen.dart`).

```dart
// ia_chat_screen.dart
void _enviarMensaje(String texto) async {
  // Mostramos el mensaje en pantalla
  final msgUsuario = IaMessage(texto: texto, esUsuario: true);
  provider.addMensaje(msgUsuario);

  // AQUÍ se llama a la consulta con el modelo
  final resultados = await _iaService.ejecutarReAct(texto, executor: executor);
  
  // Se muestran los resultados visuales (globos verdes)
}
```

---

### 5. ¿Dónde guarda los turnos conversacionales?
Los turnos (el historial de pasos del ciclo ReAct) se guardan **temporalmente en la variable `historial`** dentro de la misma función `ejecutarReAct`. Es un `StringBuffer` que crece en cada iteración.

```dart
// ia_service.dart
final historial = StringBuffer()
  ..writeln(_systemPromptReAct)
  ..writeln('---')
  ..writeln('Instrucción del usuario: $userPrompt')
  ..writeln();

// Dentro del ciclo for, se guardan los turnos:
historial
  ..writeln('Thought: LLM eligió ${action['tool']}.${action['action']}')
  ..writeln('Action: ${jsonEncode(action)}');
```

---

## 🎯 Preguntas Extras de Defensa

### 6. ¿Qué pasa si le pido al modelo que compre arroz, pero Gemini falla?
Tenemos un **Fallback Automático**. El bloque `catch` atrapa el error silenciosamente y redirige la instrucción al **Parser Local** (`_nlp`).

```dart
// ia_service.dart
try {
  respuestaLlm = await _llamarLlm(historial.toString());
} catch (e) {
  if (modoActivo == IaMode.gemini) {
    onFallbackToParser?.call('⚠️ Gemini falló. Usando Parser local como respaldo.');
    // Hacemos Fallback al Parser Local (100% Offline)
    return _ejecutarConParserLocal(userPrompt, executor: executor, onStep: onStep);
  }
}
```

### 7. En el caso del micrófono, ¿cómo manda el audio a Hugging Face?
En `whisper_service.dart`, utilizamos la librería `record` para grabar un `.wav`. Luego, lo leemos en bytes y lo enviamos en un POST HTTP directo a la Inference API.

```dart
// whisper_service.dart
final bytes = File(rutaArchivo).readAsBytesSync();

final res = await http.post(
  Uri.parse('https://api-inference.huggingface.co/models/openai/whisper-large-v3'),
  headers: {
    'Authorization': 'Bearer $_hfToken',
    'Content-Type': 'audio/wav',
  },
  body: bytes, // Enviamos el audio grabado
);

final data = jsonDecode(res.body);
return data['text']; // Devuelve el texto transcrito
```
