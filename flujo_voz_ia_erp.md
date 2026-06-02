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
  • HTTP real al API Gateway de AWS
  • endpoints: /productos /clientes /ventas /inventario /compras
  • retorna: ToolActionResult {exito, mensaje, data}
      ↓
💬 Respuesta en el chat
```

---

## Los 5 requisitos del profesor ✅

| # | Requisito | Cómo está implementado |
|---|-----------|------------------------|
| 1 | **Cero código duro** — LLM decide | `ejecutarReAct()` no tiene if/else de intención. El system prompt tiene la spec OpenAPI y Qwen elige el endpoint solo. |
| 2 | **Patrón ReAct / Tool Binding** | Bucle Thought → Action → Observation en `ia_service.dart`. Cada JSON que devuelve el LLM es una "herramienta". |
| 3 | **Bucle iterativo (while)** | `for (var i = 0; i < maxIteraciones; i++)` en `ejecutarReAct()`. Continúa hasta que el LLM responde `{"tool":"finalizado"}`. |
| 4 | **Integración real al ERP** | `ToolActionExecutor` hace HTTP al API Gateway real de AWS (`wc4m2zupe2.execute-api.us-east-2.amazonaws.com`). |
| 5 | **Ejecución 100% local** | Whisper (STT) + Qwen2.5-3B (LLM) corren en el teléfono. Sin servidor intermediario para lenguaje natural. |

---

## Archivos clave

| Archivo | Responsabilidad |
|---------|-----------------|
| `lib/services/whisper_service.dart` | Graba audio y transcribe con whisper.cpp local |
| `lib/services/on_device_llm_service.dart` | Carga y ejecuta Qwen2.5-3B con llama_cpp_dart |
| `lib/services/ia_service.dart` | Orquesta el bucle ReAct, elige el modo (on-device / ollama / parser) |
| `lib/services/tool_action_executor.dart` | Traduce el JSON del LLM en llamadas HTTP al ERP |
| `lib/services/local_nlp_service.dart` | Parser Dart de respaldo (sin LLM, 100% local) |
| `lib/screens/ia/ia_chat_screen.dart` | UI del chat, conecta Whisper → IaService → chat |
| `lib/config/api_config.dart` | URLs del API Gateway y del servidor Ollama |

---

## Patrón ReAct — cómo funciona paso a paso

**Ejemplo:** usuario dice _"registra cliente Ana Lima y venta de arroz 5 unidades"_

```
[1] THOUGHT  → Qwen lee el historial + spec OpenAPI
               devuelve: {"tool":"cliente","action":"crear","payload":{"nombre":"Ana","apellido":"Lima"}}

[2] ACTION   → ToolActionExecutor hace POST /clientes
               resultado: {"id":"uuid-99", "nombre":"Ana", ...}

[3] OBSERVATION → se agrega al historial: "Observation: id=uuid-99"

[4] THOUGHT  → Qwen lee el historial actualizado
               devuelve: {"tool":"venta","action":"registrar","payload":{"producto":"arroz","cantidad":5,"clienteId":"uuid-99"}}

[5] ACTION   → ToolActionExecutor hace POST /ventas
               resultado: venta registrada ok

[6] OBSERVATION → "Observation: venta ok"

[7] THOUGHT  → Qwen devuelve: {"tool":"finalizado","action":"ninguna","payload":{}}

[8] FIN      → bucle termina, se muestran los resultados en el chat
```

> **Clave para el profesor:** el LLM usa el `id` de la Observation anterior para enlazar la venta con el cliente. Nunca hardcodeamos esa lógica en Dart.

---

## Modos de IA disponibles

| Modo | Descripción | Requiere internet |
|------|-------------|-------------------|
| **onDevice** (default) | Qwen2.5-3B corriendo en el teléfono con llama_cpp_dart | ❌ No |
| **ollama** | Gemma/modelo en servidor EC2 o PC local vía Ollama | ✅ Sí (WiFi) |
| **local (Parser)** | Parser Dart con regex/NLP, sin LLM | ❌ No |
| ~~gemini~~ | Removido de la UI (no lo pidió el profesor) | — |

**Fallback automático:** si Qwen falla al cargar (`libmtmd.so`), el sistema cambia solo al Parser local y muestra el banner naranja con botón "Reintentar".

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
3. **Historial acumulado** — todos los Thought/Action/Observation anteriores

Responde SOLO con un objeto JSON por turno. No puede responder en texto libre.

---

## Preguntas frecuentes de defensa

**¿Por qué Whisper y no el STT del sistema?**
Whisper corre 100% local con whisper.cpp. El STT del sistema Android puede requerir internet según el dispositivo.

**¿Por qué Qwen2.5-3B y no un modelo más grande?**
Es el modelo más grande que cabe en un teléfono con ~2GB de RAM disponible para el modelo. Q4_K_M da buena calidad con ese tamaño.

**¿Qué pasa si el LLM genera JSON inválido?**
`_extraerJson()` en `ia_service.dart` intenta extraer el primer objeto/array JSON del texto. Si falla, el bucle termina limpiamente.

**¿Cómo evita bucles infinitos el ReAct?**
`maxIteraciones = 8`. Si el LLM no devuelve `{"tool":"finalizado"}` en 8 turnos, el bucle para solo.

**¿Las llamadas HTTP son reales?**
Sí. `ToolActionExecutor` llama al API Gateway de AWS (`wc4m2zupe2.execute-api.us-east-2.amazonaws.com/dev`) con headers `x-api-role: admin` y `x-tenant-id: default`. Cada servicio tiene timeout de 15 segundos.
