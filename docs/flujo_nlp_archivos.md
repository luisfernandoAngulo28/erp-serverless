# Flujo NLP: De Texto a DynamoDB

Recorrido completo archivo por archivo de cómo viaja la información cuando el usuario escribe
`"registrar cliente Juan Perez"` hasta que se guarda en la base de datos.

---

## La Analogía: El Restaurante

```
Tú (cliente)  →  Mesero  →  Cocinero  →  Despensa
     ↓               ↓           ↓            ↓
  Usuario  →  Ollama (LLM)  →  Servicio  →  DynamoDB
```

---

## El Mapa Visual Completo

```
Usuario escribe "registrar cliente Juan Perez"
      │
      ▼
ia_chat_screen.dart          ← Pantalla, captura input
      │
      ▼
ia_service.dart              ← ¿Usar parser local o Ollama?
      │
      ▼
local_nlp_service.dart       ← Texto → JSON estructurado
      │
      ▼
ia_message.dart              ← Modelo que contiene el JSON parseado
      │
      ▼
tool_action_executor.dart    ← Lee JSON → llama al servicio correcto
      │
      ▼
clientes_service.dart        ← HTTP POST /clientes
      │    (usa api_config.dart para la URL de AWS)
      ▼
── AWS ──────────────────────────────────────────────
      │
      ▼
API Gateway                  ← Enruta /clientes a la Lambda correcta
      │                         (definido en template.yaml)
      ▼
auth.py + tenant_utils.py    ← Valida permisos y empresa
      │
      ▼
clientes.py                  ← Lógica de negocio, escribe en DynamoDB
      │
      ▼
DynamoDB tabla "clientes"    ← Dato guardado ✓
```

---

## Archivo por Archivo (con código real)

---

### CAPA 1 — La Pantalla

**`mobile_app/lib/screens/ia/ia_chat_screen.dart`**

El usuario escribe texto o usa el micrófono. La función `_enviar()` toma ese texto y llama al servicio de IA.

```dart
// El usuario presiona Enviar → se llama _enviar()
Future<void> _enviar([String? textoFijo]) async {
  final texto = (textoFijo ?? _ctrl.text).trim();
  if (texto.isEmpty) return;

  _ctrl.clear();
  setState(() { _messages.add(IaMessage.user(texto)); });

  // Llama al servicio NLP con el texto del usuario
  final respuesta = await _service.inferir(texto);

  // Si el NLP detectó una acción ERP válida → la ejecuta
  if (respuesta.hasStructuredData && mounted) {
    await _ofrecerEjecucion(respuesta);
  }
}
```

Cuando el NLP detecta una acción, `_ejecutarAcciones()` la manda al executor:

```dart
Future<void> _ejecutarAcciones(List<Map<String, dynamic>> acciones) async {
  // Le pasa la lista de acciones al ToolActionExecutor
  final resultados = await _executor.ejecutarLista(acciones);

  for (final r in resultados) {
    setState(() {
      _messages.add(r.exito
          ? IaMessage.resultado(r.mensaje)
          : IaMessage.error(r.mensaje));
    });
  }
}
```

> **Analogía:** La sala del restaurante. El cliente habla, el mesero escucha y manda el pedido a la cocina.

---

### CAPA 2 — El Parser NLP

**`mobile_app/lib/services/local_nlp_service.dart`**

Recibe el texto y lo convierte en JSON. El método principal es `parsear()`:

```dart
List<Map<String, dynamic>> parsear(String texto) {
  // Divide el texto en segmentos por "y" (multi-intención)
  // Ejemplo: "registrar cliente Juan y listar productos"
  //          → ["registrar cliente Juan", "listar productos"]
  final segmentos = _dividirSegmentos(texto);
  final acciones = <Map<String, dynamic>>[];

  for (final seg in segmentos) {
    final accion = _parsearSegmento(seg.trim());
    if (accion != null) acciones.add(accion);
  }

  return acciones;
}
```

Para el caso `"registrar cliente Juan Perez"`, el parser entra aquí:

```dart
Map<String, dynamic>? _parsearSegmento(String seg) {
  final n = _norm(seg); // normaliza: quita tildes, pone minúsculas

  // Detecta palabras clave de "crear cliente"
  if (_contieneAlguna(n, [
    'registrar cliente', 'crear cliente', 'nuevo cliente',
    'register client',  'create client',
  ])) return _parsearCrearCliente(seg); // ← entra aquí

  // ... otros módulos (producto, inventario, venta, compra)
  return null; // si no reconoce nada
}
```

Y `_parsearCrearCliente` extrae nombre y apellido:

