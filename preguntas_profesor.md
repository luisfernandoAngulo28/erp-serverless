# 🎓 Preguntas que Puede Hacer el Profesor — y Sus Respuestas

---

## 🧠 BLOQUE 1: El Modelo de Lenguaje Natural (NLP)

### ❓ "¿Qué es el procesamiento de lenguaje natural y cómo lo implementaste?"
**Respuesta:**
> El procesamiento de lenguaje natural (NLP) es la capacidad de un sistema de entender texto escrito por humanos. En mi app, implementé un **motor de reglas semánticas** en Dart que opera en 5 pasos:
> 1. **Quitar saludos**: elimina "hola", "por favor", "me ayudas a" del inicio
> 2. **Preprocesar números escritos**: convierte "diez" → "10", "cincuenta" → "50"
> 3. **Normalización**: minúsculas + elimina acentos (`á` → `a`)
> 4. **Segmentación**: divide el texto por "y" en sub-instrucciones
> 5. **Clasificación + Extracción**: detecta intención y extrae entidades con expresiones regulares

📍 `local_nlp_service.dart` → `parsear()` orquesta los 5 pasos · `_quitarSaludo()` · `_preprocesar()` · `_norm()` · `_dividirSegmentos()` · `_parsearSegmento()`

---

### ❓ "¿Qué es una expresión regular? Dame un ejemplo de tu código."
**Respuesta:**
> Una expresión regular es un patrón de texto que sirve para buscar o extraer información. En mi código:
>
> - **Extraer número tras keyword**: `precio\s+(\d+\.?\d*)` → en "precio 20", extrae `20`
> - **Extraer nombre de producto 1-3 palabras**: `.take(3)` después de la keyword
> - **Detectar conjunción**: `\s+y\s+` para dividir "crear cliente Juan y listar productos"
> - **Números escritos**: `\bdiez\b` → `10`, `\bcincuenta\b` → `50`

📍 `local_nlp_service.dart` → `_extraerNumeroTras()` · `_extraerProductoEntre()` · `_dividirSegmentos()` · `_preprocesar()`

---

### ❓ "¿Cómo tu app convierte 'crear producto arroz precio 20' en una acción real?"
**Respuesta (paso a paso):**
> 1. `_quitarSaludo()` — no hay saludo, queda igual
> 2. `_preprocesar()` — no hay números escritos, queda igual
> 3. `_norm()` → texto normalizado sin tildes, en minúsculas
> 4. `_parsearSegmento()` detecta keyword `"crear producto"` → llama `_parsearCrearProducto()`
> 5. `_extraerNumeroTras("precio")` → regex `precio\s+(\d+)` → extrae `20`
> 6. Filtra stopwords: {crear, producto, precio} → queda `"arroz"` como nombre
> 7. Retorna: `{tool:"producto", action:"crear", payload:{nombre:"arroz", precio:20}}`
> 8. `ToolActionExecutor.ejecutar()` busca `"producto"` en el mapa → `ProductoExecutor`
> 9. `ProductoExecutor._crear()` llama `_productos.crear(producto)` → `POST /productos` a AWS

📍 `local_nlp_service.dart` → `_parsearSegmento()` → `_parsearCrearProducto()`
📍 `tool_action_executor.dart` → `ejecutar()` (busca en `_executors` map)
📍 `executors/producto_executor.dart` → `ejecutar()` → `_crear()`
📍 `productos_service.dart` → `crear()`

---

### ❓ "¿Cómo manejas números escritos en letras?"
**Respuesta:**
> Tengo un método `_preprocesar()` en `local_nlp_service.dart` que convierte números en español e inglés antes del análisis:
> ```dart
> static String _preprocesar(String seg) {
>   const nums = {
>     r'\buno\b': '1',    r'\bone\b': '1',
>     r'\bdiez\b': '10',  r'\bten\b': '10',
>     r'\bveinticinco\b': '25',
>     r'\bcincuenta\b': '50', r'\bfifty\b': '50',
>     r'\bcien(to)?\b': '100',
>   };
>   var s = seg;
>   nums.forEach((pat, rep) {
>     s = s.replaceAll(RegExp(pat, caseSensitive: false), rep);
>   });
>   return s;
> }
> ```
> "compra diez unidades a cincuenta bolivianos" → "compra 10 unidades a 50 bolivianos"

