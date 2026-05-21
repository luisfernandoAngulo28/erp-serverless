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

  // ── System Prompt ReAct / Tool Binding ──────────────────────────────────────
  /// El LLM lee esta especificación de herramientas y decide autónomamente.
  /// Patrón ReAct: Thought → Action → Observation → repite.
  static const String _systemPromptReAct = '''
Eres un agente ERP con acceso a herramientas (Tool Binding). Tu trabajo es leer
la instrucción del usuario y ejecutar las acciones necesarias UNA POR UNA.

RESPONDE SOLO con un objeto JSON por turno. Cero texto adicional.

HERRAMIENTAS DISPONIBLES (OpenAPI):
{"tool":"cliente","action":"crear","payload":{"nombre":"X","apellido":"Y"}}
{"tool":"cliente","action":"listar","payload":{}}
{"tool":"cliente","action":"eliminar","payload":{"id":"X"}}
{"tool":"producto","action":"crear","payload":{"nombre":"X","precio":N,"stock":N}}
{"tool":"producto","action":"listar","payload":{}}
{"tool":"producto","action":"actualizar_precio","payload":{"producto":"X","precio":N}}
{"tool":"inventario","action":"actualizar_stock","payload":{"producto":"X","cantidad":N}}
{"tool":"inventario","action":"consultar_stock","payload":{"producto":"X"}}
{"tool":"compra","action":"registrar","payload":{"producto":"X","cantidad":N,"precio":N,"proveedor":"Y"}}
{"tool":"compra","action":"listar","payload":{}}
{"tool":"venta","action":"registrar","payload":{"producto":"X","cantidad":N,"clienteId":"ID_REAL"}}
{"tool":"venta","action":"listar","payload":{}}
{"tool":"finalizado","action":"ninguna","payload":{}} ← cuando completaste TODAS las acciones
{"tool":"desconocido","action":"ninguna","payload":{"mensaje":"..."}} ← si no es instrucción ERP

REGLAS CRITICAS:
1. Emite UNA sola acción JSON por respuesta.
2. Usa el campo "clienteId" con el ID REAL retornado si ya creaste un cliente.
3. Emite {"tool":"finalizado"} solo cuando hayas completado todo el prompt.

EJEMPLO MULTI-PASO:
Usuario: "Registra cliente Ana Lima y créale una venta de arroz 5 unidades"
Turno 1 → {"tool":"cliente","action":"crear","payload":{"nombre":"Ana","apellido":"Lima"}}
[RESULTADO: {"id":"uuid-123","nombre":"Ana","apellido":"Lima"}]
Turno 2 → {"tool":"venta","action":"registrar","payload":{"producto":"arroz","cantidad":5,"clienteId":"uuid-123"}}
[RESULTADO: venta registrada]
Turno 3 → {"tool":"finalizado","action":"ninguna","payload":{}}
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
      // Inicializa el modelo on-device al abrir la pantalla
      try {
        await _onDevice.inicializar();
        onDeviceFailed = false;
      } catch (e) {
        // Si falla la carga de la librería nativa (ej: libmtmd.so),
        // hacemos fallback automático al Parser local.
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
    void Function(String stepMsg, bool esDecisionLlm)? onStep,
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
        final errorStr = e.toString().toLowerCase();
        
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

      // Notificar: el LLM acaba de elegir esta herramienta
      final decisionLabel = '🔧 LLM eligió → ${action['tool']} · ${action['action']}';
      onStep?.call(decisionLabel, true);

      // Agrega el Thought al historial
      historial
        ..writeln('Thought: LLM eligió ${action['tool']}.${action['action']}')
        ..writeln('Action: ${jsonEncode(action)}');

      // ── ACTION: Ejecutar la herramienta en el ERP (HTTP real) ────────────────
      final resultado = await executor.ejecutar(action);
      resultados.add(resultado);

      // Notificar: resultado de la ejecución
      onStep?.call(resultado.mensaje, false);

      // ── OBSERVATION: Inyectar resultado en el historial ────────────────────────────
      historial.writeln('Observation: ${resultado.mensaje}');
      if (resultado.data != null) {
        historial.writeln('Datos: ${jsonEncode(resultado.data)}');
      }
      historial
        ..writeln()
        ..writeln(
            'Siguiente acción JSON (o {"tool":"finalizado"} si completaste todo):');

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
    void Function(String stepMsg, bool esDecisionLlm)? onStep,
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
      final label = '🔧 Parser eligió → $tool · $action';
      onStep?.call(label, true);

      final resultado = await executor.ejecutar(accion);
      resultados.add(resultado);
      onStep?.call(resultado.mensaje, false);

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
      return _onDevice.generar(prompt);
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
  /// Usa el mismo system prompt y formato JSON que los demás modos.
  Future<String> _llamarGemini(String prompt) async {
    final model = GenerativeModel(
      model: 'gemini-1.5-flash',
      apiKey: ApiConfig.geminiApiKey,
      generationConfig: GenerationConfig(
        temperature: 0.05,
        maxOutputTokens: 512,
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
    final modelName = ApiConfig.useLocalIA ? 'gemma-erp' : 'gemma:2b';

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

  // ── Extracción JSON (Ollama) ──────────────────────────────────────────────────
  String _extraerJson(String texto) {
    try {
      jsonDecode(texto);
      return texto;
    } catch (_) {}

    final arrStart = texto.indexOf('[');
    final arrEnd = texto.lastIndexOf(']');
    if (arrStart != -1 && arrEnd != -1 && arrEnd > arrStart) {
      final candidato = texto.substring(arrStart, arrEnd + 1);
      try {
        jsonDecode(candidato);
        return candidato;
      } catch (_) {}
    }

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
