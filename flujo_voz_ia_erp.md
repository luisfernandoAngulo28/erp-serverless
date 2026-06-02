# Flujo Voz → IA → ERP (Estudio para Defensa)

## Pipeline completo

```
🎤 Usuario habla
      ↓
WhisperService  (whisper.cpp — 100% local, sin internet)
  • graba WAV 16kHz mono
  • modelo: ggml-base.bin o ggml-small.bin (en Descargas)
  • retorna: texto en español
      ↓
IaService.ejecutarReAct(texto)
  • Qwen2.5-3B-Instruct-Q4_K_M.gguf (on-device, llama_cpp_dart)
  • system prompt con spec OpenAPI 3.0
  • bucle ReAct: Thought → Action → Observation (máx. 8 iter.)
  • retorna JSON: {"tool":"...","action":"...","payload":{...}}
      ↓
ToolActionExecutor.ejecutar(accion)
  • busca el executor en Map<String, BaseToolExecutor>
  • delega a VentaExecutor / ClienteExecutor / ProductoExecutor / etc.
      ↓
XxxExecutor.ejecutar(action, payload)
  • resuelve nombres a UUIDs reales (buscarProducto, resolverClientePorNombre)
  • llama XxxService.crear() / listar() / etc.
      ↓
XxxService  (implements IClientesService / IProductosService)
  • HTTP real al API Gateway de AWS
  • endpoints: /productos /clientes /ventas /inventario /compras
  • retorna: ToolActionResult {exito, mensaje, data}
      ↓
💬 Respuesta en el chat  +  💾 guardada en SharedPreferences
```

---

## Los 5 requisitos del profesor ✅

| # | Requisito | Cómo está implementado |
|---|-----------|------------------------|
| 1 | **Cero código duro** — LLM decide | `ejecutarReAct()` no tiene if/else de intención. El system prompt tiene la spec OpenAPI y Qwen elige el endpoint solo. |
| 2 | **Patrón ReAct / Tool Binding** | Bucle Thought → Action → Observation en `ia_service.dart`. Cada JSON que devuelve el LLM es una "herramienta". |
| 3 | **Bucle iterativo (while)** | `for (var i = 0; i < maxIteraciones; i++)` en `ejecutarReAct()`. Continúa hasta que el LLM responde `{"tool":"finalizado"}`. |
| 4 | **Integración real al ERP** | `ToolActionExecutor` → Executors → Services → API Gateway real de AWS. |
| 5 | **Ejecución 100% local** | Whisper (STT) + Qwen2.5-3B (LLM) corren en el teléfono. Sin servidor intermediario para lenguaje natural. |

---

## Archivos clave

| Archivo | Responsabilidad |
|---------|-----------------|
| `lib/services/whisper_service.dart` | Graba audio y transcribe con whisper.cpp local |
| `lib/services/on_device_llm_service.dart` | Carga y ejecuta Qwen2.5-3B con llama_cpp_dart |
| `lib/services/ia_service.dart` | Orquesta el bucle ReAct, elige el modo (on-device / ollama / parser) |
| `lib/services/tool_action_executor.dart` | Registro `Map` de executors — delega por dominio (SOLID O) |
| `lib/services/executors/venta_executor.dart` | Lógica de ventas: resuelve nombres→UUIDs, llama VentasService |
| `lib/services/executors/cliente_executor.dart` | Lógica de clientes: crear, listar, actualizar, eliminar por nombre |
| `lib/services/executors/producto_executor.dart` | Lógica de productos: crear, listar, actualizar precio, eliminar |
| `lib/services/executors/inventario_executor.dart` | Lógica de inventario: stock, movimientos, alertas |
| `lib/services/executors/compra_executor.dart` | Lógica de compras: registrar, listar, recibir |
| `lib/services/executors/sistema_executor.dart` | Comando "ayuda": lista todos los comandos disponibles |
| `lib/services/interfaces/i_clientes_service.dart` | Abstracción de ClientesService (Principio D) |
| `lib/services/interfaces/i_productos_service.dart` | Abstracción de ProductosService (Principio D) |
| `lib/services/local_nlp_service.dart` | Parser Dart de respaldo (sin LLM, 100% local) |
| `lib/utils/erp_utils.dart` | Helpers: normalizar, buscarProducto, toInt, toDouble |
| `lib/widgets/app_snackbar.dart` | Snackbars con colores e íconos (éxito/error/info/aviso) |
| `lib/widgets/skeleton_card.dart` | Animación de carga mientras la pantalla espera datos |
| `lib/screens/ia/ia_chat_screen.dart` | UI del chat, conecta Whisper → IaService → chat |
| `lib/config/api_config.dart` | URLs del API Gateway y del servidor Ollama |