📍 `local_nlp_service.dart` → `_preprocesar()` (se llama desde `_parsearSegmento()`)

---

### ❓ "¿Por qué tu modelo no necesita internet para procesar el lenguaje?"
**Respuesta:**
> Porque el motor NLP está implementado como código Dart puro dentro del APK. Las palabras clave son listas de `String` en el código y las expresiones regulares se ejecutan en el procesador del celular. La única llamada de red ocurre al final, cuando ya se tiene la acción estructurada, para escribir en DynamoDB.

📍 `local_nlp_service.dart` → `parsear()` (cero HTTP, cero dependencias externas)
📍 `clientes_service.dart` / `ventas_service.dart` → `crear()` (única red, después del parser)

---

### ❓ "¿Qué pasa si el usuario escribe algo que el sistema no entiende?"
**Respuesta:**
> `_parsearSegmento()` retorna `null` cuando ninguna palabra clave coincide. Si el usuario escribe "ayuda" o "help", el sistema retorna la lista completa de comandos. Si no hay ninguna coincidencia en toda la frase, la app muestra el mensaje de error con ejemplos útiles.

📍 `local_nlp_service.dart` → `_parsearSegmento()` (retorna `null` → error al usuario)
📍 `executors/sistema_executor.dart` → `ejecutar()` → `case 'ayuda'` (lista de comandos)

---

### ❓ "¿Cómo manejas instrucciones en dos idiomas?"
**Respuesta:**
> Cada intención tiene palabras clave en **español e inglés**:
> ```dart
> _contieneAlguna(n, [
>   'registrar cliente', 'crear cliente',   // español
>   'register client', 'create customer',   // inglés
> ])
> ```
> El texto se normaliza primero (sin acentos, minúsculas), así "Créar" y "crear" se tratan igual.

📍 `local_nlp_service.dart` → `_contieneAlguna()` (helper) · `_norm()` (normalización)
📍 `utils/erp_utils.dart` → `ErpUtils.normalizar()` (mismo algoritmo, para executors)

---

### ❓ "¿El NLP puede manejar productos con nombre de más de una palabra?"
**Respuesta:**
> Sí. El método `_extraerProductoEntre` usa `.take(3)` para capturar hasta 3 palabras:
> ```dart
> // Antes era .take(2), ahora .take(3) para "aceite de oliva", "arroz integral"
> final palabras = palabrasEntre.take(3).join(' ');
> ```
> "compra aceite de oliva 10 unidades" extrae correctamente `"aceite de oliva"`.

📍 `local_nlp_service.dart` → `_extraerProductoEntre()` (`.take(3)`)

---

### ❓ "¿Cómo vincula automáticamente un cliente nuevo a una venta en el mismo mensaje?"
**Respuesta:**
> El parser tiene un paso de post-procesamiento `_vincularClienteAVenta()` que corre después de parsear todos los segmentos:
> ```dart
> void _vincularClienteAVenta(List<Map<String, dynamic>> acciones) {
>   // Busca si hay "cliente.crear" en las acciones
>   final accionCliente = acciones.firstWhere(
>     (a) => a['tool'] == 'cliente' && a['action'] == 'crear'
>   );
>   final nombreCompleto = '${accionCliente['payload']['nombre']} ${apellido}'.trim();
>
>   // Inyecta el nombre en todas las ventas que no tengan cliente
>   for (final a in acciones) {
>     if (a['tool'] == 'venta' && (a['payload']['clienteNombre'] ?? '').isEmpty) {
>       a['payload']['clienteNombre'] = nombreCompleto;
>     }
>   }
> }
> ```
> "registrar cliente Ana Lima y venta de arroz 5 unidades" → crea el cliente y vende a Ana Lima en un solo mensaje.

📍 `local_nlp_service.dart` → `parsear()` → `_vincularClienteAVenta()` (último paso)

---

## ☁️ BLOQUE 2: Arquitectura Serverless en AWS

