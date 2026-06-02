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
> 5. **Clasificación + Extracción**: detecta intención (crear, listar, registrar) y extrae entidades (nombre, precio, cantidad) con expresiones regulares

---

### ❓ "¿Qué es una expresión regular? Dame un ejemplo de tu código."
**Respuesta:**
> Una expresión regular es un patrón de texto que sirve para buscar o extraer información. En mi código:
>
> - **Extraer número tras keyword**: `precio\s+(\d+\.?\d*)` → en "precio 20", extrae `20`
> - **Extraer nombre de producto 1-3 palabras**: `.take(3)` después de la keyword
> - **Detectar conjunción**: `\s+y\s+` para dividir "crear cliente Juan y listar productos"
> - **Números escritos**: `\bdiez\b` → `10`, `\bcincuenta\b` → `50`

---

### ❓ "¿Cómo tu app convierte 'crear producto arroz precio 20' en una acción real?"
**Respuesta (paso a paso):**
> 1. `_quitarSaludo()` — no hay saludo, el texto queda igual
> 2. `_preprocesar()` — no hay números escritos, queda igual
> 3. `_norm("crear producto arroz precio 20")` → `"crear producto arroz precio 20"`
> 4. `_parsearSegmento()` detecta keyword `"crear producto"` → llama `_parsearCrearProducto()`
> 5. `_extraerNumeroTras("precio", ...)` → regex `precio\s+(\d+)` → extrae `20`
> 6. Filtra stopwords: {crear, producto, precio} → queda `"arroz"` como nombre
> 7. Retorna: `{tool:"producto", action:"crear", payload:{nombre:"arroz", precio:20}}`
> 8. `ToolActionExecutor` busca el executor de `"producto"` en el mapa y llama `ProductoExecutor.ejecutar("crear", payload)`
> 9. `ProductoExecutor` llama `_productos.crear(producto)` → `POST /productos` a AWS

---

### ❓ "¿Cómo manejas números escritos en letras?"
**Respuesta:**
> Tengo un método `_preprocesar()` en `LocalNlpService` que convierte números en español e inglés antes del análisis:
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
> Así "compra diez unidades a cincuenta bolivianos" → "compra 10 unidades a 50 bolivianos".

---

### ❓ "¿Por qué tu modelo no necesita internet para procesar el lenguaje?"
**Respuesta:**
> Porque el motor NLP está implementado como código Dart puro. No llama a ningún servidor externo. Todo el procesamiento ocurre dentro del APK: las palabras clave están como listas de strings en el código, y las expresiones regulares se ejecutan en el procesador del celular. La única llamada de red que se hace es al final, cuando ya se tiene la acción estructurada, para escribir en DynamoDB.

---

### ❓ "¿Qué pasa si el usuario escribe algo que el sistema no entiende?"
**Respuesta:**
> El método `_parsearSegmento()` retorna `null` cuando ninguna palabra clave coincide. Entonces la app muestra: *"No reconocí una instrucción ERP válida. Prueba: 'registrar cliente Juan', 'listar productos'..."*. Si el usuario escribe "ayuda" o "help", el sistema devuelve la lista de todos los comandos disponibles. No falla silenciosamente.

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

---

### ❓ "¿El NLP puede manejar productos con nombre de más de una palabra?"
**Respuesta:**
> Sí. El método `_extraerProductoEntre` usa `.take(3)` para capturar hasta 3 palabras como nombre de producto:
> ```dart
> // Antes era .take(2), ahora .take(3) para "aceite de oliva", "arroz integral"
> final palabras = palabrasEntre.take(3).join(' ');
> ```
> Así "compra aceite de oliva 10 unidades" extrae correctamente `"aceite de oliva"`.

---

### ❓ "¿Cómo vincula automáticamente un cliente nuevo a una venta en el mismo mensaje?"
**Respuesta:**
> El parser tiene un paso de post-procesamiento `_vincularClienteAVenta()`:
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
> Así "registrar cliente Ana Lima y venta de arroz 5 unidades" crea el cliente y vende a Ana Lima en un solo mensaje.

---

## ☁️ BLOQUE 2: Arquitectura Serverless en AWS

### ❓ "¿Qué es serverless y por qué lo usaste?"
**Respuesta:**
> Serverless significa que **no administro servidores**. En vez de tener una máquina corriendo 24/7, uso AWS Lambda: funciones que solo se ejecutan cuando alguien las llama y **cobran por milisegundo de ejecución**. Ventajas:
> - **Escala automático**: si hay 1 o 1000 usuarios simultáneos, AWS lo maneja solo
> - **Sin administración**: no configuro SO, parches, memoria
> - **Económico**: pago solo por uso real, no por tiempo idle