---

## Patrón ReAct — cómo funciona paso a paso

**Ejemplo:** usuario dice _"registra cliente Ana Lima y venta de arroz 5 unidades"_

```
[1] THOUGHT  → Qwen lee el historial + spec OpenAPI
               devuelve: {"tool":"cliente","action":"crear","payload":{"nombre":"Ana","apellido":"Lima"}}

[2] ACTION   → ToolActionExecutor busca "cliente" en el mapa → ClienteExecutor
               ClienteExecutor llama ClientesService.crear() → POST /clientes → DynamoDB
               resultado: {"id":"uuid-99", "nombre":"Ana", ...}

[3] OBSERVATION → se agrega al historial: "Observation: ✅ Cliente Ana Lima creado. id=uuid-99"

[4] THOUGHT  → Qwen lee el historial actualizado (ve id=uuid-99)
               devuelve: {"tool":"venta","action":"registrar",
                          "payload":{"producto":"arroz","cantidad":5,"clienteId":"uuid-99"}}

[5] ACTION   → ToolActionExecutor busca "venta" → VentaExecutor
               VentaExecutor llama ProductosService.listar() → busca "arroz" → id="prod-uuid-111"
               VentaExecutor llama VentasService.crear({clienteId, productos:[...]}) → POST /ventas
               resultado: venta registrada ok

[6] OBSERVATION → "Observation: ✅ Venta de 'arroz' para 'Ana Lima' — 5 uds. registrada."

[7] THOUGHT  → Qwen devuelve: {"tool":"finalizado","action":"ninguna","payload":{}}

[8] FIN      → bucle termina, se muestran los resultados en el chat
               historial guardado en SharedPreferences
```

> **Clave para el profesor:** el LLM usa el `id` de la Observation anterior para enlazar la
> venta con el cliente. El código Dart nunca hardcodea esa lógica — el LLM la infiere.

---

## Arquitectura SOLID — cómo está organizado el código

```
ToolActionExecutor  (Open/Closed — registro Map, no switch gigante)
│
├── "sistema"    → SistemaExecutor      (ayuda, comandos)
├── "cliente"    → ClienteExecutor      (IClientesService)
├── "producto"   → ProductoExecutor     (IProductosService)
├── "inventario" → InventarioExecutor   (InventarioService + IProductosService)
├── "compra"     → CompraExecutor       (ComprasService + IProductosService)
└── "venta"      → VentaExecutor        (VentasService + IProductosService + IClientesService)
         ↑
         BaseToolExecutor (abstract — Liskov Substitution)
         ejecutar(action, payload): Future<ToolActionResult>

IClientesService  ←  implementa  ←  ClientesService (HTTP a AWS)
IProductosService ←  implementa  ←  ProductosService (HTTP a AWS)
```

**Por qué importa:**
- Agregar dominio "factura" → solo añadir `'factura': FacturaExecutor(...)` al mapa
- Cambiar el backend de DynamoDB a Postgres → solo cambiar `ClientesService`, ningún executor se entera
- Testear `VentaExecutor` aislado → inyectar un mock de `IClientesService`

---

## Modos de IA disponibles

| Modo | Descripción | Requiere internet |
|------|-------------|-------------------|
| **onDevice** (default) | Qwen2.5-3B corriendo en el teléfono con llama_cpp_dart | ❌ No |
| **ollama** | Modelo en servidor EC2 o PC local vía Ollama | ✅ Sí (WiFi) |
| **local (Parser)** | Parser Dart con regex/NLP, sin LLM | ❌ No |
| **gemini** | Gemini 1.5 Flash vía Google API | ✅ Sí (internet) |

**Fallback automático:** si Qwen falla al cargar (`libmtmd.so`), el sistema cambia solo
al Parser local y muestra el banner naranja con botón "Reintentar".

---

## Modelo Qwen2.5-3B — datos técnicos

| Dato | Valor |
|------|-------|
| Archivo | `Qwen2.5-3B-Instruct-Q4_K_M.gguf` |
| Tamaño | ~1.93 GB |
| Ubicación en el teléfono | `/storage/emulated/0/Download/` |
| Cuantización | Q4_K_M (4 bits, buena calidad/tamaño) |
| Contexto | 4096 tokens |
| Temperatura | 0.1 (respuestas deterministas) |
| Formato de chat | ChatML (`<\|im_start\|>system/user/assistant<\|im_end\|>`) |
| Librería nativa | `libmtmd.so` + `libllama.so` (compiladas para arm64-v8a) |

---

## Modelo Whisper — datos técnicos