### ❓ "¿Qué es serverless y por qué lo usaste?"
**Respuesta:**
> Serverless significa que **no administro servidores**. Uso AWS Lambda: funciones que solo se ejecutan cuando alguien las llama y cobran por milisegundo de ejecución.
> - **Escala automático**: si hay 1 o 1000 usuarios, AWS lo maneja solo
> - **Sin administración**: no configuro SO, parches, memoria
> - **Económico**: pago solo por uso real, no por tiempo idle

📍 `config/api_config.dart` → `ApiConfig._base` (URL del API Gateway de AWS)

---

### ❓ "Explícame el flujo cuando el celular registra una venta."
**Respuesta:**
> 1. El usuario escribe: *"Venta de arroz 10 unidades para Juan Perez"*
> 2. NLP identifica: `tool=venta, action=registrar, producto=arroz, cantidad=10, cliente=Juan Perez`
> 3. `VentaExecutor._registrar()` llama `_productos.listar()` → busca UUID de "arroz"
> 4. `VentaExecutor._resolverClientePorNombre("Juan Perez")` → busca UUID del cliente
> 5. `VentasService.crear({clienteId, productos:[{productoId, cantidad}]})` → `POST /ventas`
> 6. **API Gateway** → **Lambda ventas.py** valida stock, descuenta inventario, aplica IVA 16%
> 7. DynamoDB confirma → ✅ en el chat

📍 `local_nlp_service.dart` → `_parsearVenta()`
📍 `tool_action_executor.dart` → `ejecutar()`
📍 `executors/venta_executor.dart` → `_registrar()` · `_resolverClientePorNombre()`
📍 `ventas_service.dart` → `crear()`
📍 `utils/erp_utils.dart` → `ErpUtils.buscarProducto()` (nombre → UUID)

---

### ❓ "¿Qué es API Gateway y para qué sirve en tu proyecto?"
**Respuesta:**
> API Gateway es el **punto de entrada único** a mis funciones Lambda:
> - Recibe todas las peticiones HTTP (GET, POST, PUT, DELETE)
> - Valida los headers de autenticación (`x-api-role`, `x-tenant-id`)
> - Enruta cada URL a la Lambda correcta (ej: `/ventas` → `ventas.py`)
> - Maneja CORS para que el celular se comunique con AWS

📍 `config/api_config.dart` → `ApiConfig.headers` (headers que van en cada petición) · `ApiConfig.clientes` / `.productos` / `.ventas` (URLs de los endpoints)

---

### ❓ "¿Qué es DynamoDB? ¿Por qué no usaste una base de datos SQL?"
**Respuesta:**
> DynamoDB es una base de datos **NoSQL key-value** de AWS serverless nativa. No requiere un servidor de BD siempre encendido (como MySQL/Postgres), escala automáticamente y Lambda la accede directamente sin configurar conexiones.

📍 `ventas_service.dart` → `crear()` / `listar()` (HTTP que termina en DynamoDB vía Lambda)
📍 `models/venta.dart` → `fromJson()` / `toJson()` (mapeo del documento DynamoDB)

---

### ❓ "¿Cómo está estructurada tu tabla de ventas en DynamoDB?"
**Respuesta:**
> ```json
> {
>   "id": "uuid — Partition Key",
>   "tenantId": "default",
>   "clienteId": "uuid del cliente",
>   "numeroFactura": "FAC-20260513-A1B2C3",
>   "fecha": "2026-05-13T22:00:00",
>   "estado": "completada",
>   "subtotal": 200,  "iva": 32,  "total": 232,
>   "productos": [{"productoId":"...", "cantidad":10, "precioUnitario":20}]
> }
> ```

📍 `models/venta.dart` → `fromJson()` (refleja exactamente esta estructura)
📍 `ventas_service.dart` → `listar()` → `Venta.fromJson(e)` (deserializa cada documento)

---

## 🔐 BLOQUE 3: Seguridad y Multi-tenant

### ❓ "¿Qué es multi-tenant y cómo lo implementaste?"
**Respuesta:**
> Multi-tenant = el mismo sistema sirve a múltiples empresas sin que vean los datos entre sí. Cada petición HTTP incluye `x-tenant-id` en el header. Cada documento DynamoDB tiene `tenantId` y cada Lambda filtra solo los del tenant correcto.

