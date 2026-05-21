# 🎓 Preguntas que Puede Hacer el Profesor — y Sus Respuestas

---

## 🧠 BLOQUE 1: El Modelo de Lenguaje Natural (NLP)

### ❓ "¿Qué es el procesamiento de lenguaje natural y cómo lo implementaste?"
**Respuesta:**
> El procesamiento de lenguaje natural (NLP) es la capacidad de un sistema de entender texto escrito por humanos. En mi app, implementé un **motor de reglas semánticas** en Dart que opera en 3 pasos:
> 1. **Normalización**: convierte el texto a minúsculas y elimina acentos
> 2. **Segmentación**: divide el texto en sub-instrucciones usando la conjunción "y"
> 3. **Clasificación + Extracción**: detecta la intención (crear, listar, registrar) y extrae entidades (nombre, precio, cantidad) con expresiones regulares

---

### ❓ "¿Qué es una expresión regular? Dame un ejemplo de tu código."
**Respuesta:**
> Una expresión regular es un patrón de texto que sirve para buscar o extraer información. En mi código uso varias:
>
> - **Extraer email**: `[\w.+-]+@[\w-]+\.\w+` → encuentra `juan@gmail.com`
> - **Extraer teléfono**: `\b\d{7,}\b` → encuentra `75123456`
> - **Extraer número tras keyword**: `precio\s+(\d+\.?\d*)` → en "precio 20", extrae `20`
> - **Extraer nombre de producto**: `compra de [PRODUCTO] proveedor` → extrae lo que está entre esas palabras

---

### ❓ "¿Cómo tu app convierte 'crear producto arroz precio 20' en una acción real?"
**Respuesta (paso a paso):**
> 1. `_norm("crear producto arroz precio 20")` → `"crear producto arroz precio 20"` (ya normalizado)
> 2. `_parsearSegmento()` detecta la keyword `"crear producto"` → llama `_parsearCrearProducto()`
> 3. `_extraerNumeroTras("precio", ...)` → regex `precio\s+(\d+)` → extrae `20`
> 4. Filtra stopwords: {crear, producto, precio} → queda `"arroz"` como nombre
> 5. Retorna: `{tool:"producto", action:"crear", payload:{nombre:"arroz", precio:20}}`
> 6. El `ToolActionExecutor` recibe esto y hace `POST /productos` a AWS

---

### ❓ "¿Por qué tu modelo no necesita internet para procesar el lenguaje?"
**Respuesta:**
> Porque el motor NLP está implementado como código Dart puro. No llama a ningún servidor externo. Todo el procesamiento ocurre dentro del APK: las palabras clave están como listas de strings en el código, y las expresiones regulares se ejecutan en el procesador del celular. La única llamada de red que se hace es al final, cuando ya se tiene la acción estructurada, para escribir en DynamoDB.

---

### ❓ "¿Qué pasa si el usuario escribe algo que el sistema no entiende?"
**Respuesta:**
> El método `_parsearSegmento()` retorna `null` cuando ninguna palabra clave coincide. Entonces la app muestra: *"No reconocí una instrucción ERP válida. Prueba: 'registrar cliente Juan', 'listar productos'..."*. No falla silenciosamente — da retroalimentación útil al usuario.

---

### ❓ "¿Cómo manejas instrucciones en dos idiomas?"
**Respuesta:**
> Cada intención tiene palabras clave en **español e inglés**:
> ```
> "registrar cliente", "crear cliente"   ← español
> "register client", "create client"    ← inglés
> ```
> El texto se normaliza primero (sin acentos, minúsculas), así "Créar" y "crear" se tratan igual.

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
> 3. El Executor busca el ID de "arroz" en DynamoDB (GET /productos)
> 4. El Executor busca el ID de "Juan Perez" en DynamoDB (GET /clientes)
> 5. Hace `POST /ventas` con `{clienteId, productos:[{productoId, cantidad}]}`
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
>   "id": "uuid generado automáticamente",    ← Partition Key
>   "tenantId": "default",
>   "clienteId": "uuid del cliente",
>   "numeroFactura": "FAC-20260513-A1B2C3",
>   "fecha": "2026-05-13T22:00:00",
>   "estado": "completada",
>   "subtotal": 200,
>   "iva": 32,                                ← 16% aplicado por Lambda
>   "total": 232,
>   "productos": [{productoId, cantidad, precioUnitario, subtotal}]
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
> - `productos_service.dart` → maneja todos los HTTP de productos
> - `ventas_service.dart` → maneja todos los HTTP de ventas
>
> Todos agregan los headers `x-api-role` y `x-tenant-id` en cada petición. La URL base está centralizada en `api_config.dart`.