```dart
Map<String, dynamic> _parsearCrearCliente(String seg) {
  // Lista de palabras a ignorar (stop words)
  final stopWords = {
    'registrar', 'crear', 'cliente', 'nombre', 'apellido', ...
  };

  // Filtra las stop words y toma las palabras restantes como nombre/apellido
  final palabras = seg
      .split(RegExp(r'[\s,]+'))
      .where((w) => !stopWords.contains(_norm(w)))
      .toList();

  final nombre   = palabras.isNotEmpty ? palabras[0] : ''; // → "Juan"
  final apellido = palabras.length > 1 ? palabras[1] : ''; // → "Perez"

  // Construye y retorna el Tool Action JSON
  return _accion('cliente', 'crear', {
    'nombre': nombre,
    'apellido': apellido,
  });
}

// _accion() es un helper que arma el mapa con la estructura estándar
Map<String, dynamic> _accion(String tool, String action, Map<String, dynamic> payload) =>
    {'tool': tool, 'action': action, 'payload': payload};
```

**Resultado que produce este archivo:**
```json
{
  "tool": "cliente",
  "action": "crear",
  "payload": { "nombre": "Juan", "apellido": "Perez" }
}
```

> **Analogía:** El mesero interpreta lo que dijo el cliente y lo anota en la comanda con el formato estándar de la cocina.

---

### CAPA 3 — El Ejecutor de Acciones

**`mobile_app/lib/services/tool_action_executor.dart`**

Recibe el JSON y hace el `switch` para llamar al servicio correcto:

```dart
Future<ToolActionResult> ejecutar(Map<String, dynamic> action) async {
  final tool    = action['tool'];    // "cliente"
  final act     = action['action']; // "crear"
  final payload = action['payload']; // {"nombre":"Juan","apellido":"Perez"}

  switch (tool) {
    case 'cliente':
      return await _ejecutarCliente(act, payload); // ← entra aquí
    case 'producto':
      return await _ejecutarProducto(act, payload);
    case 'inventario':
      return await _ejecutarInventario(act, payload);
    case 'compra':
      return await _ejecutarCompra(act, payload);
    case 'venta':
      return await _ejecutarVenta(act, payload);
    default:
      return ToolActionResult.error('Tool desconocido: "$tool"');
  }
}
```

Dentro de `_ejecutarCliente`, el caso `'crear'`:

```dart
Future<ToolActionResult> _ejecutarCliente(String action, Map<String, dynamic> p) async {
  switch (action) {
    case 'crear':
      final nombre   = p['nombre'] ?? '';
      final apellido = p['apellido'] ?? '';

      // Si el usuario no dio email, genera uno automático
      String email = p['email'] ?? '';
      if (email.isEmpty) {
        email = '$nombre.$apellido@erp.local'; // → "juan.perez@erp.local"
      }

      // Construye el objeto Cliente y llama al servicio HTTP
      final cliente = Cliente(
        id: '',
        nombre: nombre,
        apellido: apellido,
        email: email,
        telefono: p['telefono'] ?? '00000000',
      );

      final creado = await _clientes.crear(cliente); // ← HTTP POST

      return ToolActionResult.ok(
        'Cliente "${creado.nombre} ${creado.apellido}" creado exitosamente.',
      );
  }
}
```

> **Analogía:** El cocinero lee la comanda, decide qué receta usar, y prepara los ingredientes exactos.

---

### CAPA 4 — El Servicio HTTP

**`mobile_app/lib/services/clientes_service.dart`**

Hace el `POST` real a AWS API Gateway:

```dart
Future<Cliente> crear(Cliente cliente) async {
  final res = await http.post(
    Uri.parse(ApiConfig.clientes), // URL del API Gateway en AWS
    headers: ApiConfig.headers,    // {"x-api-role":"admin", "x-tenant-id":"default"}
    body: jsonEncode(cliente.toJson()), // convierte objeto → JSON string
  );

  if (res.statusCode == 201) {
    final data = jsonDecode(res.body);
    return Cliente.fromJson(data['cliente']); // convierte respuesta → objeto
  }

  // Si falla, lanza una excepción con el mensaje del servidor
  final err = jsonDecode(res.body);
  throw Exception(err['error']?['message'] ?? 'Error al crear cliente');
}
```

**Body JSON que viaja por internet hacia AWS:**
```json
{
  "nombre": "Juan",
  "apellido": "Perez",
  "email": "juan.perez@erp.local",
  "telefono": "00000000"
}
```

> **Analogía:** El pedido sale de la cocina y viaja físicamente al almacén central.

---

### CAPA 5 — La Lambda Python en AWS

