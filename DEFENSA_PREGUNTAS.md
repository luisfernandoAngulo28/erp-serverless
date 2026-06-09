# Simulación de Defensa — ERP Serverless
> Preguntas y respuestas preparadas según feedback del docente
> Estudia leyendo la pregunta, cierra la respuesta, intenta responder, luego compara.

---

## BLOQUE 1 — Arquitectura General

---

**P: ¿Qué es una arquitectura serverless y por qué la eligieron para este ERP?**

> R: Serverless significa que no gestionamos servidores. AWS crea y destruye la infraestructura automáticamente en respuesta a las peticiones. Lo elegimos porque el ERP tiene tráfico variable — hay momentos de mucha actividad y momentos de ninguna. Con serverless solo pagamos cuando hay peticiones reales, y escala solo sin configuración manual.

---

**P: ¿Cuáles son los componentes principales de su arquitectura?**

> R: Tres componentes principales:
> - **API Gateway**: recibe todas las peticiones HTTP desde la app mobile y las enruta a la Lambda correcta
> - **AWS Lambda**: funciones Python que contienen la lógica de negocio (productos, ventas, clientes, inventario, compras)
> - **DynamoDB**: base de datos NoSQL de AWS, sin servidor, que almacena todos los datos del ERP
>
> Y en el cliente: una app Flutter con un modelo de IA (Gemma) que corre directamente en el teléfono.

---

**P: ¿Por qué usaron DynamoDB y no una base de datos relacional como MySQL?**

> R: DynamoDB encaja mejor con serverless porque también escala automáticamente, no requiere gestión de servidor, y tiene latencia de milisegundos. Una base relacional como MySQL necesita un servidor siempre activo (RDS) lo cual rompe el modelo serverless. DynamoDB On-Demand cobra por operación, igual que Lambda cobra por ejecución.

---

**P: ¿Qué es AWS SAM y para qué lo usaron?**

> R: SAM (Serverless Application Model) es un framework de AWS para definir toda la infraestructura como código en un archivo `template.yaml`. Con un solo comando `sam deploy` crea automáticamente todas las Lambdas, las tablas DynamoDB, el API Gateway y los permisos IAM. Sin SAM tendríamos que crear cada recurso manualmente en la consola de AWS.

---

## BLOQUE 2 — Concurrencia y Escalabilidad

---

**P: ¿Qué pasa si 100 clientes hacen peticiones al mismo tiempo?**

> R: API Gateway recibe las 100 peticiones y AWS crea 100 instancias de Lambda en paralelo, una por cada petición. Cada Lambda tiene su propio contexto de ejecución independiente. DynamoDB también maneja operaciones concurrentes de forma nativa. Por defecto AWS permite hasta 1000 ejecuciones concurrentes por cuenta, lo cual es más que suficiente para un ERP.

---

**P: ¿Tienen protección para cuando dos usuarios modifican el mismo dato al mismo tiempo?**

> R: Sí, implementamos `ConditionExpression` en DynamoDB para las operaciones de stock. Cuando se registra una venta, la actualización de stock incluye una condición que verifica que el stock en la base de datos sigue siendo el mismo que leímos antes de modificarlo. Si otro proceso lo cambió en el intermedio, la operación falla con error 409 Conflict y el cliente puede reintentar. Esto garantiza consistencia sin bloqueos.

```python
tabla.update_item(
    Key={'productoId': producto_id},
    UpdateExpression='SET stock = :nuevo',
    ConditionExpression='stock = :stock_actual',
    ExpressionAttributeValues={
        ':nuevo':        Decimal(str(nuevo_stock)),
        ':stock_actual': Decimal(str(stock_actual)),
    }
)
```

---

**P: ¿Qué es un race condition y cómo lo resolvieron?**

> R: Un race condition ocurre cuando dos procesos leen el mismo dato, lo modifican, y ambos escriben sin saber que el otro también modificó. Ejemplo: stock=10, Usuario A y B leen stock=10 al mismo tiempo, ambos venden 1, ambos escriben stock=9, cuando el resultado correcto es stock=8. Lo resolvemos con `ConditionExpression` que hace la operación atómica a nivel de DynamoDB — si el stock cambió entre la lectura y la escritura, la operación falla.

---

**P: ¿Qué sucede si se supera el límite de concurrencia de Lambda?**

