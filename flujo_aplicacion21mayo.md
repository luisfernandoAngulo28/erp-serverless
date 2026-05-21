# Flujo de la Aplicación ERP Inteligente

Este documento explica paso a paso el recorrido de la información en el proyecto, desde que el usuario interactúa con la pantalla hasta que los datos se guardan en el backend Serverless.

## Arquitectura a Alto Nivel

```mermaid
sequenceDiagram
    participant UI as 📱 UI (Chat Screen)
    participant STT as 🎙️ Whisper (HuggingFace)
    participant IA as 🧠 IA Service (Gemini/Local)
    participant Tool as ⚙️ Tool Executor
    participant API as 🌐 API Service
    participant AWS as ☁️ AWS Lambda Backend

    UI->>STT: 1. Graba Voz (Audio WAV)
    STT-->>UI: 2. Retorna Texto
    UI->>IA: 3. Envía Texto (Prompt)
    IA-->>Tool: 4. Retorna Acción en JSON
    Tool->>API: 5. Ejecuta Función según JSON
    API->>AWS: 6. Petición HTTP (POST/GET)
    AWS-->>API: 7. Respuesta Base de Datos
    API-->>Tool: 8. Resultado Exitoso
    Tool-->>UI: 9. Muestra Confirmación Visual
```

---

## 1. Capa de Interfaz de Usuario (UI)
**Archivo:** `lib/screens/ia/ia_chat_screen.dart`

Aquí es donde comienza todo. El usuario tiene dos formas de ingresar una instrucción:
1. **Texto:** Escribiendo directamente en la caja de texto.
2. **Voz:** Usando el micrófono.

Si usa la voz, la aplicación llama a `whisper_service.dart`. Este servicio graba un audio en formato `.wav` y lo envía a la **Inference API de Hugging Face** usando el modelo `openai/whisper-large-v3`. Hugging Face procesa el audio y devuelve texto plano, el cual se escribe automáticamente en la caja de chat.

```dart
// Ejemplo en ia_chat_screen.dart (Captura de Voz)
final textoExtraido = await _whisper.transcribirAudio();
_enviarMensaje(textoExtraido); // Se envía al flujo principal
```

---

## 2. Capa de Inteligencia Artificial (El Cerebro)
**Archivo:** `lib/services/ia_service.dart`

Una vez que tenemos la instrucción en texto (ej. *"Registra al cliente Juan Perez"*), se envía al `IaService`. Este servicio es el corazón del **Patrón ReAct (Tool Actions)**.

Aquí se le pasa al modelo de IA (Gemini, Ollama, o el Parser Local) un **System Prompt** gigante que contiene todas las herramientas disponibles en formato JSON. El modelo piensa y decide qué herramienta debe usarse.

```dart
// En ia_service.dart
// 1. Se le pasa el texto al modelo activo (ej. Gemini)
final respuestaLlm = await _llamarLlm(historial.toString());

// 2. El modelo NO responde con texto normal, responde con un JSON:
// {"tool": "cliente", "action": "crear", "payload": {"nombre": "Juan", "apellido": "Perez"}}
final jsonStr = _extraerJson(respuestaLlm);
```

> [!TIP]
> **El Fallback Automático:** Si Gemini falla (por falta de internet o límite de cuota), el bloque `catch` de este archivo lo detecta y envía la instrucción al `LocalNlpService` (el Parser Local) para que el flujo no se interrumpa.

---

## 3. Capa de Ejecución de Herramientas (Tool Executor)
**Archivo:** `lib/services/tool_action_executor.dart`

El modelo de IA nos dio un JSON, pero el JSON por sí solo no hace nada. El `ToolActionExecutor` recibe ese JSON y actúa como un **switch/enrutador**. Lee la propiedad `tool` y `action`, y decide qué código de la aplicación ejecutar.

```dart
// En tool_action_executor.dart
final tool = json['tool'];
final action = json['action'];
final payload = json['payload'] ?? {};

if (tool == 'cliente') {
  if (action == 'crear') {
    // LLAMA A LA API DE CLIENTES
    await apiService.crearCliente(payload);
  }
}
```
Aquí es donde se interpreta la decisión de la IA y se transforma en una acción real del sistema.

---

## 4. Capa de Comunicación con el Backend (API)
**Archivo:** `lib/services/api_service.dart`

Cuando el `Tool Executor` sabe lo que tiene que hacer (ej. crear un cliente), llama a los métodos del `ApiService`. Este archivo contiene todas las llamadas **HTTP** reales hacia tu backend Serverless.

```dart
// En api_service.dart
Future<void> crearCliente(Map<String, dynamic> datos) async {
  final url = Uri.parse('https://tu-api-gateway.aws.com/clientes');
  
  final response = await http.post(
    url,
    body: jsonEncode(datos), // Se envían los datos al backend
  );

  if (response.statusCode != 200) {
    throw Exception('Error al guardar en el backend');
  }
}
```

> [!IMPORTANT]
> **Backend Serverless:** Aquí es donde la información viaja por internet, llega a tu **API Gateway**, entra a tus funciones **AWS Lambda**, y finalmente se guarda en tu base de datos (por ejemplo, DynamoDB o RDS). 

---

## 5. Devolución a la Pantalla (Resultados)

Una vez que el AWS Lambda guarda los datos y responde con un `HTTP 200 OK`, la respuesta viaja de regreso en orden inverso:
1. `api_service` recibe el `OK`.
2. `tool_action_executor` envuelve la respuesta en un objeto `ToolActionResult` que dice: *"Cliente creado exitosamente"*.
3. `ia_service` inyecta este resultado de nuevo al historial por si la IA necesita hacer una segunda acción (ej. crear cliente **Y** registrarle una venta inmediatamente).
4. `ia_chat_screen` muestra el globito de confirmación color **verde** en la pantalla del usuario.

¡Y así es como un audio termina convirtiéndose en un registro real en la nube sin tocar un solo formulario!