**`src/handlers/clientes.py`**

AWS recibe el HTTP POST y ejecuta esta función. Primero enruta el método:

```python
def lambda_handler(event, context):
    http_method = event.get('requestContext', {}).get('http', {}).get('method')
    path        = event.get('rawPath', '')
    body_data   = parse_json_body(event.get('body', '{}'))

    # Valida el tenant (empresa) del header x-tenant-id
    tenant_id, tenant_error = resolve_tenant_id(event)

    if http_method == 'POST' and path == '/clientes':
        # Verifica que solo admin pueda crear clientes
        denied = check_role_access(event, ['admin'])
        if denied:
            return error_response(403, denied) # ← 403 si no tiene permiso

        return crear_cliente(body_data, tenant_id) # ← guarda en DynamoDB
```

Y `crear_cliente` escribe en DynamoDB:

```python
def crear_cliente(data, tenant_id):
    # Valida que vengan los campos obligatorios
    campos_requeridos = ['nombre', 'email', 'telefono']
    for campo in campos_requeridos:
        if campo not in data or not data[campo]:
            return error_response(400, f'Campo requerido: {campo}')

    # Genera un ID único (UUID) para el nuevo cliente
    cliente_id = str(uuid.uuid4()) # → "a1b2c3d4-..."

    cliente = {
        'id':        cliente_id,
        'tenantId':  tenant_id,   # a qué empresa pertenece
        'nombre':    data['nombre'],
        'email':     data['email'],
        'telefono':  data['telefono'],
        'fechaRegistro': datetime.utcnow().isoformat(),
    }

    # ← AQUÍ se guarda en DynamoDB
    table.put_item(Item=cliente)

    return build_response(201, {
        'ok': True,
        'mensaje': 'Cliente creado exitosamente',
        'cliente': cliente
    })
```

> **Analogía:** El almacén recibe el pedido, le pone un número de registro único y lo guarda en la base de datos.

---

## Resumen de Responsabilidades

| Archivo | Lenguaje | Responsabilidad |
|---|---|---|
| `ia_chat_screen.dart` | Dart | UI, captura el texto del usuario |
| `ia_service.dart` | Dart | Elige el motor NLP (local u Ollama) |
| `local_nlp_service.dart` | Dart | Convierte texto → JSON estructurado |
| `ia_message.dart` | Dart | Modelo de datos del JSON parseado |
| `tool_action_executor.dart` | Dart | Lee JSON → llama al servicio correcto |
| `clientes_service.dart` | Dart | HTTP POST/GET/PUT/DELETE a AWS |
| `api_config.dart` | Dart | URLs y headers de AWS |
| `template.yaml` | YAML | Define infraestructura AWS (SAM) |
| `auth.py` | Python | Valida permisos del request |
| `tenant_utils.py` | Python | Soporte multi-empresa |
| `http_utils.py` | Python | Utilidades HTTP compartidas |
| `clientes.py` | Python | Guarda/lee datos en DynamoDB |

---

## El JSON que viaja por todo el sistema

```
"registrar cliente Juan Perez"
        │
        ▼  local_nlp_service.dart produce:
{
  "tool": "cliente",
  "action": "crear",
  "payload": { "nombre": "Juan", "apellido": "Perez" }
}
        │
        ▼  tool_action_executor.dart lo lee y llama a clientes_service.dart
        │  que construye el body HTTP:
{
  "nombre": "Juan",
  "apellido": "Perez",
  "email": "juan.perez@erp.local",
  "telefono": "00000000"
}
        │
        ▼  POST https://[api-gateway].execute-api.us-east-1.amazonaws.com/clientes
        │
        ▼  clientes.py guarda en DynamoDB:
{
  "id": "a1b2c3d4-e5f6-...",   ← UUID generado por la Lambda
  "tenantId": "default",
  "nombre": "Juan",
  "apellido": "Perez",
  "email": "juan.perez@erp.local",
  "telefono": "00000000",
  "fechaRegistro": "2026-05-14T..."
}
```

---

## Regla de Oro

> Cada archivo tiene **una sola responsabilidad**.
> Si algo falla, el mapa de capas te dice exactamente dónde buscar.

| Síntoma | Archivo a revisar |
|---|---|
| Texto no se parsea bien | `local_nlp_service.dart` |
| Acción no se ejecuta | `tool_action_executor.dart` |
| Error de red / URL incorrecta | `clientes_service.dart` y `api_config.dart` |
| Error 403 Forbidden | `auth.py` |
| Dato no se guarda | `clientes.py` |
| Ruta no encontrada (404) | `template.yaml` |
