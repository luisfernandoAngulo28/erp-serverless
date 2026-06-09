import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:google_generative_ai/google_generative_ai.dart';
import '../config/api_config.dart';
import '../models/ia_message.dart';
import 'local_nlp_service.dart';
import 'on_device_llm_service.dart';
import 'tool_action_executor.dart';

/// Modos de inferencia disponibles.
enum IaMode {
  /// Parser local Dart (100% on-device, sin servidor).
  local,
  /// Ollama / Gemma 2B corriendo en EC2 (requiere conectividad).
  ollama,
  /// Gemma 2B corriendo DIRECTAMENTE en el teléfono (llama_cpp_dart, sin red).
  onDevice,
  /// Gemini 1.5 Flash vía Google Generative AI API (requiere internet + API key).
  gemini,
}

class IaService {
  final _nlp = LocalNlpService();
  final _onDevice = OnDeviceLlmService();

  /// Modo activo. Por defecto: on-device (LLM en el teléfono, sin servidor).
  IaMode modoActivo = IaMode.onDevice;

  /// true si el LLM on-device falló al cargar (ej: libmtmd.so no encontrada).
  /// Cuando es true, el modo onDevice hace fallback al Parser local.
  bool onDeviceFailed = false;

  /// Callback para notificar a la UI que se hizo fallback al Parser local.
  void Function(String mensaje)? onFallbackToParser;

  /// Callback de streaming: se llama con cada token generado por el LLM on-device.
  /// La UI lo usa para mostrar la respuesta en tiempo real.
  void Function(String token)? onToken;

  // ── System Prompt ReAct / Tool Binding ──────────────────────────────────────
  /// El LLM lee la especificación OpenAPI 3.0 y decide autónomamente qué
  /// endpoint invocar. Patrón ReAct: Thought → Action → Observation → repite.
  ///
  /// Spec de referencia: openapi.yaml (OpenAPI 3.0.3)
  /// Base URL: https://wc4m2zupe2.execute-api.us-east-2.amazonaws.com/dev
  // System prompt OpenAPI 3.0 — optimizado para Gemma 2B (conciso y directo).
  // El LLM lee los endpoints y decide autónomamente qué herramienta invocar.
  // Spec completa: openapi.yaml (OpenAPI 3.0.3)
  static const String _systemPromptReAct = '''
Eres un agente ERP. Lees la especificación OpenAPI y eliges UN tool action por turno.
Responde SOLO con JSON. Sin texto adicional.

OPENAPI 3.0 ENDPOINTS:
POST /clientes {nombre:str,apellido:str} → {"tool":"cliente","action":"crear","payload":{"nombre":"?","apellido":"?"}}
GET  /clientes                           → {"tool":"cliente","action":"listar","payload":{}}
POST /productos {nombre:str,precio:num}  → {"tool":"producto","action":"crear","payload":{"nombre":"?","precio":0,"stock":0}}
GET  /productos                          → {"tool":"producto","action":"listar","payload":{}}
PATCH /productos/{id} {precio:num}       → {"tool":"producto","action":"actualizar_precio","payload":{"producto":"?","precio":0}}
POST /inventario/movimiento {producto,cantidad} → {"tool":"inventario","action":"actualizar_stock","payload":{"producto":"?","cantidad":0}}
GET  /inventario/{id}                    → {"tool":"inventario","action":"consultar_stock","payload":{"producto":"?"}}
POST /compras {producto,proveedor,cantidad,precio} → {"tool":"compra","action":"registrar","payload":{"producto":"?","proveedor":"?","cantidad":0,"precio":0}}
GET  /compras                            → {"tool":"compra","action":"listar","payload":{}}
POST /ventas {producto,cantidad,clienteId} → {"tool":"venta","action":"registrar","payload":{"producto":"?","cantidad":0,"clienteId":"ID_REAL"}}
GET  /ventas                             → {"tool":"venta","action":"listar","payload":{}}
FIN  todas las acciones completadas      → {"tool":"finalizado","action":"ninguna","payload":{}}
N/A  no es instruccion ERP              → {"tool":"desconocido","action":"ninguna","payload":{"mensaje":"?"}}

REGLAS: (1) Un JSON por respuesta. (2) clienteId = id de Observation anterior. (3) finalizado cuando termines todo.

EJEMPLO:
User: Registra cliente Ana Lima y venta de arroz 5 unidades
{"tool":"cliente","action":"crear","payload":{"nombre":"Ana","apellido":"Lima"}}
Observation: id=uuid-99
{"tool":"venta","action":"registrar","payload":{"producto":"arroz","cantidad":5,"clienteId":"uuid-99"}}
Observation: venta ok
{"tool":"finalizado","action":"ninguna","payload":{}}
---
''';