📍 `config/api_config.dart` → `headers` (`'x-tenant-id': 'default'`)
📍 `clientes_service.dart` / `ventas_service.dart` → cualquier método `http.get/post` (todos usan `ApiConfig.headers`)

---

### ❓ "¿Cómo protegiste tus endpoints?"
**Respuesta:**
> Dos headers custom en cada petición:
> - `x-api-role`: define el rol (admin, vendedor, bodeguero)
> - `x-tenant-id`: identifica la empresa
>
> Cada Lambda llama a `check_role_access()` antes de ejecutar. Solo `admin` puede ver reportes. Si el rol no tiene permiso → `403 Forbidden`.

📍 `config/api_config.dart` → `ApiConfig.headers` (define `x-api-role` y `x-tenant-id`)

---

## 💻 BLOQUE 4: Flutter y la App Móvil

### ❓ "¿Por qué elegiste Flutter para la app móvil?"
**Respuesta:**
> Flutter compila a código nativo Android/iOS desde un solo código base en Dart. Para este proyecto: el NLP y el transporte HTTP son el mismo lenguaje, el modelo GGUF corre en C++ nativo vía FFI, y `SharedPreferences` guarda el historial del chat localmente.

📍 `pubspec.yaml` → `dependencies:` (http, shared_preferences, flutter_animate, intl, google_fonts)

---

### ❓ "¿Cómo funciona la comunicación entre la app y AWS?"
**Respuesta:**
> ```dart
> // clientes_service.dart → crear()
> Future<Cliente> crear(Cliente cliente) async {
>   final res = await http.post(
>     Uri.parse(ApiConfig.clientes),  // URL del API Gateway
>     headers: ApiConfig.headers,     // x-api-role + x-tenant-id
>     body: jsonEncode(cliente.toJson()),
>   ).timeout(Duration(seconds: 15));
>   if (res.statusCode == 201) return Cliente.fromJson(jsonDecode(res.body)['cliente']);
>   throw Exception('Error al crear cliente');
> }
> ```

📍 `clientes_service.dart` → `crear()` · `listar()` · `actualizar()` · `eliminar()`
📍 `productos_service.dart` → `crear()` · `listar()` · `actualizar()` · `eliminar()`
📍 `ventas_service.dart` → `crear()` · `listar()` · `cancelar()`
📍 `config/api_config.dart` → `ApiConfig.clientes` / `.productos` / `.ventas` / `.headers`

---

### ❓ "¿Qué pasa si no hay internet en el celular?"
**Respuesta:**
> El NLP sigue funcionando (100% local). Las llamadas HTTP de los Services lanzan una excepción de red que `ToolActionExecutor.ejecutar()` captura en el bloque `catch` y convierte en `ToolActionResult.error(mensaje)`. La UI muestra el mensaje en rojo sin colgarse.

📍 `tool_action_executor.dart` → `ejecutar()` → bloque `try/catch` (captura errores HTTP)
📍 `executors/tool_action_result.dart` → `ToolActionResult.error()` (transporta el error)

---

### ❓ "¿Cómo persiste el historial del chat entre sesiones?"
**Respuesta:**
> Guardo los últimos 60 mensajes en JSON con `SharedPreferences`:
> ```dart
> // ia_chat_screen.dart → _guardarHistorial()
> Future<void> _guardarHistorial() async {
>   final prefs = await SharedPreferences.getInstance();
>   final ultimos = _messages.where((m) => !m.isLoading).toList();
>   final recientes = ultimos.length > 60
>       ? ultimos.sublist(ultimos.length - 60) : ultimos;
>   await prefs.setString('ia_chat_history',
>       jsonEncode(recientes.map((m) => m.toJson()).toList()));
> }
> ```
> Al abrir el chat, `_cargarHistorial()` recupera y muestra los mensajes.

📍 `screens/ia/ia_chat_screen.dart` → `_guardarHistorial()` · `_cargarHistorial()` · `_limpiar()`
📍 `models/ia_message.dart` → `toJson()` · `fromJson()` (serialización del mensaje)

---

## 🤖 BLOQUE 5: El Modelo de IA