---

### ❓ "Explícame el flujo cuando el celular registra una venta."
**Respuesta:**
> 1. El usuario escribe: *"Venta de arroz 10 unidades para Juan Perez"*
> 2. El NLP local identifica: `tool=venta, action=registrar, producto=arroz, cantidad=10, cliente=Juan Perez`
> 3. `VentaExecutor` busca el ID real de "arroz" → `GET /productos` → DynamoDB
> 4. `VentaExecutor` busca el ID real de "Juan Perez" → `GET /clientes` → DynamoDB
> 5. Hace `POST /ventas` con `{clienteId: "uuid", productos:[{productoId: "uuid", cantidad: 10}]}`
> 6. **API Gateway** recibe la petición y la enruta a **Lambda ventas.py**
> 7. ventas.py valida el stock, descuenta del inventario, aplica IVA 16%, guarda la venta
> 8. DynamoDB confirma → el celular muestra ✅

---

### ❓ "¿Qué es API Gateway y para qué sirve en tu proyecto?"
**Respuesta:**
> API Gateway es el **punto de entrada único** a mis funciones Lambda. Actúa como un "guardia de seguridad" que:
> - Recibe todas las peticiones HTTP (GET, POST, PUT, DELETE)
> - **Valida los headers** de autenticación (`x-api-role`, `x-tenant-id`)
> - Enruta cada URL a la Lambda correcta (ej: `/ventas` → `ventas.py`)
> - Maneja CORS para que el celular pueda comunicarse con AWS

---

### ❓ "¿Qué es DynamoDB? ¿Por qué no usaste una base de datos SQL?"
**Respuesta:**
> DynamoDB es una base de datos **NoSQL key-value** de AWS. La elegí porque:
> - **Serverless nativa**: escala automáticamente igual que Lambda
> - **Sin esquema fijo**: puedo agregar campos sin alterar toda la estructura
> - **Alta velocidad**: lecturas/escrituras en milisegundos
> - **Integración AWS**: Lambda la accede directamente sin configurar conexiones
>
> SQL requeriría un servidor de base de datos siempre encendido, lo cual contradice el modelo serverless.

---

### ❓ "¿Cómo está estructurada tu tabla de ventas en DynamoDB?"
**Respuesta:**
> Cada venta tiene estos campos:
> ```json
> {
>   "id": "uuid generado automáticamente",
>   "tenantId": "default",
>   "clienteId": "uuid del cliente",
>   "numeroFactura": "FAC-20260513-A1B2C3",
>   "fecha": "2026-05-13T22:00:00",
>   "estado": "completada",
>   "subtotal": 200,
>   "iva": 32,
>   "total": 232,
>   "productos": [{"productoId": "...", "cantidad": 10, "precioUnitario": 20}]
> }
> ```

---

## 🔐 BLOQUE 3: Seguridad y Multi-tenant

### ❓ "¿Qué es multi-tenant y cómo lo implementaste?"
**Respuesta:**
> Multi-tenant significa que el mismo sistema puede servir a **múltiples empresas** sin que vean los datos de las otras. Lo implemento con el header `x-tenant-id` en cada petición. Cada registro en DynamoDB tiene un campo `tenantId`, y cada Lambda filtra los resultados para devolver solo los del tenant correcto.

---

### ❓ "¿Cómo protegiste tus endpoints?"
**Respuesta:**
> Uso dos headers de seguridad custom:
> - `x-api-role`: define el rol (admin, vendedor, bodeguero)
> - `x-tenant-id`: identifica la empresa
>
> Cada Lambda llama a `check_role_access()` antes de ejecutar. Por ejemplo, solo `admin` puede ver reportes de ventas. Si el rol no tiene permiso → responde `403 Forbidden`.

---

## 💻 BLOQUE 4: Flutter y la App Móvil

### ❓ "¿Por qué elegiste Flutter para la app móvil?"
**Respuesta:**
> Flutter permite crear apps para Android e iOS con **un solo código base** en Dart. Para este proyecto era ideal porque:
> - Compila a código nativo (rápido)
> - El NLP en Dart corre directamente dentro del APK sin dependencias externas
> - `http` package para llamar al API Gateway
> - El código del NLP y el HTTP son del mismo lenguaje

---