  // ── Prompt para Ollama (modo remoto) ─────────────────────────────────────────
  static const String _systemPrompt = '''
Eres un asistente ERP. Convierte instrucciones a JSON. Sin texto extra.

SALIDA: Array JSON. Cada elemento: {"tool":"...","action":"...","payload":{...}}

HERRAMIENTAS VÁLIDAS:
cliente: crear, listar, eliminar
producto: crear, listar, actualizar_precio, eliminar
inventario: actualizar_stock, consultar_stock, listar_movimientos
compra: registrar, listar, recibir
venta: registrar, listar, cancelar

Si NO es una instrucción ERP:
[{"tool":"desconocido","action":"ninguna","payload":{"mensaje":"No es una instrucción ERP"}}]

EJEMPLOS:
"registrar cliente Juan Perez" →
[{"tool":"cliente","action":"crear","payload":{"nombre":"Juan","apellido":"Perez"}}]

"listar clientes y listar productos" →
[{"tool":"cliente","action":"listar","payload":{}},{"tool":"producto","action":"listar","payload":{}}]

"compra arroz proveedor ABC 10 kg 45 bolivianos" →
[{"tool":"compra","action":"registrar","payload":{"producto":"arroz","proveedor":"ABC","cantidad":10,"precio":45,"moneda":"bolivianos"}}]

"actualizar precio arroz a 15 bolivianos" →
[{"tool":"producto","action":"actualizar_precio","payload":{"producto":"arroz","precio":15}}]

"actualizar stock azucar 100" →
[{"tool":"inventario","action":"actualizar_stock","payload":{"producto":"azucar","cantidad":100}}]

"registrar cliente Maria Lopez y venta arroz 10 unidades 15 bolivianos" →
[{"tool":"cliente","action":"crear","payload":{"nombre":"Maria","apellido":"Lopez"}},{"tool":"venta","action":"registrar","payload":{"producto":"arroz","cantidad":10,"precio":15,"moneda":"bolivianos"}}]

Instrucción del usuario: ''';

  bool _modelWarmedUp = false;