### ❓ "¿Cuál es la diferencia entre tu NLP de reglas y un modelo de IA como Qwen?"
**Respuesta:**
> | Característica | NLP de Reglas | Modelo IA (Qwen2.5-3B) |
> |---|---|---|
> | Velocidad | Instantánea | 10-20 segundos |
> | Sin internet | ✅ Siempre | ✅ On-device |
> | Variaciones inesperadas | ❌ Solo las programadas | ✅ Entiende lenguaje libre |
> | Predecible | ✅ 100% determinístico | ⚠️ Puede variar |
> | Tamaño APK | ~50KB (código Dart) | ~1.93GB (GGUF) |

📍 `services/local_nlp_service.dart` → `parsear()` (NLP de reglas)
📍 `services/on_device_llm_service.dart` → `generar()` (LLM Qwen en el teléfono)
📍 `services/ia_service.dart` → `ejecutarReAct()` (orquesta ambos modos)

---

### ❓ "¿Qué es un archivo GGUF?"
**Respuesta:**
> GGUF es el formato de `llama.cpp` para modelos comprimidos. `Qwen2.5-3B-Instruct-Q4_K_M.gguf` pesa ~1.93GB usando cuantización Q4 (4 bits por parámetro en vez de 32 bits), reduciendo el tamaño ~8x sin perder mucha precisión.

📍 `services/on_device_llm_service.dart` → `_modelFileName` (nombre del archivo) · `inicializar()` (lo carga con llama_cpp_dart)

---

### ❓ "¿Qué es Ollama?"
**Respuesta:**
> Ollama corre modelos de IA localmente con una API REST. Lo instalé en mi PC y expone el modelo en `localhost:11434`. La app Flutter llama a esa API igual que llama a AWS, pero el procesamiento ocurre en la PC.

📍 `services/ia_service.dart` → `_llamarOllama()` · `modoActivo = IaMode.ollama`
📍 `config/api_config.dart` → `ApiConfig.iaGenerate` (URL del servidor Ollama)

---

### ❓ "¿Qué es el patrón ReAct?"
**Respuesta:**
> ReAct = **Reason + Act**. El LLM razona paso a paso:
> 1. **Thought**: lee el historial + spec OpenAPI y decide qué herramienta usar
> 2. **Action**: el código ejecuta esa herramienta (HTTP real al ERP)
> 3. **Observation**: el resultado entra al historial para el siguiente turno
>
> Cuando termina responde `{"tool":"finalizado"}` y el bucle para. El LLM nunca hardcodea la lógica — lee la spec y decide solo.

📍 `services/ia_service.dart` → `ejecutarReAct()` (bucle `for i < 8`) · `_systemPromptReAct` (spec OpenAPI que lee el LLM)
📍 `tool_action_executor.dart` → `ejecutar()` (ACTION del ciclo)

---

## 🏗️ BLOQUE 6: Diseño y Arquitectura

### ❓ "¿Por qué la función de ventas no recibe el precio en el body?"
**Respuesta:**
> Por seguridad: si el cliente enviara el precio, podría poner `precio: 0`. El Lambda `ventas.py` lee el precio directamente de DynamoDB del registro del producto, que solo un admin puede modificar.

📍 `executors/venta_executor.dart` → `_registrar()` (solo envía `productoId` y `cantidad`, nunca precio)
📍 `ventas_service.dart` → `crear()` (payload sin precio — Lambda lo lee de DynamoDB)

---

### ❓ "¿Qué es el IVA que aplica tu Lambda automáticamente?"
**Respuesta:**
> ```python
> # ventas.py (Lambda AWS)
> iva = subtotal * Decimal('0.16')   # 16%
> total = subtotal + iva
> ```
> El celular no calcula nada — la lógica de negocio vive en el servidor.

📍 `ventas_service.dart` → `crear()` (envía la petición) · `Venta.fromJson()` (recibe `total` ya calculado por Lambda)

---

### ❓ "¿Qué pasaría si dos usuarios hacen una venta del mismo producto al mismo tiempo?"
**Respuesta:**
> Race condition (condición de carrera). En mi implementación actual no hay transacciones atómicas. La mejora sería `DynamoDB Transactions` o `ConditionalUpdate` con `stock > cantidad_vendida`. Para el proyecto académico de un solo usuario no es un problema práctico.

📍 `executors/venta_executor.dart` → `_registrar()` (donde ocurriría el conflicto si hubiera concurrencia)

---