### ❓ "¿Cómo funciona la comunicación entre la app y AWS?"
**Respuesta:**
> Uso el paquete `http` de Dart para hacer peticiones HTTPS. Cada servicio tiene su archivo:
> ```dart
> // clientes_service.dart
> Future<Cliente> crear(Cliente cliente) async {
>   final res = await http.post(
>     Uri.parse(ApiConfig.clientes), // https://...amazonaws.com/dev/clientes
>     headers: ApiConfig.headers,    // x-api-role + x-tenant-id
>     body: jsonEncode(cliente.toJson()),
>   ).timeout(Duration(seconds: 15));
>   if (res.statusCode == 201) return Cliente.fromJson(jsonDecode(res.body)['cliente']);
>   throw Exception('Error al crear cliente');
> }
> ```

---

### ❓ "¿Qué pasa si no hay internet en el celular?"
**Respuesta:**
> El NLP sigue funcionando porque corre localmente. Pero las acciones ERP (crear, listar) fallarán con un error de conexión que el `ToolActionExecutor` captura y convierte en `ToolActionResult.error(...)`. La UI muestra el mensaje de error en rojo sin colgarse.

---

### ❓ "¿Cómo persiste el historial del chat entre sesiones?"
**Respuesta:**
> Uso `SharedPreferences` para guardar los últimos 60 mensajes en JSON:
> ```dart
> Future<void> _guardarHistorial() async {
>   final prefs = await SharedPreferences.getInstance();
>   final ultimos = _messages.where((m) => !m.isLoading).toList();
>   // Solo los últimos 60 para no crecer indefinidamente
>   final recientes = ultimos.length > 60
>       ? ultimos.sublist(ultimos.length - 60)
>       : ultimos;
>   await prefs.setString('ia_chat_history',
>       jsonEncode(recientes.map((m) => m.toJson()).toList()));
> }
> ```
> Al abrir el chat, `_cargarHistorial()` recupera los mensajes y los muestra inmediatamente.

---

## 🤖 BLOQUE 5: El Modelo de IA

### ❓ "¿Cuál es la diferencia entre tu NLP de reglas y un modelo de IA como Qwen?"
**Respuesta:**
> | Característica | NLP de Reglas (LocalNlpService) | Modelo IA (Qwen2.5-3B) |
> |---|---|---|
> | Velocidad | Instantánea | 10-20 segundos |
> | Sin internet | ✅ Siempre | ✅ On-device |
> | Variaciones inesperadas | ❌ Solo las programadas | ✅ Entiende lenguaje libre |
> | Predecible | ✅ 100% determinístico | ⚠️ Puede variar |
> | Tamaño en APK | ~50KB (código Dart) | ~1.93GB (archivo GGUF) |
>
> El NLP de reglas es el motor por defecto. Qwen es el modo avanzado para frases más complejas.

---

### ❓ "¿Qué es un archivo GGUF?"
**Respuesta:**
> GGUF es el formato de archivo que usa `llama.cpp` para guardar modelos de lenguaje comprimidos. Mi modelo `Qwen2.5-3B-Instruct-Q4_K_M.gguf` pesa ~1.93GB porque usa cuantización Q4 (4 bits por parámetro en vez de 32 bits), reduciendo el tamaño ~8x sin perder mucha precisión.

---

### ❓ "¿Qué es Ollama?"
**Respuesta:**
> Ollama es un programa que permite **correr modelos de IA localmente** con una API REST compatible. Lo instalé en mi PC y expone el modelo en `localhost:11434`. La app Flutter puede llamar a esa API igual que llama a AWS, pero el procesamiento ocurre en la PC, no en la nube.

---

### ❓ "¿Qué es el patrón ReAct?"
**Respuesta:**
> ReAct = **Reason + Act**. Es un patrón donde el LLM razona paso a paso:
> 1. **Thought**: el LLM lee el historial y decide qué herramienta usar
> 2. **Action**: el código ejecuta esa herramienta (HTTP real al ERP)
> 3. **Observation**: el resultado se inyecta de vuelta al historial
> 4. El LLM lee el resultado y decide el siguiente paso
>
> Cuando terminó todo responde `{"tool":"finalizado"}` y el bucle para.
> El LLM **nunca hardcodea** la lógica — lee la spec OpenAPI y decide solo.

---

## 🏗️ BLOQUE 6: Diseño y Arquitectura

### ❓ "¿Por qué la función de ventas no recibe el precio en el body?"
**Respuesta:**
> Por seguridad e integridad de datos. Si el cliente pudiera enviar el precio, podría poner `precio: 0` y robar productos. El Lambda `ventas.py` lee el precio directamente de DynamoDB (del registro del producto), que solo puede modificar un admin.

