# 🤖 Tool Actions y Modelos de Voz — Documentación para Clase

> **Proyecto:** ERP Serverless | **App:** Flutter + AWS Lambda + DynamoDB  
> **Fecha:** Mayo 2026

---

## 1. ¿Qué son los Tool Actions?

Los modelos de lenguaje (LLM) por defecto solo generan **texto**. Para que puedan *hacer cosas* en el mundo real (consultar APIs, bases de datos, etc.), se les da acceso a **Tool Actions** — pequeñas especificaciones de código que el modelo puede "invocar" cuando decide que son necesarias.

```
Usuario: "Registrar venta de arroz 10 unidades"
         │
         ▼
    LLM lee las herramientas disponibles
         │
         ▼  Decide: {"tool":"venta", "action":"registrar", "payload":{...}}
         │
         ▼
    Código ejecuta → POST /ventas → AWS Lambda → DynamoDB
         │
         ▼
    ✅ "Venta registrada exitosamente"
```

**Es el estado del arte actual** en el desarrollo de aplicaciones empresariales con IA.

---

## 2. Patrón ReAct — Cómo lo implementamos

El patrón **ReAct** (Reason + Act) permite al LLM ejecutar múltiples acciones en secuencia, usando el resultado de cada una como contexto para la siguiente.

```
Prompt del usuario: "Registrar cliente Ana Lima y venderle arroz"

Turno 1 → LLM piensa: "Primero crear el cliente"
         → Action: {"tool":"cliente","action":"crear","payload":{"nombre":"Ana","apellido":"Lima"}}
         → Observation: {"id":"uuid-123","nombre":"Ana"}

Turno 2 → LLM piensa: "Ahora registrar la venta con el ID real"
         → Action: {"tool":"venta","action":"registrar","payload":{"producto":"arroz","clienteId":"uuid-123"}}
         → Observation: "Venta registrada"

Turno 3 → {"tool":"finalizado","action":"ninguna","payload":{}}
```

**Archivo:** [`lib/services/ia_service.dart`](lib/services/ia_service.dart) → método `ejecutarReAct()`

---

## 3. Los 4 Modos de IA — Comparativa

| Modo | Ícono | Dónde corre | Requiere red | Velocidad |
|------|-------|-------------|-------------|-----------|
| **On-Device** | 📱 | En el teléfono (llama_cpp_dart + Gemma 2B GGUF) | ❌ No | Lento (CPU) |
| **Ollama** | ☁️ | EC2 en AWS / PC local | ✅ WiFi | Rápido |
| **Parser** | `</>` | Dart puro en el teléfono | ❌ No | Instantáneo |
| **Gemini API** | ✨ | Google Cloud | ✅ Internet | Muy rápido |

### Herramientas mencionadas en clase

| Herramienta | Uso en el proyecto |
|---|---|
| **LangChain** | Inspiración para el ReAct loop — `ia_service.dart` implementa el mismo patrón |
| **Google AI SDK** | Usado via `google_generative_ai` para el modo Gemini |
| **llama_cpp_dart** | LLM on-device (Gemma 2B corriendo en el teléfono) |

---

## 4. Modelos de Voz — Speech-to-Text

> **Comentario del Ingeniero:**
> *"El Modelo de audio lo único que hará es transformar voz a texto. Ese texto (output) es el que deben pasarle al Modelo que ya tienen (texto a sus endpoints de su ERP)."*

### Pipeline oficial del proyecto

```
┌──────────────────┐     texto      ┌──────────────────────┐     HTTP      ┌────────────┐
│  MODELO DE AUDIO │ ─────────────▶ │  MODELO EXISTENTE    │ ────────────▶ │  ERP AWS   │
│  (Solo voz→texto)│                │  (ReAct + LLM)       │               │  Lambda    │
│                  │                │  Texto → Tool Actions │               │  DynamoDB  │
│  • STT nativo    │                │  → Endpoints ERP      │               │            │
│  • Whisper HF    │                │                      │               │            │
└──────────────────┘                └──────────────────────┘               └────────────┘
       ETAPA 1                              ETAPA 2                           ETAPA 3
    (Lo nuevo de                       (Ya existía en
      la clase)                          el proyecto)
```

**El modelo de audio NO interpreta ni decide.** Solo transcribe. El texto resultante se pasa directamente al modelo existente que ya saben usar.

---

### Implementación — Etapa 1: Modelo de Audio (voz → texto)

El proyecto implementa **dos modelos** para la Etapa 1:

### 🎤 STT Nativo (botón rojo) — Motor del SO
- Usa el motor del sistema operativo Android/iOS.
- Paquete: `speech_to_text`.
- **No** usa un modelo de ML de HuggingFace.