| Dato | Valor |
|------|-------|
| Archivos aceptados | `ggml-base.bin`, `ggml-small.bin`, variantes con guion/sin guion |
| Ubicación | `/storage/emulated/0/Download/` → se copia al dir privado |
| Formato de audio | WAV, 16kHz, 1 canal (mono) |
| Idioma configurado | Español (`language: 'es'`) |
| Modo | 100% local, sin internet |

---

## System Prompt ReAct (resumen)

El LLM recibe en cada turno:

1. **Spec OpenAPI compacta** — lista de endpoints con formato de entrada/salida JSON
2. **Instrucción del usuario** — el texto transcrito por Whisper
3. **Historial acumulado** — todos los Thought/Action/Observation anteriores del turno actual

Responde **SOLO** con un objeto JSON por turno. No puede responder en texto libre.

```
OPENAPI 3.0 ENDPOINTS:
POST /clientes {nombre,apellido} → {"tool":"cliente","action":"crear","payload":{...}}
POST /ventas {clienteId,productos} → {"tool":"venta","action":"registrar","payload":{...}}
FIN  → {"tool":"finalizado","action":"ninguna","payload":{}}
N/A  → {"tool":"desconocido","action":"ninguna","payload":{"mensaje":"?"}}
```

---

## Flujo del LocalNlpService (Parser Dart)

Cuando el LLM no está disponible, el Parser procesa el texto con 5 pasos:

```
texto: "hola registra cliente Juan Perez y venta arroz 5 unidades porfavor"
       ↓
1. _quitarSaludo()  →  "registra cliente Juan Perez y venta arroz 5 unidades"
       ↓
2. _preprocesar()   →  números escritos → dígitos (ej: "diez"→"10")
       ↓
3. _dividirSegmentos()  →  ["registra cliente Juan Perez", "venta arroz 5 unidades"]
       ↓
4. _parsearSegmento() × 2:
   seg1 → detecta "registrar cliente" → _parsearCrearCliente()
          payload: {nombre:"Juan", apellido:"Perez"}
   seg2 → detecta "venta" → _parsearVenta()
          payload: {producto:"arroz", cantidad:5}
       ↓
5. _vincularClienteAVenta()
   → inyecta clienteNombre:"Juan Perez" en la venta automáticamente
       ↓
Lista final:
[
  {tool:"cliente", action:"crear",      payload:{nombre:"Juan",apellido:"Perez"}},
  {tool:"venta",   action:"registrar",  payload:{producto:"arroz",cantidad:5,clienteNombre:"Juan Perez"}}
]
```

---

## Chat — persistencia del historial

El historial se guarda en `SharedPreferences` al terminar cada mensaje:

```dart
// ia_chat_screen.dart
Future<void> _guardarHistorial() async {
  final prefs = await SharedPreferences.getInstance();
  final visibles = _messages.where((m) => !m.isLoading).toList();
  final ultimos = visibles.length > 60
      ? visibles.sublist(visibles.length - 60)
      : visibles;
  await prefs.setString('ia_chat_history',
      jsonEncode(ultimos.map((m) => m.toJson()).toList()));
}
```

Al abrir la pantalla, `_cargarHistorial()` restaura los mensajes.
Al presionar "limpiar", borra tanto la UI como la clave en SharedPreferences.

---

## Preguntas frecuentes de defensa

**¿Por qué Whisper y no el STT del sistema?**
Whisper corre 100% local con whisper.cpp. El STT del sistema Android puede requerir
internet según el dispositivo y no garantiza privacidad.

**¿Por qué Qwen2.5-3B y no un modelo más grande?**
Es el modelo más grande que cabe en un teléfono con ~2GB de RAM disponible para el
modelo. Q4_K_M da buena calidad con ese tamaño.

**¿Qué pasa si el LLM genera JSON inválido?**
`_extraerJson()` en `ia_service.dart` intenta extraer el primer objeto/array JSON del
texto. Si falla, el bucle termina limpiamente y se muestra el error.

**¿Cómo evita bucles infinitos el ReAct?**
`maxIteraciones = 8`. Si el LLM no devuelve `{"tool":"finalizado"}` en 8 turnos,
el bucle para solo.

**¿Las llamadas HTTP son reales?**
Sí. Los Services llaman al API Gateway de AWS
(`wc4m2zupe2.execute-api.us-east-2.amazonaws.com/dev`) con headers
`x-api-role: admin` y `x-tenant-id: default`. Timeout de 15 segundos por llamada.

**¿Por qué hay 2 capas (Executor + Service)?**
El Executor contiene la **lógica de negocio** (resolver nombres a UUIDs, validar campos,
construir el payload correcto). El Service contiene solo el **transporte HTTP**. Si el
backend cambia, solo cambia el Service. Si la lógica cambia, solo cambia el Executor.
