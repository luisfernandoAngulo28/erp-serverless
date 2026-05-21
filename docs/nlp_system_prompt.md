# Sistema NLP del ERP — System Prompt para Ollama

## ¿Qué hace este componente?

Convierte instrucciones en **lenguaje natural** (texto libre del usuario) en **comandos JSON estructurados** que la app Flutter puede ejecutar llamando a la API del backend.

```
Usuario escribe texto  →  Ollama (LLM)  →  JSON  →  Servicio Flutter  →  API AWS
```

---

## Flujo completo

```
"registrar cliente Juan Perez"
        ↓
  [System Prompt + texto del usuario]  →  Ollama
        ↓
[{"tool":"cliente","action":"crear","payload":{"nombre":"Juan","apellido":"Perez"}}]
        ↓
  ClientesService.crear(nombre: "Juan", apellido: "Perez")
        ↓
  POST /clientes  →  AWS Lambda  →  DynamoDB
```

---

## Anatomía del System Prompt

### 1. Definición de rol
```
Eres un asistente ERP. Convierte instrucciones a JSON. Sin texto extra.
```
- Le dice al modelo que **solo debe responder JSON**, nunca texto conversacional.
- Restricción clave: "Sin texto extra" evita que el modelo explique o justifique su respuesta.

### 2. Formato de salida forzado
```
SALIDA: Array JSON. Cada elemento: {"tool":"...","action":"...","payload":{...}}
```
- Siempre un **array** (no un objeto) para soportar múltiples acciones en una instrucción.
- Estructura fija de 3 campos: `tool`, `action`, `payload`.

### 3. Herramientas válidas
```
cliente: crear, listar, eliminar
producto: crear, listar, actualizar_precio, eliminar
inventario: actualizar_stock, consultar_stock, listar_movimientos
compra: registrar, listar, recibir
venta: registrar, listar, cancelar
```
- Define el **dominio cerrado** del modelo — solo puede usar estas herramientas.
- Evita que el modelo invente acciones que no existen en el backend.

### 4. Manejo de casos fuera de dominio
```json
[{"tool":"desconocido","action":"ninguna","payload":{"mensaje":"No es una instrucción ERP"}}]
```
- Si el usuario escribe algo que no es una instrucción ERP (ej: "¿cómo estás?"), el modelo devuelve este JSON especial.
- La app detecta `tool:"desconocido"` y muestra un mensaje al usuario en lugar de intentar ejecutar algo.

### 5. Few-shot prompting (ejemplos)
Los ejemplos son la parte más importante del prompt. Le enseñan al modelo el **patrón de transformación**:

| Instrucción natural | JSON resultante |
|---|---|
| `"registrar cliente Juan Perez"` | `[{"tool":"cliente","action":"crear","payload":{"nombre":"Juan","apellido":"Perez"}}]` |
| `"listar clientes y listar productos"` | Array con 2 elementos |
| `"compra arroz proveedor ABC 10 kg 45 bolivianos"` | Extrae producto, proveedor, cantidad, precio, moneda |
| `"actualizar precio arroz a 15 bolivianos"` | Identifica acción `actualizar_precio` |

**Técnica usada**: Few-shot prompting — mostrar ejemplos entrada→salida para que el modelo generalice el patrón sin necesidad de entrenamiento.

### 6. Concatenación del texto del usuario
```
Instrucción del usuario: [aquí va el texto que escribe el usuario]
```
- El prompt termina con este prefijo y la app concatena el texto real del usuario al final.
- El modelo completa la oración devolviendo el JSON correspondiente.

---

## Por qué el array permite múltiples acciones

```
"registrar cliente Maria Lopez y venta arroz 10 unidades 15 bolivianos"
→ [
    {"tool":"cliente","action":"crear","payload":{"nombre":"Maria","apellido":"Lopez"}},
    {"tool":"venta","action":"registrar","payload":{"producto":"arroz","cantidad":10,"precio":15,"moneda":"bolivianos"}}
  ]
```
La app itera el array y ejecuta cada acción secuencialmente, permitiendo **operaciones batch** desde una sola instrucción de voz o texto.

---

## Servicios Flutter que consumen el JSON

| `tool` en JSON | Servicio Flutter |
|---|---|
| `cliente` | `ClientesService` |
| `producto` | `ProductosService` |
| `inventario` | `InventarioService` |
| `compra` | `ComprasService` |
| `venta` | `VentasService` |

El ejecutor (`tool_action_executor.dart`) lee el `tool` y `action` del JSON y despacha al servicio correcto.

---

## Resumen

Este system prompt convierte Ollama en un **parser de lenguaje natural → comandos ERP**, actuando como capa de interpretación entre lo que escribe/dice el usuario y las llamadas HTTP a la API serverless en AWS.
