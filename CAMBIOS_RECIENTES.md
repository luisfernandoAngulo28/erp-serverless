# Cambios y Mejoras Recientes — ERP Serverless
> Sesión de trabajo: 09 de junio de 2026

---

## Resumen ejecutivo

Se implementaron **8 mejoras** distribuidas entre el backend (AWS Lambda) y la app mobile (Flutter). El objetivo fue corregir errores reales, mejorar rendimiento y demostrar visualmente las mejoras de tiempo de ejecución ante el docente evaluador.

---

## 1. Voz directa sin mostrar texto en el campo de entrada

**Archivo:** `mobile_app/lib/screens/ia/ia_chat_screen.dart`

**¿Qué hace?**
Cuando el usuario graba un mensaje de voz, el texto transcrito ya **no aparece en el campo de texto**. En cambio, se envía directamente al chat como mensaje de usuario.

**¿Por qué lo hicimos?**
El docente observó que al usar el micrófono, el texto aparecía brevemente en el campo de escritura antes de enviarse, lo cual no era el comportamiento esperado para una interfaz de voz. El flujo correcto es: graba → transcribe → envía, sin pasar por el campo de texto.

```dart
// Antes (incorrecto):
_ctrl.text = textoTranscrito;
_enviar();

// Después (correcto):
_enviar(textoTranscrito, true); // envío directo, isVoice = true
```

---

## 2. Campo de texto se colapsa durante la grabación

**Archivo:** `mobile_app/lib/screens/ia/ia_chat_screen.dart`

**¿Qué hace?**
Mientras el usuario graba con el micrófono, el campo de texto y los botones desaparecen y son reemplazados por un indicador animado centrado que muestra el estado actual: "Escuchando...", "Grabando...", "Transcribiendo..." o "Procesando...".

**¿Por qué lo hicimos?**
Mejora la experiencia de usuario (UX): el campo de texto vacío durante la grabación era confuso. El indicador animado comunica claramente que el sistema está trabajando y le da feedback visual al usuario.

```dart
// AnimatedSwitcher alterna entre el indicador de grabación y el input normal
child: grabandoVoz
    ? _buildGrabandoIndicador()   // ícono pulsante + estado + botón detener
    : _buildInputNormal(),        // campo de texto + botones normales
```

---

## 3. Streaming de tokens — respuesta palabra por palabra

**Archivos:**
- `mobile_app/lib/services/on_device_llm_service.dart`
- `mobile_app/lib/services/ia_service.dart`
- `mobile_app/lib/screens/ia/ia_chat_screen.dart`

**¿Qué hace?**
En lugar de mostrar "Procesando..." hasta que el modelo termina de generar toda la respuesta, ahora los tokens aparecen **en tiempo real**, palabra por palabra, en la burbuja de carga. El usuario ve el razonamiento del modelo mientras se genera.

**¿Por qué lo hicimos?**
El docente mencionó que era importante demostrar mejoras en tiempos de ejecución. Con el streaming, aunque el tiempo total es el mismo, la **percepción de velocidad mejora drásticamente**: el usuario ve respuesta inmediata en lugar de una pantalla bloqueada. Es la misma técnica que usa ChatGPT.

```
Implementación en 3 capas:
  OnDeviceLlmService  →  expone onToken callback desde llama_cpp_dart
  IaService           →  reenvía onToken a quien lo registre
  IaChatScreen        →  actualiza _streamingTokens en cada token → setState()
```

---

## 4. Badge de tiempo de inferencia ⚡ en el razonamiento del modelo

**Archivos:**
- `mobile_app/lib/models/ia_message.dart`
- `mobile_app/lib/screens/ia/ia_chat_screen.dart`

**¿Qué hace?**
En cada burbuja "Razonamiento del modelo" aparece un badge naranja con el tiempo exacto que tardó el LLM en generar esa decisión:

```
🧠 Razonamiento del modelo        20:52   ⚡ 1.4s
```

Si el tiempo es menor a 1 segundo, muestra milisegundos (ej. `⚡ 843ms`). Si es mayor, muestra segundos con un decimal (ej. `⚡ 2.1s`).

**¿Por qué lo hicimos?**
El docente escribió en el grupo: *"Es importante que muestren mejoras significativas en los tiempos de ejecución"*. Este badge hace que el tiempo de inferencia sea **visible y medible** en pantalla, demostrando directamente la velocidad del modelo on-device (Qwen2.5 corriendo en el teléfono sin servidor).

```dart
// IaMessage ahora guarda el tiempo medido
factory IaMessage.pensando(String mensaje, {Map<String, dynamic>? actionJson, int? elapsedMs})

// En _enviar(): se mide el tiempo antes y después de cada llamada LLM
final elapsed = DateTime.now().difference(_tiempoInicioLlm!).inMilliseconds;
_messages.add(IaMessage.pensando(stepMsg, actionJson: actionData, elapsedMs: elapsed));
```

---

## 5. Backend Fix A — Centralización de `to_json_safe()` (principio DRY)

**Archivos:**
- `src/handlers/http_utils.py` ← función centralizada aquí
- `src/handlers/ventas.py`, `compras.py`, `inventario.py`, `productos.py` ← eliminada copia local

**¿Qué hace?**
La función `to_json_safe()` convierte tipos de DynamoDB (como `Decimal`) a tipos serializables por JSON. Antes existía copiada en 4 archivos diferentes. Ahora vive en un solo lugar (`http_utils.py`) y todos los handlers la importan.