> R: Lambda devuelve un error de throttling (429 Too Many Requests). API Gateway lo convierte en un error 429 hacia el cliente. Para mitigarlo se puede configurar Provisioned Concurrency para mantener instancias pre-calentadas, o aumentar el límite de concurrencia contactando a AWS Support. En nuestro caso de ERP universitario el límite por defecto de 1000 es suficiente.

---

## BLOQUE 3 — Fallos y Monitoreo

---

**P: ¿Qué pasa si una Lambda falla? ¿Cómo se identifica cuál es?**

> R: Cada Lambda escribe automáticamente sus logs en **AWS CloudWatch Logs** en un grupo llamado `/aws/lambda/nombre-de-la-función`. Cada ejecución genera un `RequestId` único. Si falla, el log muestra el traceback completo con el archivo, línea y tipo de error. El cliente recibe un HTTP 500 con un mensaje de error en el body JSON.

---

**P: ¿Cómo diferencias un error de código de un timeout de Lambda?**

> R:
> - **Error de código**: Lambda termina rápido con excepción Python, CloudWatch muestra el traceback, cliente recibe 500
> - **Timeout**: Lambda alcanza su límite de tiempo configurado (ej. 30s), AWS la termina forzosamente, CloudWatch muestra `Task timed out after 30.00 seconds`, cliente recibe 504 Gateway Timeout
> - **Sin memoria**: Lambda consume toda la RAM asignada, AWS la mata, CloudWatch muestra `Runtime.ExitError`

---

**P: ¿Qué métricas monitorearían en producción?**

> R: Las principales métricas en CloudWatch son:
> - `Duration`: tiempo de ejecución por Lambda — detecta funciones lentas
> - `Errors`: cantidad de ejecuciones con excepción — alerta si sube
> - `Throttles`: peticiones rechazadas por límite de concurrencia
> - `ConcurrentExecutions`: cuántas Lambdas corren al mismo tiempo
> - `DynamoDB SuccessfulRequestLatency`: tiempo de respuesta de la base de datos
>
> Una alerta automática en CloudWatch nos avisa si `Errors` supera 0 en un período.

---

**P: ¿Cómo saben qué Lambda específicamente falló cuando tienen varias?**

> R: Cada Lambda tiene su propio log group en CloudWatch. Además, API Gateway genera un `requestId` que viaja por toda la cadena. Si el cliente reporta un error, tomamos su `requestId`, lo buscamos en CloudWatch y encontramos exactamente qué Lambda ejecutó esa petición y qué error ocurrió. En código, usamos `logging` de Python en lugar de `print()` para que los logs tengan nivel (INFO, ERROR) y sean filtrables.

---

## BLOQUE 4 — Base de Datos y Performance

---

**P: ¿Qué problema tiene DynamoDB con los listados grandes y cómo lo resolvieron?**

> R: DynamoDB limita cada operación `scan` a 1 MB de datos. Si hay más registros, devuelve solo los primeros y un token `LastEvaluatedKey` para continuar. Sin manejar esto, los listados de productos, ventas o clientes estarían truncados silenciosamente. Implementamos `scan_all()` en `http_utils.py` que hace un loop automático usando `LastEvaluatedKey` hasta obtener todos los registros.

