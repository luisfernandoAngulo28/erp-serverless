import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:llama_cpp_dart/llama_cpp_dart.dart';

/// Servicio de inferencia LLM 100% on-device usando llama_cpp_dart 0.2.2.
/// Corre el modelo GGUF directamente en el teléfono — sin servidor externo.
///
/// MODELO: Qwen2.5-3B-Instruct-Q4_K_M.gguf (~1.9 GB)
///   Soporta tool calling nativo · formato ChatML
///   Ubicación detectada: /storage/emulated/0/Download/
///
/// FLUJO (en orden de preferencia):
///   1. Directorio privado de la app (copia previa).
///   2. Ruta guardada en SharedPreferences (sesión anterior).
///   3. AUTO-DETECCIÓN en /storage/emulated/0/Download/ (sin copiar).
///   4. file_picker → el usuario elige el .gguf → se copia al dir privado.
class OnDeviceLlmService {
  // Nombre principal + alternativas (Gemma primero — mayor compatibilidad con llama_cpp_dart 0.2.2)
  static const String _modelFileName = 'gemma-2-2b-it-Q4_K_M.gguf';
  static const List<String> _modelAltNames = [
    // Gemma 2 (preferido — compatible con llama_cpp_dart 0.2.2)
    'gemma-2-2b-it-Q4_K_M.gguf',
    'gemma-2-2b-it-q4_k_m.gguf',
    'gemma-2-2b-it-Q4_0.gguf',
    'gemma-2-2b-it-q4_0.gguf',
    'gemma-2b-it-Q4_K_M.gguf',
    'gemma-2b-it-q4_k_m.gguf',
    // Qwen2.5 1.5B (fallback)
    'Qwen2.5-1.5B-Instruct-Q4_K_M.gguf',
    'qwen2.5-1.5b-instruct-q4_k_m.gguf',
    // Qwen2.5 3B (fallback)
    'Qwen2.5-3B-Instruct-Q4_K_M.gguf',
    'qwen2.5-3b-instruct-q4_k_m.gguf',
  ];

  static const String _prefKeyModelPath = 'on_device_model_path';

  static const List<String> _searchDirs = [
    '/storage/emulated/0/Download',
    '/sdcard/Download',
    '/storage/emulated/0/Downloads',
    '/sdcard/Downloads',
  ];

  LlamaParent? _llamaParent;
  bool _listo = false;
  bool _prewarmed = false; // evita correr prewarmCache() dos veces
  String? _modelPathActual;

  void Function(double progreso)? onCopyProgress;
  void Function()? onModelReady;

  // ── Ruta privada de la app ───────────────────────────────────────────────

  static Future<String> _privateModelPath() async {
    final dir = await getApplicationDocumentsDirectory();
    return '${dir.path}/$_modelFileName';
  }

  // ── Resolución de ruta ───────────────────────────────────────────────────

  static Future<String?> _resolverRutaModelo() async {
    // 1. Directorio privado (copia anterior)
    final privatePath = await _privateModelPath();
    if (await File(privatePath).exists()) return privatePath;

    // 2. Ruta guardada en sesión anterior
    final prefs = await SharedPreferences.getInstance();
    final savedPath = prefs.getString(_prefKeyModelPath);
    if (savedPath != null && savedPath.isNotEmpty) {
      if (await File(savedPath).exists()) return savedPath;
    }

    // 3. Auto-detección en Descargas (busca todos los nombres alternativos)
    for (final dir in _searchDirs) {
      for (final name in _modelAltNames) {
        final path = '$dir/$name';
        if (await File(path).exists()) return path;
      }
    }

    return null;
  }

  // ── Estado ───────────────────────────────────────────────────────────────

  static Future<bool> modeloDisponible() async {
    final ruta = await _resolverRutaModelo();
    return ruta != null;
  }

  String? get modelPath => _modelPathActual;
  bool get estaListo => _listo;

  // ── Permisos ─────────────────────────────────────────────────────────────