**¿Por qué lo hicimos?**
Aplicar el principio **DRY** (Don't Repeat Yourself). Tener la misma función en 4 lugares significa que si hay un bug, hay que corregirlo en 4 lugares. Con la centralización, un solo cambio aplica a todo el sistema.

```python
# http_utils.py — definición única
def to_json_safe(obj):
    if isinstance(obj, list):
        return [to_json_safe(i) for i in obj]
    if isinstance(obj, dict):
        return {k: to_json_safe(v) for k, v in obj.items()}
    if isinstance(obj, Decimal):
        return int(obj) if obj == int(obj) else float(obj)
    return obj
```

---

## 6. Backend Fix B — Race condition en actualización de stock

**Archivos:** `src/handlers/ventas.py`, `src/handlers/compras.py`

**¿Qué hace?**
Al registrar una venta o recibir mercancía, la actualización de stock ahora usa `ConditionExpression` de DynamoDB para garantizar que el stock en la base de datos sigue siendo el valor que leyó antes de modificarlo. Si otro proceso modificó el stock en el intermedio, la operación falla con error 409 (Conflict) en lugar de silenciosamente sobrescribir un valor incorrecto.

**¿Por qué lo hicimos?**
Sin esto, en un sistema con múltiples peticiones simultáneas (ej. dos ventas del mismo producto al mismo tiempo), ambas leerían stock=10, ambas restarían 1, y ambas escribirían stock=9, cuando el resultado correcto es stock=8. Esto se llama **race condition**. El `ConditionExpression` hace la operación atómica a nivel de DynamoDB.

```python
# ventas.py — actualización atómica
tabla.update_item(
    Key={'productoId': producto_id},
    UpdateExpression='SET stock = :nuevo',
    ConditionExpression='stock = :stock_actual',  # ← falla si cambió
    ExpressionAttributeValues={
        ':nuevo':        Decimal(str(nuevo_stock)),
        ':stock_actual': Decimal(str(stock_actual)),
    }
)
```

---

## 7. Backend Fix C — Paginación completa de DynamoDB con `scan_all()`

**Archivos:**
- `src/handlers/http_utils.py` ← función `scan_all()` centralizada
- `src/handlers/ventas.py`, `compras.py`, `inventario.py`, `productos.py`, `clientes.py`

**¿Qué hace?**
DynamoDB limita cada `scan` a 1 MB de datos. Si hay más registros, devuelve un `LastEvaluatedKey` para continuar. La función `scan_all()` hace esto automáticamente en un loop hasta obtener **todos los registros**, sin límite.

**¿Por qué lo hicimos?**
Con la implementación anterior, si había más de ~4000 productos/ventas/clientes en DynamoDB, los listados estaban **truncados silenciosamente** sin ningún aviso al usuario. En producción esto es un bug crítico: el sistema reporta datos incompletos. `scan_all()` garantiza integridad de datos.

```python
# http_utils.py
def scan_all(table, **kwargs):
    items = []
    kwargs.pop('Limit', None)
    while True:
        result = table.scan(**kwargs)
        items.extend(result.get('Items', []))
        last_key = result.get('LastEvaluatedKey')
        if not last_key:
            break
        kwargs['ExclusiveStartKey'] = last_key
    return items
```

---

## 8. Diagramas PlantUML de arquitectura

**Archivo:** `diagramas.puml`

**¿Qué hace?**
Contiene 4 diagramas de la arquitectura del sistema en formato PlantUML:

| Diagrama | Tipo | Descripción |
|---|---|---|
| Arquitectura General | Componentes | AWS SAM + DynamoDB + API Gateway + App Flutter |
| Flujo ReAct | Secuencia | Loop de razonamiento LLM → herramienta → resultado |
| Estructura Mobile SOLID | Clases | IaService, OnDeviceLlmService, ToolActionExecutor |
| VAD + Prewarm Flow | Actividad | Flujo de voz con detección de silencio y prewarm del modelo |

**¿Por qué lo hicimos?**
Para comunicar visualmente la arquitectura ante el tribunal evaluador. Los diagramas se pueden renderizar en VS Code con la extensión PlantUML o en [plantuml.com](https://www.plantuml.com/plantuml).

---

## Tabla resumen de cambios

| # | Área | Cambio | Impacto |
|---|---|---|---|
| 1 | Mobile UX | Voz directa sin campo de texto | Corrección de bug reportado por docente |
| 2 | Mobile UX | Campo colapsa durante grabación | Mejor feedback visual al usuario |
| 3 | Mobile AI | Streaming token por token | Respuesta percibida instantánea |
| 4 | Mobile UI | Badge ⚡ tiempo de inferencia | Demuestra velocidad del modelo on-device |
| 5 | Backend | Centralizar `to_json_safe()` | DRY — un solo punto de mantenimiento |
| 6 | Backend | `ConditionExpression` en stock | Elimina race condition en escrituras concurrentes |
| 7 | Backend | `scan_all()` con paginación | Datos completos sin truncamiento silencioso |
| 8 | Docs | Diagramas PlantUML | Visualización de arquitectura para defensa |

---

## Archivos modificados

```
mobile_app/lib/screens/ia/ia_chat_screen.dart   ← UX voz + streaming + badge ⚡
mobile_app/lib/models/ia_message.dart           ← campo elapsedMs
mobile_app/lib/services/ia_service.dart         ← onToken callback
mobile_app/lib/services/on_device_llm_service.dart  ← streaming tokens
src/handlers/http_utils.py                      ← to_json_safe() + scan_all()
src/handlers/ventas.py                          ← ConditionExpression + scan_all
src/handlers/compras.py                         ← ConditionExpression + scan_all
src/handlers/inventario.py                      ← scan_all
src/handlers/productos.py                       ← scan_all
src/handlers/clientes.py                        ← scan_all
diagramas.puml                                  ← 4 diagramas de arquitectura
```