---

### ❓ "¿Qué es el IVA que aplica tu Lambda automáticamente?"
**Respuesta:**
> El Lambda `ventas.py` calcula:
> ```python
> iva = subtotal * Decimal('0.16')   # 16%
> total = subtotal + iva
> ```
> El celular no calcula nada — la lógica de negocio vive en el servidor, no en el cliente.

---

### ❓ "¿Qué pasaría si dos usuarios hacen una venta del mismo producto al mismo tiempo?"
**Respuesta:**
> Es una condición de carrera (race condition). En mi implementación actual, DynamoDB no usa transacciones atómicas para el stock. Una mejora sería usar `DynamoDB Transactions` o `ConditionalUpdate` con `stock > cantidad_vendida`. Para el proyecto académico de un solo usuario no es un problema práctico.

---

## ⚙️ BLOQUE 7: Principios SOLID

### ❓ "¿Aplicaste principios de diseño en tu código?"
**Respuesta:**
> Sí, apliqué los 5 principios SOLID:
>
> | Principio | Aplicación concreta |
> |-----------|---------------------|
> | **S** — Single Responsibility | Cada executor maneja solo su dominio: `VentaExecutor` solo sabe de ventas, `ClienteExecutor` solo de clientes |
> | **O** — Open/Closed | `ToolActionExecutor` tiene un `Map<String, BaseToolExecutor>`. Agregar un dominio nuevo = una línea al mapa, sin tocar nada más |
> | **L** — Liskov | Todos los executors implementan `BaseToolExecutor`. El orchestrator los usa sin distinguir cuál es cuál |
> | **I** — Interface Segregation | `IClientesService` e `IProductosService` son interfaces pequeñas y específicas |
> | **D** — Dependency Inversion | Los executors reciben abstracciones (`IClientesService`) por constructor, no el concreto (`ClientesService`) |

---

### ❓ "¿Por qué usaste interfaces abstractas para los servicios?"
**Respuesta:**
> Para que los executors no dependan de la implementación concreta HTTP. Si el día de mañana el backend de clientes cambia de DynamoDB a PostgreSQL, solo cambias `ClientesService`. Ningún executor se entera porque todos usan `IClientesService`:
> ```dart
> // Los executors dependen de la abstracción, no del concreto
> class VentaExecutor implements BaseToolExecutor {
>   final IClientesService _clientes;   // ← interfaz abstracta
>   final IProductosService _productos; // ← interfaz abstracta
>   VentaExecutor(this._ventas, this._productos, this._clientes);
> }
>
> // ClientesService implementa la interfaz
> class ClientesService implements IClientesService { ... }
> ```

---

### ❓ "¿Cómo funciona el patrón registro (registry) que usaste?"
**Respuesta:**
> `ToolActionExecutor` mantiene un `Map<String, BaseToolExecutor>`. Cuando llega un JSON `{tool: "venta", action: "registrar"}`, busca `"venta"` en el mapa y delega:
> ```dart
> // tool_action_executor.dart — solo 60 líneas, antes tenía 500
> _executors = {
>   'sistema':    const SistemaExecutor(),
>   'cliente':    ClienteExecutor(clientes),
>   'producto':   ProductoExecutor(productos),
>   'inventario': InventarioExecutor(InventarioService(), productos),
>   'compra':     CompraExecutor(ComprasService(), productos),
>   'venta':      VentaExecutor(VentasService(), productos, clientes),
> };
>
> Future<ToolActionResult> ejecutar(Map<String, dynamic> action) async {
>   final executor = _executors[action['tool']];
>   return await executor!.ejecutar(action['action'], action['payload']);
> }
> ```
> Esto es el **Principio Open/Closed**: si agrego "factura" como nuevo dominio, solo añado `'factura': FacturaExecutor(...)` al mapa.

---

## 📝 Frase para cerrar con el profesor

> *"Mi sistema implementa el patrón NLP → Intent Classification → Entity Extraction → Action Execution, respetando los principios SOLID. El motor de reglas semánticas vive 100% en el APK: convierte lenguaje natural en estructuras JSON, y un registro de executors especializados por dominio las transforma en peticiones HTTP reales a AWS Lambda, que escribe en DynamoDB. Es una arquitectura de tres capas — UI móvil, procesamiento local con SOLID, y backend serverless en la nube — donde ninguna capa conoce los detalles internos de la otra."*