## ⚙️ BLOQUE 7: Principios SOLID

### ❓ "¿Aplicaste principios de diseño en tu código?"
**Respuesta:**
> Sí, apliqué los 5 principios SOLID:
>
> | Principio | Aplicación | Archivo |
> |-----------|------------|---------|
> | **S** Single Responsibility | Cada executor maneja solo su dominio | `executors/venta_executor.dart`, `executors/cliente_executor.dart`, etc. |
> | **O** Open/Closed | Registro `Map` — agregar dominio = 1 línea | `tool_action_executor.dart` → constructor |
> | **L** Liskov | Todos los executors son `BaseToolExecutor` | `executors/base_executor.dart` |
> | **I** Interface Segregation | Interfaces pequeñas por dominio | `interfaces/i_clientes_service.dart`, `interfaces/i_productos_service.dart` |
> | **D** Dependency Inversion | Executors reciben abstracciones por constructor | `executors/venta_executor.dart` → `IClientesService` |

---

### ❓ "¿Por qué usaste interfaces abstractas para los servicios?"
**Respuesta:**
> Para que los executors no dependan de la implementación HTTP concreta. Si el backend cambia de DynamoDB a PostgreSQL, solo cambias `ClientesService`. Ningún executor se entera:
> ```dart
> // venta_executor.dart
> class VentaExecutor implements BaseToolExecutor {
>   final IClientesService _clientes;   // ← abstracción
>   final IProductosService _productos; // ← abstracción
> }
>
> // clientes_service.dart
> class ClientesService implements IClientesService { ... }
> ```

📍 `services/interfaces/i_clientes_service.dart` → define el contrato
📍 `services/interfaces/i_productos_service.dart` → define el contrato
📍 `services/clientes_service.dart` → `implements IClientesService` · `@override` en los 5 métodos
📍 `services/productos_service.dart` → `implements IProductosService` · `@override` en los 5 métodos
📍 `executors/venta_executor.dart` → constructor recibe `IClientesService`, `IProductosService`

---

### ❓ "¿Cómo funciona el patrón registro (registry) que usaste?"
**Respuesta:**
> `ToolActionExecutor` mantiene un `Map<String, BaseToolExecutor>`. Cuando llega `{tool:"venta"}`, busca `"venta"` en el mapa y delega — sin switch:
> ```dart
> // tool_action_executor.dart — constructor
> _executors = {
>   'sistema':    const SistemaExecutor(),
>   'cliente':    ClienteExecutor(clientes),
>   'producto':   ProductoExecutor(productos),
>   'inventario': InventarioExecutor(InventarioService(), productos),
>   'compra':     CompraExecutor(ComprasService(), productos),
>   'venta':      VentaExecutor(VentasService(), productos, clientes),
> };
>
> // tool_action_executor.dart → ejecutar()
> final executor = _executors[tool]; // O(1)
> return await executor!.ejecutar(act, payload);
> ```

📍 `tool_action_executor.dart` → `ToolActionExecutor()` constructor (registro) · `ejecutar()` (despacho)
📍 `executors/base_executor.dart` → `BaseToolExecutor` (contrato que todos implementan)
📍 `executors/tool_action_result.dart` → `ToolActionResult` (sobre que transporta la respuesta)
📍 `utils/erp_utils.dart` → `ErpUtils.buscarProducto()` · `ErpUtils.normalizar()` · `ErpUtils.toInt()` (compartidos por todos los executors)

---

## 📝 Frase para cerrar con el profesor

> *"Mi sistema implementa el patrón NLP → Intent Classification → Entity Extraction → Action Execution, respetando los principios SOLID. El motor de reglas semánticas en `local_nlp_service.dart` vive 100% en el APK y convierte lenguaje natural en estructuras JSON. El registro de executors en `tool_action_executor.dart` despacha cada acción al executor correcto, que resuelve nombres a UUIDs y llama al service HTTP correspondiente. Los services implementan interfaces abstractas y hacen peticiones HTTPS al API Gateway de AWS, que enruta a funciones Lambda que escriben en DynamoDB. Es una arquitectura de tres capas — UI móvil, procesamiento local con SOLID, y backend serverless en la nube — donde ninguna capa conoce los detalles internos de la otra."*