### 🎙 Whisper via HuggingFace (botón naranja) ← **El pedido del profesor**
- Usa el modelo **preentrenado** `openai/whisper-large-v3` desde HuggingFace.
- **Flujo exacto:**

```
Usuario toca el botón naranja 🎙
         │
         ▼ ETAPA 1 — Modelo de Audio (solo voz → texto)
    Graba audio WAV (16kHz mono)
         │
         ▼
    POST https://api-inference.huggingface.co/models/openai/whisper-large-v3
    → {"text": "registrar venta de arroz 10 unidades"}
         │
         ▼ ETAPA 2 — Modelo Existente (texto → ERP)
    _enviar(texto) → ejecutarReAct(texto) → LLM decide Tool Actions
         │
         ▼ ETAPA 3 — Endpoints ERP
    POST /ventas → Lambda → DynamoDB
         │
         ▼
    ✅ "Venta de arroz registrada — 10 unidades."
```

**Archivo:** [`lib/services/whisper_service.dart`](lib/services/whisper_service.dart)

### ¿Por qué Whisper y no el STT del SO?

| Criterio | STT del SO | Whisper (HuggingFace) |
|---|---|---|
| Es un modelo preentrenado | ❌ | ✅ `openai/whisper-large-v3` |
| Plataforma | Solo Android/iOS | Cualquier plataforma |
| Control del modelo | Sin control | Puedes cambiarlo en HF |
| Lo que pide el profesor | ❌ | ✅ |

---


## 5. Configuración para ejecutar

### App Flutter
```bash
cd mobile_app
flutter pub get
flutter run
```

### Configurar Whisper (HuggingFace)
1. Ir a https://huggingface.co/settings/tokens
2. Crear un token de tipo "Read"
3. Reemplazar en [`lib/services/whisper_service.dart`](lib/services/whisper_service.dart):
   ```dart
   static const String _hfToken = 'hf_TU_TOKEN_AQUI';
   ```

### Configurar Gemini API
1. Ir a https://aistudio.google.com/app/apikey
2. Crear una API key gratuita
3. Reemplazar en [`lib/config/api_config.dart`](lib/config/api_config.dart):
   ```dart
   static const String geminiApiKey = 'AIzaSy_TU_KEY_AQUI';
   ```

### Servidor Python (opcional)
```bash
cd mobile_app
pip install fastapi uvicorn llama-cpp-python
uvicorn ia_server:app --host 0.0.0.0 --port 8000 --reload
```
> El servidor funciona **sin** el archivo `.gbnf` — el modelo usa few-shot learning en el prompt.

---

## 6. Arquitectura completa del proyecto

```
┌─────────────────────────────────────────────────────────────┐
│                   App Flutter (mobile_app/)                  │
│                                                              │
│  ┌─────────────┐    ┌──────────────────────────────────────┐│
│  │  IaChatScreen│    │         IaService (ReAct loop)       ││
│  │             │───▶│                                       ││
│  │ 🎤 STT nativo│    │  ejecutarReAct(prompt)               ││
│  │ 🎙 Whisper  │    │    ├── _llamarLlm() → OnDevice/Ollama ││
│  │ ✨ Gemini   │    │    │              → Gemini API        ││
│  │ </> Parser  │    │    └── ToolActionExecutor.ejecutar()  ││
│  └─────────────┘    └──────────────────────────────────────┘│
└─────────────────────────────────────────────────────────────┘
            │                         │
            │ Whisper API             │ Tool Actions
            ▼                         ▼
   HuggingFace              AWS API Gateway
   openai/                    │
   whisper-large-v3           ├── /clientes  → Lambda → DynamoDB
                              ├── /productos → Lambda → DynamoDB
                              ├── /inventario→ Lambda → DynamoDB
                              ├── /compras   → Lambda → DynamoDB
                              └── /ventas    → Lambda → DynamoDB
```

---

## 7. Glosario para la presentación

| Término | Definición |
|---|---|
| **Tool Action** | Especificación de una función que el LLM puede invocar. Formato: `{tool, action, payload}` |
| **ReAct** | Patrón: Reason (pensar) → Act (ejecutar) → Observe (ver resultado) → repetir |
| **Few-shot learning** | El modelo aprende el patrón solo con ejemplos en el prompt, sin reentrenamiento |
| **on-device** | El modelo corre directamente en el celular, sin servidor externo |
| **GGUF** | Formato de modelo cuantizado para correr LLMs en hardware limitado |
| **Whisper** | Modelo de OpenAI para Speech-to-Text, disponible gratuitamente en HuggingFace |
| **Gemini Flash** | LLM de Google, rápido y gratuito para desarrollo via API |