---

### ❓ "¿Qué pasa si no hay internet en el celular?"
**Respuesta:**
> El NLP sigue funcionando porque corre localmente. Pero las acciones ERP (crear, listar) fallarán con un error de conexión. La app muestra el error de red sin colgarse. Para la demo, el celular necesita WiFi para llegar al API Gateway de AWS.

---

## 🤖 BLOQUE 5: El Modelo de IA

### ❓ "¿Cuál es la diferencia entre tu NLP de reglas y un modelo de IA como Gemma?"
**Respuesta:**
> | Característica | NLP de Reglas (mi LocalNlpService) | Modelo IA (Gemma 2B) |
> |---|---|---|
> | Velocidad | Instantánea | 10-15 segundos |
> | Sin internet | ✅ Siempre | ✅ Con Ollama local |
> | Maneja variaciones inesperadas | ❌ Solo las programadas | ✅ Entiende lenguaje libre |
> | Predecible | ✅ 100% determinístico | ⚠️ Puede variar |
> | Tamaño en APK | ~50KB (código Dart) | ~1.7GB (archivo GGUF) |
>
> Mi app usa el NLP de reglas como motor principal y Gemma como opción avanzada.

---

### ❓ "¿Qué es un archivo GGUF?"
**Respuesta:**
> GGUF (GPT-Generated Unified Format) es el formato de archivo que usa `llama.cpp` para guardar modelos de lenguaje comprimidos. Mi modelo `gemma-2-2b-it-Q4_K_M.gguf` pesa 1.7GB porque usa cuantización Q4 (4 bits por parámetro en vez de 32 bits), reduciendo el tamaño sin perder mucha precisión.

---

### ❓ "¿Qué es Ollama?"
**Respuesta:**
> Ollama es un programa que permite **correr modelos de IA localmente** con una API REST compatible. Lo instalé en mi PC y expone el modelo en `localhost:11434`. La app Flutter puede llamar a esa API igual que llama a AWS, pero el procesamiento ocurre en la PC, no en la nube.

---

## 🏗️ BLOQUE 6: Preguntas de Diseño

### ❓ "¿Por qué la función de ventas no recibe el precio en el body?"
**Respuesta:**
> Por seguridad e integridad de datos. Si el cliente pudiera enviar el precio, podría poner `precio: 0` y robar productos. El Lambda `ventas.py` lee el precio directamente de DynamoDB (del registro del producto), que solo puede modificar un admin. Así el precio siempre es el oficial.

---

### ❓ "¿Qué es el IVA que aplica tu Lambda automáticamente?"
**Respuesta:**
> El Lambda `ventas.py` calcula:
> ```python
> iva = subtotal * Decimal('0.16')   # 16%
> total = subtotal + iva
> ```
> Lo guarda en la venta. El celular no calcula nada — la lógica de negocio vive en el servidor, no en el cliente. Esto es una buena práctica de arquitectura.

---

### ❓ "¿Qué pasaría si dos usuarios hacen una venta del mismo producto al mismo tiempo?"
**Respuesta:**
> Esta es una condición de carrera (race condition). En mi implementación actual, DynamoDB no usa transacciones atómicas para el stock, así que podría existir este problema. Una mejora sería usar `DynamoDB Transactions` o `ConditionalUpdates` con `stock > cantidad_vendida`. Para el proyecto académico, el escenario de un solo usuario hace que esto no sea un problema práctico.

---

## 📝 Frase para cerrar con el profesor

> *"Mi sistema implementa el patrón NLP → Intent Classification → Entity Extraction → Action Execution. El motor de reglas semánticas vive 100% en el APK, convierte lenguaje natural en estructuras JSON, y el executor las transforma en peticiones HTTP reales que modifican DynamoDB a través de funciones Lambda en AWS. Es una arquitectura de tres capas: UI móvil, procesamiento local, y backend serverless en la nube."*
