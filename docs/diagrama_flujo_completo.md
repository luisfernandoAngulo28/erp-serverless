# Diagrama de Flujo Completo: De Texto a DynamoDB

Recorrido completo del sistema cuando el usuario escribe `"registrar cliente Juan Perez"`.

---

## Flujo Visual Completo

```
Usuario escribe "registrar cliente Juan Perez"
      │
      ▼
ia_chat_screen.dart          ← Pantalla Flutter, captura texto/voz
      │  _enviar() → _service.inferir(texto)
      │  _ejecutarAcciones() → _executor.ejecutarLista(acciones)
      ▼
ia_service.dart              ← Decide motor: ¿parser local o Ollama?
      │  if (local) → LocalNlpService
      │  if (ollama) → HTTP POST a ia_server.py (FastAPI)
      ▼
local_nlp_service.dart       ← Texto → JSON Tool Action
      │  _norm() → normaliza texto (sin tildes, minúsculas)
      │  _dividirSegmentos() → soporta multi-intención ("... y ...")
      │  _parsearCrearCliente() → extrae nombre/apellido
      ▼
      JSON producido:
      { "tool": "cliente", "action": "crear",
        "payload": { "nombre": "Juan", "apellido": "Perez" } }
      │
      ▼
ia_message.dart              ← Modelo de datos que envuelve el JSON
      │  IaMessage.user / IaMessage.resultado / IaMessage.error
      │  hasStructuredData → indica si hay acción a ejecutar
      ▼
tool_action_executor.dart    ← switch(tool) → llama al servicio correcto
      │  "cliente"    → _ejecutarCliente()   → ClientesService
      │  "producto"   → _ejecutarProducto()  → ProductosService
      │  "inventario" → _ejecutarInventario()→ InventarioService
      │  "compra"     → _ejecutarCompra()    → ComprasService
      │  "venta"      → _ejecutarVenta()     → VentasService
      │
      │  construye: Cliente(nombre, apellido, email auto, telefono)
      ▼
clientes_service.dart        ← HTTP POST /clientes con body JSON
      │  (usa api_config.dart para URL base + headers)
      │  headers: { "x-api-role": "admin", "x-tenant-id": "default" }
      │  body: { "nombre":"Juan", "apellido":"Perez",
      │          "email":"juan.perez@erp.local", "telefono":"00000000" }
      │
── INTERNET ─────────────────────────────────────────────────────────
      │
      ▼
api_config.dart              ← URL base de AWS API Gateway
      │  ApiConfig.clientes = "https://[id].execute-api.[region].amazonaws.com/clientes"
      │
── AWS ──────────────────────────────────────────────────────────────
      │
      ▼
API Gateway (HTTP API)       ← Recibe POST /clientes
      │  Rutas definidas en template.yaml
      │  POST /clientes       → ClientesFunction
      │  POST /productos      → ProductosFunction
      │  POST /inventario     → InventarioFunction
      │  POST /ventas         → VentasFunction
      │  POST /compras        → ComprasFunction
      ▼
tenant_utils.py              ← Resuelve x-tenant-id del header
      │  resolve_tenant_id(event) → "default"
      ▼
auth.py                      ← Valida x-api-role del header
      │  check_role_access(event, ['admin'])
      │  → 403 Forbidden si no tiene permiso
      ▼
clientes.py (Lambda)         ← Lógica de negocio
      │  lambda_handler() → POST /clientes → crear_cliente()
      │  valida campos requeridos: nombre, email, telefono
      │  genera UUID: cliente_id = str(uuid.uuid4())
      │  añade: tenantId, fechaRegistro
      │  table.put_item(Item=cliente)
      ▼
DynamoDB tabla "clientes"    ← Dato guardado ✓
      │  { "id": "a1b2c3d4-...", "tenantId": "default",
      │    "nombre": "Juan", "apellido": "Perez",
      │    "email": "juan.perez@erp.local",
      │    "telefono": "00000000",
      │    "fechaRegistro": "2026-05-21T..." }
      │
── RESPUESTA (201 Created) ──────────────────────────────────────────
      │
      ▼
clientes_service.dart        ← Parsea body → Cliente.fromJson()
      ▼
tool_action_executor.dart    ← ToolActionResult.ok("Cliente creado ✓")
      ▼
ia_chat_screen.dart          ← IaMessage.resultado() → se muestra en chat
```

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
           que construye el body HTTP:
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
  "id": "a1b2c3d4-e5f6-...",
  "tenantId": "default",
  "nombre": "Juan",
  "apellido": "Perez",
  "email": "juan.perez@erp.local",
  "telefono": "00000000",
  "fechaRegistro": "2026-05-21T..."
}
```

---

## Módulos del sistema y sus responsabilidades

| Capa | Archivo | Lenguaje | Rol |
|------|---------|----------|-----|
| UI | `ia_chat_screen.dart` | Dart | Captura texto/voz, muestra resultados |
| Decisión NLP | `ia_service.dart` | Dart | Elige motor: local vs Ollama |
| Parser | `local_nlp_service.dart` | Dart | Texto → JSON Tool Action |
| Modelo | `ia_message.dart` | Dart | Estructura del mensaje parseado |
| Router | `tool_action_executor.dart` | Dart | JSON → servicio correcto |
| HTTP | `clientes_service.dart` | Dart | POST/GET/PUT/DELETE a AWS |
| Config | `api_config.dart` | Dart | URLs y headers de AWS |
| Infra | `template.yaml` | YAML | Rutas API Gateway + definición de Lambdas |
| Auth | `auth.py` | Python | Valida rol y permisos del request |
| Tenant | `tenant_utils.py` | Python | Soporte multi-empresa |
| Utils | `http_utils.py` | Python | Utilidades HTTP compartidas |
| Negocio | `clientes.py` | Python | CRUD + escribe/lee DynamoDB |

---

## Los 5 módulos ERP soportados

| Módulo | Tool Action | Servicio Dart | Lambda Python | Tabla DynamoDB |
|--------|-------------|---------------|---------------|----------------|
| Clientes | `"cliente"` | `clientes_service.dart` | `clientes.py` | `clientes` |
| Productos | `"producto"` | `productos_service.dart` | `productos.py` | `productos` |
| Inventario | `"inventario"` | `inventario_service.dart` | `inventario.py` | `inventario` |
| Ventas | `"venta"` | `ventas_service.dart` | `ventas.py` | `ventas` |
| Compras | `"compra"` | `compras_service.dart` | `compras.py` | `compras` |

---

## Dónde buscar si algo falla

| Síntoma | Archivo a revisar |
|---------|-------------------|
| Texto no se parsea bien | `local_nlp_service.dart` |
| Acción no se ejecuta | `tool_action_executor.dart` |
| Error de URL / red | `clientes_service.dart` + `api_config.dart` |
| 403 Forbidden | `auth.py` |
| Dato no se guarda | `clientes.py` |
| Ruta no encontrada (404) | `template.yaml` |
| Empresa incorrecta | `tenant_utils.py` |

---

## Analogía: El Restaurante

```
Tú (cliente)   →   Mesero         →   Cocinero       →   Despensa
     ↓                  ↓                  ↓                  ↓
  Usuario   →  ia_chat_screen   →  local_nlp_service  →  DynamoDB
                                       (comanda)
```

| Analogía | Archivo real |
|----------|-------------|
| Cliente que habla | Usuario de la app |
| Sala / mesero que escucha | `ia_chat_screen.dart` |
| Mesero que interpreta y anota la comanda | `local_nlp_service.dart` |
| Cocinero que lee la comanda | `tool_action_executor.dart` |
| Pedido que viaja al almacén | `clientes_service.dart` (HTTP POST) |
| Almacén central | AWS Lambda `clientes.py` |
| Base de datos del almacén | DynamoDB tabla `clientes` |

---

## Regla de Oro

> Cada archivo tiene **una sola responsabilidad**.
> Si algo falla, el mapa de capas te dice exactamente dónde buscar.