  /// En Android 11+ (MIUI/Xiaomi), MANAGE_EXTERNAL_STORAGE es un permiso
  /// especial que solo se concede desde Ajustes → Apps → Acceso especial →
  /// "Acceder a todos los archivos". No aparece en la pantalla normal de permisos.
  static Future<bool> solicitarPermisosAlmacenamiento() async {
    if (await Permission.manageExternalStorage.isGranted) return true;

    // Intenta abrir la pantalla de ajuste especial (Android 11+)
    final status = await Permission.manageExternalStorage.request();
    if (status.isGranted) return true;

    // Si el sistema no abrió la pantalla especial, forzar apertura de ajustes
    if (status.isPermanentlyDenied || status.isDenied) {
      await openAppSettings();
      // Espera breve para que el usuario pueda activarlo y vuelva a la app
      await Future.delayed(const Duration(seconds: 3));
      if (await Permission.manageExternalStorage.isGranted) return true;
    }

    // Fallback: permiso básico de almacenamiento (Android ≤10)
    if (await Permission.storage.isGranted) return true;
    final storStatus = await Permission.storage.request();
    return storStatus.isGranted;
  }

  static Future<bool> autoDetectarConPermisos() async {
    final sinPermiso = await _resolverRutaModelo();
    if (sinPermiso != null) return true;
    final concedido = await solicitarPermisosAlmacenamiento();
    if (!concedido) return false;
    final conPermiso = await _resolverRutaModelo();
    return conPermiso != null;
  }

  // ── Selección manual con file picker ─────────────────────────────────────

