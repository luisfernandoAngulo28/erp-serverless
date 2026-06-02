# Flujo completo del sistema ERP Serverless

Este documento explica, paso a paso y con fragmentos reales del código, cómo funciona
el sistema desde que el usuario habla o escribe hasta que el dato llega a DynamoDB.

---

## Índice

1. [Arquitectura general](#1-arquitectura-general)
2. [Capa de UI — IaChatScreen](#2-capa-de-ui--iachatscreen)
3. [IaService — el cerebro del sistema](#3-iaservice--el-cerebro-del-sistema)
4. [Los 4 modos de inferencia](#4-los-4-modos-de-inferencia)
5. [Patrón ReAct — cómo el LLM decide qué hacer](#5-patrón-react--cómo-el-llm-decide-qué-hacer)
6. [LocalNlpService — parser sin internet](#6-localnlpservice--parser-sin-internet)
7. [ToolActionExecutor — el registro de ejecutores (SOLID)](#7-toolactionexecutor--el-registro-de-ejecutores-solid)
8. [Los Executors por dominio](#8-los-executors-por-dominio)
9. [Los Services HTTP — llamada real a AWS](#9-los-services-http--llamada-real-a-aws)
10. [ToolActionResult — cómo viaja la respuesta](#10-toolactionresult--cómo-viaja-la-respuesta)
11. [Diagrama de flujo completo](#11-diagrama-de-flujo-completo)
12. [Principios SOLID aplicados](#12-principios-solid-aplicados)

---

## 1. Arquitectura general

```
[Usuario habla/escribe]
        │
        ▼
 IaChatScreen (UI)
        │  llama a
        ▼
  IaService.ejecutarReAct()
        │
        ├── Modo LLM (on-device / Ollama / Gemini)
        │       └── Bucle ReAct: LLM → JSON → ejecutar → observar → repetir
        │
        └── Modo Parser local (sin internet, sin LLM)
                └── LocalNlpService.parsear() → JSON directo
        │
        ▼
 ToolActionExecutor.ejecutar()   ← registro de 6 executors
        │
        ▼
 XxxExecutor.ejecutar()          ← lógica de negocio del dominio
        │
        ▼
 XxxService.crear() / listar()   ← HTTP a AWS API Gateway
        │
        ▼
 AWS Lambda (Node.js)  →  DynamoDB
```

El dato nunca se guarda en el teléfono — todo llega a AWS.
El teléfono solo procesa lenguaje y ejecuta las llamadas HTTP.

---

## 2. Capa de UI — IaChatScreen

El usuario escribe (o habla) en `ia_chat_screen.dart`. Al presionar enviar:

```dart
// ia_chat_screen.dart
Future<void> _enviar() async {
  final texto = _controller.text.trim();
  if (texto.isEmpty) return;

  // 1. Agrega la burbuja del usuario a la pantalla
  setState(() {
    _messages.add(IaMessage(role: MessageRole.user, text: texto));
    _isLoading = true;
  });

  // 2. Llama al servicio IA con el texto
  final resultados = await _ia.ejecutarReAct(
    texto,
    executor: _executor,          // ToolActionExecutor
    onStep: (msg, esLlm, data) {  // callback: cada paso del LLM
      setState(() => _messages.add(/* burbuja de progreso */));
    },
  );

  // 3. Muestra el resultado final
  setState(() {
    _messages.add(IaMessage(role: MessageRole.bot, text: resultados...));
    _isLoading = false;
  });

  // 4. Guarda el historial en SharedPreferences (máx 60 mensajes)
  await _guardarHistorial();
}
```

**¿Por qué `onStep`?**
El bucle ReAct puede tardar varios segundos (el LLM toma decisiones en secuencia).
El `onStep` permite mostrar burbujas intermedias en la UI mientras el sistema trabaja,
en lugar de esperar en silencio.

---

## 3. IaService — el cerebro del sistema

`ia_service.dart` decide qué motor usar y coordina todo.

```dart
// ia_service.dart
enum IaMode {
  local,     // Parser Dart 100% on-device, sin internet
  onDevice,  // LLM Gemma 2B corriendo en el teléfono (llama_cpp_dart)
  ollama,    // Gemma 2B en servidor EC2 por WiFi
  gemini,    // Gemini 1.5 Flash vía API de Google
}

class IaService {
  IaMode modoActivo = IaMode.onDevice; // default
  bool onDeviceFailed = false;         // si la librería nativa falla

  // Callback para avisar a la UI que se hizo un fallback
  void Function(String mensaje)? onFallbackToParser;
}
```

**¿Por qué 4 modos?**
- `local` → siempre funciona, sin internet, sin modelo descargado
- `onDevice` → privacidad total, sin servidor, pero requiere modelo GGUF en el teléfono
- `ollama` → más potente, requiere WiFi y servidor EC2
- `gemini` → el más capaz, requiere internet y API key de Google

---

## 4. Los 4 modos de inferencia

### Modo `local` — Parser Dart puro

```dart
Future<IaMessage> _inferirLocal(String prompt) async {
  await Future.delayed(const Duration(milliseconds: 300)); // sensación de procesamiento
  final jsonStr = _nlp.parsearAJson(prompt);  // reglas Dart, sin red
  return IaMessage.fromResponse(jsonStr);
}
```

El `LocalNlpService` convierte texto → JSON con reglas `if/contains`.
No necesita internet ni modelo de IA. Funciona siempre.

### Modo `onDevice` — LLM en el teléfono

```dart
Future<String> _llamarLlm(String prompt) async {
  if (modoActivo == IaMode.onDevice) {
    return _onDevice.generar(prompt); // llama_cpp_dart: modelo .gguf en el teléfono
  }
  // ...
}
```

Si la librería nativa (`libllama.so`) no se encuentra, hace **fallback automático**:

```dart
} catch (e) {
  if (modoActivo == IaMode.onDevice) {
    onDeviceFailed = true;
    onFallbackToParser?.call('⚠️ LLM falló. Usando Parser local como respaldo.');
    return _ejecutarConParserLocal(userPrompt, executor: executor);
  }
}
```

### Modo `ollama` — Servidor remoto

```dart
Future<String> _llamarOllama(String prompt) async {
  final res = await http.post(
    Uri.parse(ApiConfig.iaGenerate),    // http://EC2_IP:11434/api/generate
    body: jsonEncode({
      'model': 'gemma-erp',
      'prompt': prompt,
      'stream': false,
      'options': {'temperature': 0.05}, // temperatura baja → respuestas más deterministas
    }),
  ).timeout(const Duration(seconds: 120));

  final data = jsonDecode(res.body);
  return data['response'].toString().trim();
}
```

### Modo `gemini` — Google API

```dart
Future<String> _llamarGemini(String prompt) async {
  final model = GenerativeModel(
    model: 'gemini-1.5-flash',
    apiKey: ApiConfig.geminiApiKey,
    generationConfig: GenerationConfig(temperature: 0.05, maxOutputTokens: 512),
  );
  final response = await model.generateContent([Content.text(prompt)]);
  return (response.text ?? '').trim();
}
```

---

## 5. Patrón ReAct — cómo el LLM decide qué hacer

ReAct significa **Reason + Act**. En lugar de que el código adivine qué quiere el
usuario, el LLM lee la especificación de la API y decide solo, paso a paso.

### El system prompt (lo que el LLM lee)

```dart
static const String _systemPromptReAct = '''
Eres un agente ERP. Lees la especificación OpenAPI y eliges UN tool action por turno.
Responde SOLO con JSON. Sin texto adicional.

OPENAPI 3.0 ENDPOINTS:
POST /clientes {nombre,apellido}         → {"tool":"cliente","action":"crear","payload":{...}}
GET  /clientes                           → {"tool":"cliente","action":"listar","payload":{}}
POST /productos {nombre,precio}          → {"tool":"producto","action":"crear","payload":{...}}
POST /ventas {producto,cantidad,clienteId} → {"tool":"venta","action":"registrar","payload":{...}}
FIN  todas las acciones completadas      → {"tool":"finalizado","action":"ninguna","payload":{}}
''';
```

**¿Por qué un JSON por turno?**
Los modelos pequeños (Gemma 2B) son poco fiables generando arrays largos de JSON.
Pidiendo un objeto por respuesta se reduce drásticamente el error de formato.

### El bucle ReAct

```dart
Future<List<ToolActionResult>> ejecutarReAct(String userPrompt, ...) async {
  final historial = StringBuffer()
    ..writeln(_systemPromptReAct)
    ..writeln('Instrucción del usuario: $userPrompt');

  for (var i = 0; i < 8; i++) {   // máximo 8 pasos para evitar bucles infinitos

    // ── THOUGHT: el LLM lee el historial y elige la próxima acción ──
    final respuestaLlm = await _llamarLlm(historial.toString());
    final action = jsonDecode(_extraerJson(respuestaLlm));

    if (action['tool'] == 'finalizado') break; // el LLM dice que terminó

    // ── ACTION: ejecutar la herramienta en el ERP (HTTP real) ──
    final resultado = await executor.ejecutar(action);

    // ── OBSERVATION: inyectar el resultado en el historial ──
    historial.writeln('Observation: ${resultado.mensaje}');
    final id = resultado.data?['id'];
    if (id != null) historial.writeln('id=$id'); // el LLM usará este ID en el siguiente paso

    if (!resultado.exito) break; // si falló, no seguir
  }
}
```

### Ejemplo concreto paso a paso

```
Usuario: "Registra cliente Ana Lima y venta de arroz 5 unidades"

Iteración 1:
  Thought → {"tool":"cliente","action":"crear","payload":{"nombre":"Ana","apellido":"Lima"}}
  Action  → ClienteExecutor.ejecutar("crear", {...}) → POST /clientes → DynamoDB
  Observation → "✅ Cliente Ana Lima creado." + id=uuid-abc

Iteración 2 (el LLM ve el id=uuid-abc en el historial):
  Thought → {"tool":"venta","action":"registrar","payload":{"producto":"arroz","cantidad":5,"clienteId":"uuid-abc"}}
  Action  → VentaExecutor.ejecutar("registrar", {...}) → POST /ventas → DynamoDB
  Observation → "✅ Venta registrada."

Iteración 3:
  Thought → {"tool":"finalizado","action":"ninguna","payload":{}}
  → BREAK
```

El LLM usa el `id` del cliente creado para vincularlo a la venta.
**El código no lo hace manualmente — el LLM lo infiere del historial.**

---

## 6. LocalNlpService — parser sin internet

Cuando no hay LLM disponible, el `LocalNlpService` analiza el texto con reglas Dart.

### Paso 1: dividir por intenciones

```dart
// "registrar cliente Juan y listar productos"
//    → ["registrar cliente Juan", "listar productos"]

List<String> _dividirSegmentos(String texto) {
  final partes = texto.split(RegExp(r'\s+y\s+', caseSensitive: false));
  // Reagrupa "actualizar precio arroz a 15" para que el "a 15" no se corte
  // ...
  return resultado;
}
```

### Paso 2: preprocesar números escritos

```dart
// "compra diez unidades a cincuenta bolivianos"
//  → "compra 10 unidades a 50 bolivianos"

static String _preprocesar(String seg) {
  const nums = {
    r'\bdiez\b': '10',
    r'\bveinticinco\b': '25',
    r'\bcincuenta\b': '50',
    r'\bcien(to)?\b': '100',
    // ... (ES + EN)
  };
  var s = seg;
  nums.forEach((pat, rep) {
    s = s.replaceAll(RegExp(pat, caseSensitive: false), rep);
  });
  return s;
}
```

### Paso 3: parsear cada segmento

```dart
Map<String, dynamic>? _parsearSegmento(String seg) {
  seg = _quitarSaludo(seg);    // elimina "hola", "por favor", "me ayudas a"...
  seg = _preprocesar(seg);     // "diez" → "10"
  final n = _norm(seg);        // minúsculas + quitar tildes

  // Detectar intención
  if (_contieneAlguna(n, ['registrar cliente', 'crear cliente', 'nuevo cliente']))
    return _parsearCrearCliente(seg);

  if (_contieneAlguna(n, ['compra', 'comprar', 'purchase']))
    return _parsearCompra(seg);

  if (_contieneAlguna(n, ['venta', 'vender', 'sale']))
    return _parsearVenta(seg);
  // ...
}
```

### Paso 4: extraer datos del texto

```dart
// _parsearCrearCliente extrae nombre y apellido del texto
// "registrar cliente Juan Perez" → payload: {nombre: "Juan", apellido: "Perez"}

Map<String, dynamic> _parsearCrearCliente(String seg) {
  // Busca las palabras después de "cliente" / "usuario" / "a "
  final nombre = _extraerPalabraluegoDe(seg, ['cliente', 'usuario', 'a ']);
  return _accion('cliente', 'crear', {
    'nombre': nombre.split(' ').first,
    'apellido': nombre.split(' ').skip(1).join(' '),
  });
}
```

### Paso 5: vincular cliente a venta automáticamente

```dart
// Si se detecta "crear cliente Juan" Y "registrar venta" en la misma frase,
// el parser vincula el nombre automáticamente:

void _vincularClienteAVenta(List<Map<String, dynamic>> acciones) {
  final accionCliente = acciones.firstWhere(
    (a) => a['tool'] == 'cliente' && a['action'] == 'crear',
    orElse: () => {},
  );
  final nombreCompleto = '${accionCliente['payload']['nombre']} ${...}'.trim();

  for (final a in acciones) {
    if (a['tool'] == 'venta' && a['action'] == 'registrar') {
      // Inyectar el clienteNombre si falta
      if ((a['payload']['clienteNombre'] ?? '').isEmpty) {
        a['payload']['clienteNombre'] = nombreCompleto;
      }
    }
  }
}
```

---

## 7. ToolActionExecutor — el registro de ejecutores (SOLID)

Este archivo es el **corazón de la arquitectura SOLID**. Antes tenía 500 líneas de
lógica inline. Ahora es un registro de 60 líneas.

```dart
// tool_action_executor.dart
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
    final act     = action['action'].toString().toLowerCase();
    final payload = Map<String, dynamic>.from(action['payload'] ?? {});

    final executor = _executors[tool]; // busca en el mapa
    if (executor == null) return ToolActionResult.error('Tool desconocido: "$tool"');

    try {
      final result = await executor.ejecutar(act, payload);
      return result.withSource(action);
    } catch (e) {
      return ToolActionResult.error(e.toString().replaceFirst('Exception: ', ''));
    }
  }
}
```

**¿Por qué el mapa?**
Si mañana agregas un dominio nuevo (por ejemplo `factura`), solo añades:
```dart
'factura': FacturaExecutor(FacturaService()),
```
No tocas ningún `switch`, no modificas ninguna lógica existente.
Eso es el **Principio Open/Closed**: abierto para extensión, cerrado para modificación.

---

## 8. Los Executors por dominio

Cada executor implementa `BaseToolExecutor` y solo conoce su dominio.

```dart
// base_executor.dart (Principio L — Liskov)
abstract class BaseToolExecutor {
  Future<ToolActionResult> ejecutar(String action, Map<String, dynamic> payload);
}
```

### Ejemplo: VentaExecutor

```dart
// venta_executor.dart
class VentaExecutor implements BaseToolExecutor {
  final VentasService _ventas;
  final IProductosService _productos;   // abstracción, no concreto
  final IClientesService _clientes;     // abstracción, no concreto

  // Principio D: las dependencias llegan por constructor
  const VentaExecutor(this._ventas, this._productos, this._clientes);

  @override
  Future<ToolActionResult> ejecutar(String action, Map<String, dynamic> payload) async {
    switch (action) {
      case 'registrar': return _registrar(payload);
      case 'listar':    return _listar();
      case 'cancelar':  return _cancelar(payload);
      case 'reporte':   return _reporte();
      default: return ToolActionResult.error('Acción de venta no reconocida: "$action"');
    }
  }

  Future<ToolActionResult> _registrar(Map<String, dynamic> p) async {
    // 1. Busca el producto por nombre (el usuario dice "arroz", no el UUID)
    final listaProd = await _productos.listar();
    final prod = ErpUtils.buscarProducto(p['producto'], listaProd);
    if (prod == null) {
      return ToolActionResult.error('Producto no encontrado.');
    }

    // 2. Resuelve el cliente por nombre → ID real en DynamoDB
    String? clienteId = p['clienteId'];
    if (clienteId == null) {
      final cli = await _resolverClientePorNombre(p['clienteNombre']);
      clienteId = cli?.id;
    }

    // 3. Llama al API con el ID real del producto y del cliente
    final venta = await _ventas.crear({
      'clienteId': clienteId,
      'productos': [{'productoId': prod.id, 'cantidad': p['cantidad']}],
    });

    return ToolActionResult.ok('✅ Venta registrada.', venta.toJson());
  }
}
```

**Puntos clave:**
- El usuario dice `"arroz"` — el executor busca el UUID real en DynamoDB
- El usuario dice `"Juan"` — el executor busca el UUID real del cliente
- El Lambda solo recibe UUIDs válidos, nunca nombres en texto libre

### Ejemplo: ErpUtils — helpers compartidos

```dart
// erp_utils.dart — usado por TODOS los executors
class ErpUtils {
  ErpUtils._(); // no instanciable

  // Normaliza tildes y mayúsculas para búsqueda robusta
  static String normalizar(dynamic v) {
    final s = v.toString().toLowerCase().trim();
    const acentos  = 'áéíóúàèìòùñ...';
    const normales = 'aeiouaeiouñ...';
    // reemplaza cada carácter acentuado
    return resultado;
  }

  // Busca un producto ignorando tildes y mayúsculas
  static Producto? buscarProducto(String nombre, List<Producto> lista) {
    final norm = normalizar(nombre);
    // 1. Coincidencia exacta normalizada
    for (final p in lista) {
      if (normalizar(p.nombre) == norm) return p;
    }
    // 2. Coincidencia parcial (el usuario escribió solo parte del nombre)
    for (final p in lista) {
      final n = normalizar(p.nombre);
      if (n.contains(norm) || norm.contains(n)) return p;
    }
    return null;
  }
}
```

---

## 9. Los Services HTTP — llamada real a AWS

Cada `XxxService` hace HTTP a AWS API Gateway. Los servicios implementan
interfaces abstractas (`IClientesService`, `IProductosService`) para seguir
el **Principio de Inversión de Dependencias**.

```dart
// clientes_service.dart
class ClientesService implements IClientesService {
  static const _timeout = Duration(seconds: 15);

  @override
  Future<Cliente> crear(Cliente cliente) async {
    final res = await http.post(
      Uri.parse(ApiConfig.clientes),  // https://wc4m2zupe2.execute-api.us-east-2.amazonaws.com/dev/clientes
      headers: ApiConfig.headers,     // {'Content-Type': 'application/json'}
      body: jsonEncode(cliente.toJson()),
    ).timeout(_timeout);

    if (res.statusCode == 201) {
      final data = jsonDecode(res.body);
      return Cliente.fromJson(data['cliente']); // deserializa la respuesta
    }
    // Si falla, el executor la atrapa y devuelve ToolActionResult.error(...)
    final err = jsonDecode(res.body);
    throw Exception(err['error']?['message'] ?? 'Error al crear cliente');
  }
}
```

**¿Qué es `ApiConfig`?**

```dart
// api_config.dart
class ApiConfig {
  static const _base = 'https://wc4m2zupe2.execute-api.us-east-2.amazonaws.com/dev';

  static const clientes = '$_base/clientes';
  static const productos = '$_base/productos';
  static const ventas    = '$_base/ventas';

  static String clienteById(String id) => '$_base/clientes/$id';

  static const headers = {'Content-Type': 'application/json'};
}
```

Centralizar las URLs evita tener strings mágicos repartidos por el código.

---

## 10. ToolActionResult — cómo viaja la respuesta

`ToolActionResult` es el sobre que transporta el resultado de cada operación.

```dart
// executors/tool_action_result.dart
class ToolActionResult {
  final bool exito;                      // ¿fue exitoso?
  final String mensaje;                  // texto para mostrar al usuario
  final Map<String, dynamic>? data;      // datos crudos (ej: el objeto creado)
  final Map<String, dynamic>? sourceAction; // qué acción lo originó

  // Constructores semánticos
  factory ToolActionResult.ok(String msg, [Map<String, dynamic>? data]) =>
      ToolActionResult(exito: true, mensaje: msg, data: data);

  factory ToolActionResult.error(String msg) =>
      ToolActionResult(exito: false, mensaje: msg);

  // Añade la acción de origen (para que la UI sepa qué herramienta se usó)
  ToolActionResult withSource(Map<String, dynamic> action) => ToolActionResult(
    exito: exito, mensaje: mensaje, data: data, sourceAction: action,
  );
}
```

**Flujo del resultado:**

```
VentaExecutor._registrar()
  → ToolActionResult.ok('✅ Venta registrada.', venta.toJson())
  → .withSource({'tool':'venta','action':'registrar',...})   ← añade origen
  → ToolActionExecutor.ejecutar()
  → IaService.ejecutarReAct()
  → IaChatScreen._enviar()
  → setState() → burbuja verde en la pantalla con el mensaje
```

---

## 11. Diagrama de flujo completo

```
Usuario escribe: "venta de arroz 5 unidades para Juan"
│
▼
IaChatScreen._enviar()
│
▼
IaService.ejecutarReAct("venta de arroz 5 unidades para Juan")
│
├─[modo LLM]─────────────────────────────────────────────────────
│   Historial: system_prompt + "venta de arroz 5 unidades para Juan"
│   │
│   ├── Iteración 1: LLM responde →
│   │     {"tool":"venta","action":"registrar",
│   │      "payload":{"producto":"arroz","cantidad":5,"clienteNombre":"Juan"}}
│   │   ↓
│   │   ToolActionExecutor.ejecutar()
│   │     → _executors["venta"] → VentaExecutor
│   │       → _productos.listar() → GET /productos → DynamoDB
│   │         → buscarProducto("arroz") → id="prod-uuid-111"
│   │       → _clientes.listar() → GET /clientes → DynamoDB
│   │         → buscarCliente("Juan") → id="cli-uuid-222"
│   │       → _ventas.crear({clienteId:"cli-uuid-222", productos:[{productoId:"prod-uuid-111",cantidad:5}]})
│   │         → POST /ventas → Lambda → DynamoDB
│   │         ← venta guardada: id="venta-uuid-333", total=75.00
│   │   ↓
│   │   Observation: "✅ Venta registrada." id=venta-uuid-333
│   │
│   └── Iteración 2: LLM responde →
│         {"tool":"finalizado","action":"ninguna","payload":{}}
│       → BREAK
│
├─[modo Parser]───────────────────────────────────────────────────
│   LocalNlpService.parsear()
│     → _dividirSegmentos → ["venta de arroz 5 unidades para Juan"]
│     → _parsearSegmento → _parsearVenta
│       → payload: {producto:"arroz", cantidad:5, clienteNombre:"Juan"}
│     → misma ruta desde ToolActionExecutor en adelante
│
▼
IaChatScreen recibe List<ToolActionResult>
  → muestra burbuja "✅ Venta de 'arroz' para 'Juan' — 5 uds. registrada."
```

---

## 12. Principios SOLID aplicados

| Principio | Cómo se aplica en el proyecto |
|-----------|-------------------------------|
| **S** — Single Responsibility | Cada executor maneja solo su dominio. `ErpUtils` solo normaliza y busca. `ToolActionResult` solo transporta resultados. |
| **O** — Open/Closed | `ToolActionExecutor` tiene un `Map`. Añadir un dominio nuevo = añadir una línea al mapa. Sin tocar nada más. |
| **L** — Liskov Substitution | Todos los executors implementan `BaseToolExecutor`. El orchestrator los usa sin saber cuál es cuál. |
| **I** — Interface Segregation | `IClientesService` e `IProductosService` son interfaces pequeñas y específicas, no una interfaz gigante con todos los métodos. |
| **D** — Dependency Inversion | Los executors reciben `IClientesService` / `IProductosService` (abstracciones) en el constructor, no `ClientesService` (concreto) directamente. |

### Antes (sin SOLID)

```dart
// ToolActionExecutor con 500 líneas: todo mezclado en un switch gigante
case 'venta':
  switch (action) {
    case 'registrar':
      // 80 líneas de lógica inline aquí mismo...
  }
```

### Después (con SOLID)

```dart
// ToolActionExecutor: 60 líneas, solo coordina
_executors['venta'].ejecutar(act, payload);

// VentaExecutor: solo sabe de ventas, recibe sus dependencias
class VentaExecutor implements BaseToolExecutor {
  VentaExecutor(this._ventas, this._productos, this._clientes);
}

// ClientesService: implementa la abstracción
class ClientesService implements IClientesService { ... }
```

**El resultado práctico:** si el día de mañana el backend de clientes cambia
de DynamoDB a PostgreSQL, solo cambias `ClientesService`. Ningún executor se entera.

---

*Generado el 2026-05-27 — ERP Serverless con AWS SAM + Flutter + NLP on-device*