```python
def scan_all(table, **kwargs):
    items = []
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

**P: ¿Cómo mejorarían el rendimiento de DynamoDB si el sistema creciera?**

> R: Tres estrategias principales:
> 1. **GSI (Global Secondary Index)**: crear índices por campos secundarios como `clienteId` o `fecha`. Sin índice, buscar ventas de un cliente específico requiere escanear toda la tabla. Con GSI es una búsqueda directa en milisegundos.
> 2. **ElastiCache Redis**: para datos que se leen frecuentemente y cambian poco (lista de productos), un caché en memoria devuelve la respuesta en 1ms sin tocar DynamoDB.
> 3. **Provisioned capacity con Auto Scaling**: en lugar de On-Demand, definir capacidad base con escalado automático para tráfico predecible, reduciendo costo y latencia.

---

**P: ¿Qué es el cold start en Lambda y cómo afecta al ERP?**

> R: El cold start ocurre cuando Lambda necesita crear una nueva instancia desde cero — descarga el código, inicializa el runtime Python, importa las librerías. Esto agrega ~500ms a la primera petición después de un período de inactividad. Las peticiones siguientes van directo al contenedor ya caliente. Para el ERP esto significa que la primera petición del día puede ser más lenta. La solución es **Provisioned Concurrency** que mantiene instancias pre-inicializadas, o un warming automático con CloudWatch Events cada 5 minutos.

---

**P: ¿Por qué usaron DynamoDB On-Demand y no Provisioned?**

> R: On-Demand escala automáticamente sin necesidad de estimar capacidad de antemano. Para un ERP universitario con tráfico impredecible es la elección correcta — no sabemos cuándo el docente o estudiantes van a hacer pruebas. Con Provisioned tendríamos que definir cuántas lecturas/escrituras por segundo, y si nos quedamos cortos, DynamoDB empieza a throttlear peticiones.

---

## BLOQUE 5 — Inteligencia Artificial On-Device

---

**P: ¿Por qué decidieron correr el modelo de IA en el teléfono y no en un servidor?**

> R: Tres razones principales:
> 1. **Costo**: un servidor EC2 con GPU para Ollama cuesta ~$100/mes. El teléfono ya existe y tiene CPU/GPU sin costo adicional.
> 2. **Privacidad**: las instrucciones del usuario nunca salen del dispositivo.
> 3. **Disponibilidad**: funciona sin internet, sin latencia de red. La inferencia local tarda ~1-2 segundos comparado con ~3-5 segundos por red.

---

**P: ¿Qué es el patrón ReAct y cómo lo implementaron?**

> R: ReAct (Reasoning + Acting) es un patrón donde el LLM alterna entre razonar y actuar. En nuestro ERP: el modelo recibe la instrucción del usuario, razona qué herramienta usar (cliente/producto/venta), genera un JSON con la acción, el sistema ejecuta la llamada HTTP real al backend AWS, inyecta el resultado en el contexto, y el modelo decide si necesita otra acción o ya terminó. La app muestra cada paso en una burbuja "Razonamiento del modelo" con el JSON generado.

---

**P: ¿Qué es el KV Cache prewarm y para qué sirve?**

> R: El modelo LLM usa un KV Cache (Key-Value Cache) que almacena el contexto del sistema ya procesado. El prewarm lo inicializa al arrancar la app, antes de que el usuario envíe el primer mensaje. Sin prewarm, el primer mensaje tarda el doble porque el modelo procesa el prompt del sistema desde cero. Con prewarm, ese procesamiento ya está hecho y el primer mensaje responde igual de rápido que los siguientes.

---

**P: ¿Por qué el Parser NLP tarda 4ms y el LLM tarda 1-2 segundos?**

> R: Son tecnologías completamente diferentes. El Parser NLP es código Dart con reglas fijas — busca palabras clave como "listar", "registrar", "cliente" y construye el JSON correspondiente. Es esencialmente un `switch/case` sofisticado, por eso 4ms. El LLM es una red neuronal de 3 mil millones de parámetros que procesa cada token secuencialmente calculando probabilidades — opera con millones de multiplicaciones de matrices por cada token generado, por eso 1-2 segundos. La ventaja del LLM es que entiende lenguaje libre, errores ortográficos y frases ambiguas que el Parser no puede manejar.

---

**P: ¿Qué pasa si el modelo LLM genera un JSON inválido?**

> R: El sistema tiene manejo de errores en múltiples capas. Si el JSON es inválido, el `jsonDecode` lanza excepción que capturamos con try/catch. Si el JSON es válido pero falta un campo requerido, el executor detecta `tool` o `action` vacíos y muestra un mensaje de error al usuario. Si el modelo entra en loop o no converge, el ReAct loop tiene un límite máximo de iteraciones para evitar ejecuciones infinitas.

---

## BLOQUE 6 — Principios de Diseño

---

**P: ¿Qué principios SOLID aplicaron en el proyecto?**

> R: Principalmente dos:
> - **Single Responsibility**: cada Lambda tiene una única responsabilidad. `ventas.py` solo maneja ventas, `productos.py` solo maneja productos. No hay una Lambda "general" que haga todo.
> - **Open/Closed**: el `ToolActionExecutor` en Flutter usa un mapa de ejecutores. Para agregar un nuevo módulo ERP, solo agregas una entrada al mapa sin modificar el código existente.
> - **Strategy Pattern**: los modos de IA (OnDevice, Ollama, Parser) son estrategias intercambiables que implementan la misma interfaz. La pantalla no sabe cuál modo está activo, solo llama `ejecutarReAct()`.

---

**P: ¿Qué es el principio DRY y dónde lo aplicaron?**

> R: DRY significa Don't Repeat Yourself — no duplicar lógica. Lo aplicamos centralizando `to_json_safe()` y `scan_all()` en `http_utils.py`. Antes esas funciones estaban copiadas en 4 handlers diferentes. Si había un bug, había que corregirlo en 4 lugares. Ahora están en un solo archivo y todos los handlers las importan. Un cambio aplica a todo el sistema.

---

**P: ¿Qué ventaja tiene usar `logging` en lugar de `print()` en las Lambdas?**

> R: `logging` de Python integra con CloudWatch automáticamente con niveles (DEBUG, INFO, WARNING, ERROR). Podemos filtrar solo los errores en CloudWatch sin ver todos los logs informativos. Con `print()` todo va al mismo stream sin nivel y es difícil de filtrar. Además, `logger.exception()` incluye el traceback completo automáticamente, que `print(e)` no hace.

---

## BLOQUE 7 — Preguntas trampa / difíciles

---

**P: ¿Su sistema funciona si AWS tiene una caída?**

> R: La parte de IA sí funciona — el modelo corre en el teléfono sin internet. El usuario puede seguir enviando comandos y el modelo los procesa localmente. Lo que no funciona durante una caída de AWS es la ejecución real en el ERP — las llamadas HTTP al API Gateway fallan. El sistema muestra el error al usuario indicando que el backend no está disponible. Para mayor resiliencia se podría implementar una cola local que guarda las operaciones pendientes y las ejecuta cuando AWS vuelve.

---

**P: ¿DynamoDB puede perder datos?**

> R: No en condiciones normales. DynamoDB replica automáticamente los datos en múltiples zonas de disponibilidad dentro de la región. Para protección adicional contra borrado accidental, AWS ofrece Point-in-Time Recovery (PITR) que permite restaurar la tabla a cualquier momento de los últimos 35 días. Nosotros no lo configuramos en este proyecto universitario pero es una práctica recomendada en producción.

---

**P: ¿Qué tan seguro es su API? ¿Cualquiera puede llamarlo?**

> R: Implementamos validación de headers en cada Lambda — verificamos `x-api-role` y `x-tenant-id` en cada petición. Para un nivel mayor de seguridad, la siguiente mejora sería agregar un Authorizer en API Gateway con JWT tokens (Amazon Cognito), de modo que solo usuarios autenticados puedan hacer peticiones. También se puede agregar WAF (Web Application Firewall) en API Gateway para bloquear IPs maliciosas.

---

**P: ¿Por qué eligieron Flutter para la app y no React Native o una web?**

> R: Flutter fue la elección por `llama_cpp_dart` — la librería que permite correr modelos GGUF en Android está disponible en Dart/Flutter. Ni React Native ni web tienen acceso nativo a la CPU/GPU del teléfono de la forma que necesita llama.cpp para inferencia eficiente. Además Flutter compila a código nativo ARM64, lo cual es necesario para el rendimiento de inferencia on-device.

---

## BLOQUE 8 — Mejoras futuras (pregunta casi segura)

---

**P: ¿Qué mejorarían si tuvieran más tiempo?**

> R: Cinco mejoras concretas:
> 1. **GSI en DynamoDB** para búsquedas por cliente o fecha sin scan completo
> 2. **Cognito + JWT** para autenticación real de usuarios
> 3. **ElastiCache Redis** para cachear listados frecuentes y reducir lecturas a DynamoDB
> 4. **AWS X-Ray** para trazabilidad end-to-end de cada petición a través de todas las Lambdas
> 5. **Fine-tuning del modelo** con datos específicos del ERP para mejorar precisión y reducir tiempo de inferencia

---

## Consejos para la defensa

- Cuando no sepas algo exacto, di: *"En nuestro proyecto implementamos X, la mejora natural sería Y"* — muestra que entiendes la dirección.
- Si preguntan por algo que no implementaron, di por qué no: *"No lo implementamos porque para el alcance universitario no era necesario, pero en producción se haría con..."*
- El badge ⚡ en la app es tu mejor demo visual — muéstralo activo y explica qué mide.
- El `ConditionExpression` y `scan_all()` son los cambios técnicamente más sólidos del backend — mencionarlos demuestra que conocen DynamoDB en profundidad.