  Future<bool> seleccionarYCopiarModelo() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['gguf'],
      dialogTitle: 'Seleccionar modelo Qwen2.5 (.gguf)',
      withData: false,
    );

    if (result == null || result.files.isEmpty) return false;
    final sourcePath = result.files.single.path;
    if (sourcePath == null) return false;

    final sourceFile = File(sourcePath);
    if (await sourceFile.exists()) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKeyModelPath, sourcePath);
      _modelPathActual = sourcePath;
      return true;
    }

    return await _copiarModelo(sourcePath);
  }

  Future<bool> _copiarModelo(String sourcePath) async {
    try {
      final source = File(sourcePath);
      final destPath = await _privateModelPath();
      final dest = File(destPath);

      if (await dest.exists()) {
        final srcSize = await source.length();
        final dstSize = await dest.length();
        if (srcSize == dstSize) {
          _modelPathActual = destPath;
          return true;
        }
      }

      final totalBytes = await source.length();
      var copiedBytes = 0;
      final input = source.openRead();
      final output = dest.openWrite();

      await for (final chunk in input) {
        output.add(chunk);
        copiedBytes += chunk.length;
        onCopyProgress?.call(copiedBytes / totalBytes);
      }
      await output.flush();
      await output.close();

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKeyModelPath, destPath);
      _modelPathActual = destPath;
      return true;
    } catch (e) {
      return false;
    }
  }

  // ── Inicialización ────────────────────────────────────────────────────────

  static PromptFormat _formatoParaModelo(String path) {
    if (path.toLowerCase().contains('gemma')) return GemmaFormat();
    return ChatMLFormat(); // ChatML para Qwen2.5 y otros
  }
  Future<LlamaParent> _crearLlama(String path) {
    final mp = ModelParams()..nGpuLayers = 0;
    // nCtx 512 en lugar de 2048: la KV cache es proporcional al contexto.
    // Los prompts ERP nunca superan ~300 tokens → 512 es suficiente y
    // reduce el tiempo de inicialización en ~75% respecto a 2048.
    final loadCommand = LlamaLoad(
      path: path,
      modelParams: mp,
      contextParams: ContextParams()..nCtx = 512,
      samplingParams: SamplerParams()..temp = 0.05,
      verbose: false,
    );
    return Future.value(LlamaParent(loadCommand, _formatoParaModelo(path)));
  }

  /// Inicializa Qwen2.5 con ChatMLFormat (tool calling nativo).
  /// Estrategia: intenta cargar directo desde Downloads; si falla (MIUI lo
  /// bloquea) copia al directorio privado y vuelve a intentar.
  Future<void> inicializar() async {
    if (_listo && _llamaParent != null) return;

    final ruta = await _resolverRutaModelo();

    if (ruta == null) {
      throw Exception(
        'Modelo no encontrado.\n'
        'Descarga qwen2.5-1.5b-instruct-q4_k_m.gguf en tu carpeta Descargas\n'
        'y toca "Detectar modelo" en la pantalla de IA.\n'
        'O usa "Seleccionar archivo" para buscarlo manualmente.\n'
        'Descarga: huggingface.co/bartowski/Qwen2.5-1.5B-Instruct-GGUF',
      );
    }

    _modelPathActual = ruta;
    final privatePath = await _privateModelPath();

    // Intento 1: cargar directo desde la ruta resuelta (evita doble copia).
    try {
      _llamaParent = await _crearLlama(_modelPathActual!);
      await _llamaParent!.init();
      _listo = true;
      onModelReady?.call();
      return;
    } catch (_) {
      await _llamaParent?.dispose();
      _llamaParent = null;
    }

    // Intento 2: MIUI puede bloquear Downloads → copiar al dir privado.
    // Si ya existe una copia corrupta, la eliminamos primero.
    final privateFile = File(privatePath);
    if (await privateFile.exists()) {
      final srcSize = await File(ruta).length();
      final dstSize = await privateFile.length();
      if (srcSize != dstSize) await privateFile.delete();
    }

    if (_modelPathActual != privatePath) {
      final copiado = await _copiarModelo(ruta);
      if (!copiado) {
        throw Exception(
          'No se pudo copiar el modelo al directorio privado.\n'
          'Verifica que tengas al menos ${(await File(ruta).length() ~/ (1024 * 1024 * 1024) + 1)} GB de espacio libre.',
        );
      }
    }

    _llamaParent = await _crearLlama(_modelPathActual!);
    await _llamaParent!.init();

    _listo = true;
    onModelReady?.call();
  }

  // ── Prewarm de KV cache ───────────────────────────────────────────────────

  /// Envía un prompt mínimo al modelo justo después de cargarlo para
  /// pre-poblar la KV cache con la parte estática del system prompt.
  ///
  /// Por qué importa: llama.cpp reutiliza la KV cache entre llamadas.
  /// Si el prefijo del prompt es idéntico al anterior, los tokens ya
  /// procesados NO se re-computan. La primera inferencia real después
  /// del prewarm llega al sistema prompt ya tokenizado → ~40-60% más rápido.
  Future<void> prewarmCache(String systemPromptPrefix) async {
    if (!_listo || _llamaParent == null || _prewarmed) return;
    _prewarmed = true;
    try {
      // Enviamos solo el inicio del system prompt (los primeros ~80 tokens).
      // El resultado se descarta — el objetivo es poblar la KV cache.
      final prefijo = systemPromptPrefix.length > 300
          ? systemPromptPrefix.substring(0, 300)
          : systemPromptPrefix;
      await generar(prefijo).timeout(const Duration(seconds: 20));
    } catch (_) {
      _prewarmed = false; // permitir reintento si falló
    }
  }

  // ── Inferencia ────────────────────────────────────────────────────────────

  Future<String> generar(String prompt, {void Function(String token)? onToken}) async {
    if (!_listo || _llamaParent == null) await inicializar();

    final buffer = StringBuffer();
    final completer = Completer<String>();

    late StreamSubscription<String> sub;
    sub = _llamaParent!.stream.listen(
      (token) {
        buffer.write(token);
        onToken?.call(token);
      },
      onError: (e) {
        sub.cancel();
        if (!completer.isCompleted) completer.completeError(e);
      },
    );

    final promptId = await _llamaParent!.sendPrompt(prompt);

    _llamaParent!.completions.listen((event) {
      if (event.promptId == promptId && !completer.isCompleted) {
        sub.cancel();
        completer.complete(buffer.toString().trim());
      }
    });

    return completer.future.timeout(
      const Duration(seconds: 120),
      onTimeout: () {
        sub.cancel();
        return buffer.toString().trim();
      },
    );
  }

  // ── Liberación ────────────────────────────────────────────────────────────

  Future<void> dispose() async {
    await _llamaParent?.dispose();
    _llamaParent = null;
    _listo = false;
    _prewarmed = false;
    _modelPathActual = null;
  }
}