  // ── Warm-up ──────────────────────────────────────────────────────────────────
  Future<void> warmUp() async {
    if (modoActivo == IaMode.onDevice) {
      try {
        await _onDevice.inicializar();
        onDeviceFailed = false;
        // Prewarm: pre-pobla la KV cache con el system prompt estático.
        // La primera inferencia real del usuario será ~40-60% más rápida
        // porque llama.cpp no re-tokeniza el prefijo ya procesado.
        await _onDevice.prewarmCache(_systemPromptReAct);
      } catch (e) {
        onDeviceFailed = true;
        onFallbackToParser?.call(
          '⚠️ LLM on-device no disponible: ${_extraerMensajeError(e)}.\n'
          'Usando Parser local como respaldo (funciona sin servidor).',
        );
      }
      return;
    }
    if (_modelWarmedUp || modoActivo == IaMode.local) return;
    try {
      const modelName = 'gemma-erp'; // modelo instalado en Ollama local
      await http
          .post(
            Uri.parse(ApiConfig.iaGenerate),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'model': modelName,
              'prompt': 'hola',
              'stream': false,
              'keep_alive': '10m',
              'options': {'num_predict': 1},
            }),
          )
          .timeout(const Duration(seconds: 30));
      _modelWarmedUp = true;
    } catch (_) {}
  }

  // ── Bucle ReAct / Tool Binding ──────────────────────────────────────────────

  /// Patrón ReAct: LLM lee las specs de OpenAPI y decide autónomamente qué
  /// herramienta invocar. Por cada acción ejecutada, el resultado se inyecta
  /// en el contexto antes de la siguiente llamada al LLM (bucle while).
  ///
  /// Nunca usa if/else para adivinar la intención — el modelo decide.
  Future<List<ToolActionResult>> ejecutarReAct(
    String userPrompt, {
    required ToolActionExecutor executor,
    void Function(String stepMsg, bool esDecisionLlm, Map<String, dynamic>? actionData)? onStep,
  }) async {
    // ── FALLBACK: Si on-device falló, usar Parser local directamente ────────
    if (modoActivo == IaMode.onDevice && onDeviceFailed) {
      return _ejecutarConParserLocal(userPrompt, executor: executor, onStep: onStep);
    }

    final resultados = <ToolActionResult>[];

    // Contexto acumulado: crece en cada iteración con Thought + Observation
    final historial = StringBuffer()
      ..writeln(_systemPromptReAct)
      ..writeln('---')
      ..writeln('Instrucción del usuario: $userPrompt')
      ..writeln();

    const maxIteraciones = 8; // Seguro contra bucles infinitos

    for (var i = 0; i < maxIteraciones; i++) {
      // ── THOUGHT: LLM decide la herramienta ─────────────────────────────────
      String respuestaLlm;
      try {
        respuestaLlm = await _llamarLlm(historial.toString());
      } catch (e) {
        // Si el LLM on-device falla en runtime, fallback al Parser local
        if (modoActivo == IaMode.onDevice) {
          onDeviceFailed = true;
          onFallbackToParser?.call(
            '⚠️ LLM falló en ejecución: ${_extraerMensajeError(e)}.\n'
            'Cambiando a Parser local automáticamente.',
          );
          return _ejecutarConParserLocal(userPrompt, executor: executor, onStep: onStep);
        }

        // Si Gemini falla por CUALQUIER razón (cuota, modelo no encontrado, etc), fallback al Parser
        if (modoActivo == IaMode.gemini) {
          onFallbackToParser?.call(
            '⚠️ Gemini falló (Probablemente cuota o región). Usa modo Local u Ollama.\n'
            'Usando Parser local como respaldo para esta instrucción.',
          );
          return _ejecutarConParserLocal(userPrompt, executor: executor, onStep: onStep);
        }

        rethrow;
      }
      final jsonStr = _extraerJson(respuestaLlm);

      Map<String, dynamic>? action;
      try {
        final decoded = jsonDecode(jsonStr);
        action = decoded is List
            ? (decoded.isNotEmpty
                ? Map<String, dynamic>.from(decoded[0] as Map)
                : null)
            : Map<String, dynamic>.from(decoded as Map);
      } catch (_) {
        // JSON inválido → terminar
        break;
      }
      if (action == null) break;

      final tool = (action['tool'] ?? '').toString().toLowerCase();

      // ── Señal de fin ────────────────────────────────────────────────────────
      if (tool == 'finalizado') break;
      if (tool == 'desconocido') {
        resultados.add(ToolActionResult.error(
          action['payload']?['mensaje']?.toString() ??
              'No es una instrucción ERP válida.',
        ));
        break;
      }

      // Notificar: el LLM acaba de elegir esta herramienta + mostrar payload JSON
      final payload = action['payload'] as Map<String, dynamic>? ?? {};
      final payloadResumen = payload.entries
          .where((e) => e.value != null && e.value.toString().isNotEmpty)
          .map((e) => '${e.key}: ${e.value}')
          .join(' · ');
      final decisionLabel = payloadResumen.isEmpty
          ? '🔧 LLM → ${action['tool']} · ${action['action']}'
          : '🔧 LLM → ${action['tool']} · ${action['action']}\n$payloadResumen';
      onStep?.call(decisionLabel, true, action);

      // Agrega el Thought al historial
      historial
        ..writeln('Thought: LLM eligió ${action['tool']}.${action['action']}')
        ..writeln('Action: ${jsonEncode(action)}');

      // ── ACTION: Ejecutar la herramienta en el ERP (HTTP real) ────────────────
      final resultado = await executor.ejecutar(action);
      resultados.add(resultado.withSource(action));

      // Notificar: resultado de la ejecución
      onStep?.call(resultado.mensaje, false, null);

      // ── OBSERVATION: Inyectar resultado en el historial ────────────────────────────
      historial.writeln('Observation: ${resultado.mensaje}');
      // Solo inyectar el id del objeto creado — evita overflow de contexto en listas
      final id = resultado.data?['id']?.toString();
      if (id != null && id.isNotEmpty) {
        historial.writeln('id=$id');
      }
      historial
        ..writeln()
        ..writeln('Siguiente JSON (o {"tool":"finalizado"} si ya completaste todo):');

      // Si la ejecución falló, detener el bucle
      if (!resultado.exito) break;
    }

    return resultados;
  }

  // ── Fallback: Parser local cuando on-device falla ──────────────────────────

  /// Ejecuta el prompt usando el Parser Dart local (sin LLM).
  /// Se usa como fallback cuando llama_cpp_dart no puede cargar libmtmd.so.
  Future<List<ToolActionResult>> _ejecutarConParserLocal(
    String userPrompt, {
    required ToolActionExecutor executor,
    void Function(String stepMsg, bool esDecisionLlm, Map<String, dynamic>? actionData)? onStep,
  }) async {
    final acciones = _nlp.parsear(userPrompt);
    final resultados = <ToolActionResult>[];

    if (acciones.isEmpty) {
      resultados.add(ToolActionResult.error(
        'No reconocí una instrucción ERP. Prueba: "registrar cliente Juan Lopez", '
        '"listar productos", "compra de arroz 10 unidades a 15 bolivianos".',
      ));
      return resultados;
    }

    for (final accion in acciones) {
      final tool = accion['tool'] ?? '';
      final action = accion['action'] ?? '';
      final payload = accion['payload'] as Map<String, dynamic>? ?? {};
      final payloadResumen = payload.entries
          .where((e) => e.value != null && e.value.toString().isNotEmpty)
          .map((e) => '${e.key}: ${e.value}')
          .join(' · ');
      final label = payloadResumen.isEmpty
          ? '🔧 Parser → $tool · $action'
          : '🔧 Parser → $tool · $action\n$payloadResumen';
      onStep?.call(label, true, accion);

      final resultado = await executor.ejecutar(accion);
      resultados.add(resultado.withSource(accion));
      onStep?.call(resultado.mensaje, false, null);

      if (!resultado.exito) break;
    }

    return resultados;
  }

  /// Extrae un mensaje de error legible desde una excepción.
  String _extraerMensajeError(dynamic e) {
    final msg = e.toString();
    // Simplificar mensajes comunes de llama_cpp_dart
    if (msg.contains('libmtmd.so')) {
      return 'librería nativa libmtmd.so no encontrada en el APK';
    }
    if (msg.contains('libllama.so')) {
      return 'librería nativa libllama.so no encontrada en el APK';
    }
    if (msg.contains('LlamaException')) {
      // Extraer solo el mensaje útil
      final match = RegExp(r'LlamaException:\s*(.+)').firstMatch(msg);
      return match?.group(1) ?? msg;
    }
    return msg.length > 100 ? '${msg.substring(0, 100)}...' : msg;
  }

  // ── Dispatcher: on-device o Ollama según el modo activo ─────────────────────

  /// Despacha la llamada al LLM correcto según [modoActivo].
  Future<String> _llamarLlm(String prompt) async {
    if (modoActivo == IaMode.onDevice) {
      return _onDevice.generar(prompt, onToken: onToken);
    }
    if (modoActivo == IaMode.gemini) {
      return _llamarGemini(prompt);
    }
    return _llamarOllama(prompt);
  }

  // ── Llamada directa a Ollama (WiFi / EC2) ────────────────────────────────────

  /// Llama al modelo Ollama con [prompt] y retorna la respuesta cruda.
  Future<String> _llamarOllama(String prompt) async {
    const modelName = 'gemma-erp'; // modelo instalado: gemma-erp:latest
    final res = await http
        .post(
          Uri.parse(ApiConfig.iaGenerate),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'model': modelName,
            'prompt': prompt,
            'stream': false,
            'keep_alive': '10m',
            'options': {
              'temperature': 0.05,
              'top_p': 0.9,
              'num_predict': 256, // Suficiente para un objeto JSON simple
            },
          }),
        )
        .timeout(const Duration(seconds: 120));

    if (res.statusCode == 200) {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      return (data['response'] ?? '').toString().trim();
    }
    throw Exception('Error Ollama: ${res.statusCode} - ${res.body}');
  }

  // ── Gemini API (Google Generative AI) ───────────────────────────────────────

  /// Llama a Gemini con el prompt del ReAct loop.
  /// responseMimeType:'application/json' obliga al modelo a devolver JSON puro,
  /// eliminando el problema de texto extra alrededor del JSON.
  Future<String> _llamarGemini(String prompt) async {
    final model = GenerativeModel(
      model: 'gemini-1.5-flash',
      apiKey: ApiConfig.geminiApiKey,
      generationConfig: GenerationConfig(
        temperature: 0.05,
        maxOutputTokens: 512,
        responseMimeType: 'application/json',
      ),
    );

    final response = await model
        .generateContent([Content.text(prompt)])
        .timeout(const Duration(seconds: 30));

    return (response.text ?? '').trim();
  }

  // ── Inferencia principal ──────────────────────────────────────────────────────

  /// Procesa [prompt] en lenguaje natural y retorna un [IaMessage] con el
  /// JSON estructurado listo para ejecutarse en el ERP.
  ///
  /// • Modo [IaMode.onDevice] → Gemma 2B en el teléfono (flutter_gemma).
  /// • Modo [IaMode.local]    → Parser Dart 100% on-device (sin servidor).
  /// • Modo [IaMode.ollama]   → Gemma 2B vía Ollama en WiFi/EC2.
  Future<IaMessage> inferir(String prompt) async {
    switch (modoActivo) {
      case IaMode.onDevice:
        final respuesta = await _onDevice.generar('$_systemPrompt$prompt\n\nJSON:');
        return IaMessage.fromResponse(_extraerJson(respuesta));
      case IaMode.local:
        return _inferirLocal(prompt);
      case IaMode.ollama:
        return _inferirOllama(prompt);
      case IaMode.gemini:
        final fullPrompt = '$_systemPrompt$prompt\n\nJSON:';
        final respuesta = await _llamarGemini(fullPrompt);
        return IaMessage.fromResponse(_extraerJson(respuesta));
    }
  }

  // ── Modo LOCAL ────────────────────────────────────────────────────────────────
  Future<IaMessage> _inferirLocal(String prompt) async {
    // Pequeño delay para dar sensación de "procesamiento"
    await Future.delayed(const Duration(milliseconds: 300));

    final jsonStr = _nlp.parsearAJson(prompt);
    return IaMessage.fromResponse(jsonStr);
  }

  // ── Modo OLLAMA ───────────────────────────────────────────────────────────────
  Future<IaMessage> _inferirOllama(String prompt) async {
    final fullPrompt = '$_systemPrompt$prompt\n\nJSON:';
    // gemma-erp = modelo local GGUF importado | gemma:2b = EC2
    const modelName = 'gemma-erp'; // gemma-erp = GGUF local, gemma:2b = EC2

    final res = await http
        .post(
          Uri.parse(ApiConfig.iaGenerate),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'model': modelName,
            'prompt': fullPrompt,
            'stream': false,
            'keep_alive': '10m',
            'options': {
              'temperature': 0.05,
              'top_p': 0.9,
              'num_predict': 512,
            },
          }),
        )
        .timeout(const Duration(seconds: 120));

    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      String texto = (data['response'] ?? '').toString().trim();
      texto = _extraerJson(texto);
      return IaMessage.fromResponse(texto);
    }
    throw Exception('Error Ollama: ${res.statusCode} - ${res.body}');
  }

  // ── Gestión del modelo on-device ─────────────────────────────────────────────

  /// Configura el callback de progreso de copia del modelo GGUF.
  /// Se llama desde la UI antes de [seleccionarModelo].
  void configurarProgresoCopia(void Function(double) callback) {
    _onDevice.onCopyProgress = callback;
  }

  /// Abre el file picker para que el usuario seleccione el .gguf y lo copia
  /// al directorio privado de la app. Retorna true si se completó correctamente.
  Future<bool> seleccionarModelo() async {
    return _onDevice.seleccionarYCopiarModelo();
  }

  // ── Health check ──────────────────────────────────────────────────────────────

  /// Verifica disponibilidad del motor IA activo.
  Future<bool> checkHealth() async {
    if (modoActivo == IaMode.local) return true;
    if (modoActivo == IaMode.onDevice) return true;
    if (modoActivo == IaMode.gemini) {
      // Verificar conectividad básica y que la API key no esté vacía
      return ApiConfig.geminiApiKey.isNotEmpty;
    }
    try {
      final res = await http
          .get(Uri.parse(ApiConfig.iaTags))
          .timeout(const Duration(seconds: 5));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  // ── Extracción JSON robusta ───────────────────────────────────────────────────
  /// Extrae JSON válido de la respuesta del modelo, que puede incluir:
  ///   - Texto puro JSON
  ///   - Bloques ```json ... ``` (markdown code fences)
  ///   - Texto libre con el JSON embebido en algún lugar
  String _extraerJson(String texto) {
    // 1. Texto ya es JSON válido
    try {
      jsonDecode(texto);
      return texto;
    } catch (_) {}

    // 2. Bloque markdown ```json ... ``` o ``` ... ```
    final fenceMatch = RegExp(
      r'```(?:json)?\s*([\s\S]*?)\s*```',
      caseSensitive: false,
    ).firstMatch(texto);
    if (fenceMatch != null) {
      final candidato = fenceMatch.group(1)!.trim();
      try {
        jsonDecode(candidato);
        return candidato;
      } catch (_) {}
    }

    // 3. Primer array JSON completo
    final arrStart = texto.indexOf('[');
    final arrEnd = texto.lastIndexOf(']');
    if (arrStart != -1 && arrEnd != -1 && arrEnd > arrStart) {
      final candidato = texto.substring(arrStart, arrEnd + 1);
      try {
        jsonDecode(candidato);
        return candidato;
      } catch (_) {}
    }

    // 4. Primer objeto JSON completo
    final objStart = texto.indexOf('{');
    final objEnd = texto.lastIndexOf('}');
    if (objStart != -1 && objEnd != -1 && objEnd > objStart) {
      final candidato = texto.substring(objStart, objEnd + 1);
      try {
        jsonDecode(candidato);
        return candidato;
      } catch (_) {}
    }

    return texto;
  }
}
