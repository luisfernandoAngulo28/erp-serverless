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
/// MODELO: gemma-2-2b-it-Q4_K_M.gguf (1.71 GB)
///   Ubicación detectada: /storage/emulated/0/Download/gemma-2-2b-it-Q4_K_M.gguf
///
/// FLUJO (en orden de preferencia):
///   1. Directorio privado de la app (copia previa).
///   2. Ruta guardada en SharedPreferences (sesión anterior).
///   3. AUTO-DETECCIÓN en /storage/emulated/0/Download/ (sin copiar).
///   4. file_picker → el usuario elige el .gguf → se copia al dir privado.
class OnDeviceLlmService {
  static const String _modelFileName = 'gemma-2-2b-it-Q4_K_M.gguf';
  static const String _prefKeyModelPath = 'on_device_model_path';

  /// Rutas candidatas a explorar automáticamente (sin intervención del usuario).
  static const List<String> _rutasDescargas = [
    '/storage/emulated/0/Download/$_modelFileName',
    '/sdcard/Download/$_modelFileName',
    '/storage/emulated/0/Downloads/$_modelFileName',
    '/sdcard/Downloads/$_modelFileName',
  ];

  LlamaParent? _llamaParent;
  bool _listo = false;
  String? _modelPathActual;

  // ── Callbacks de progreso (para mostrar en la UI) ────────────────────────
  /// Se llama con el progreso de copia [0.0 - 1.0] mientras se copia el modelo.
  void Function(double progreso)? onCopyProgress;

  /// Se llama cuando el modelo termina de copiarse / cargarse.
  void Function()? onModelReady;

  // ── Ruta privada de la app ───────────────────────────────────────────────

  /// Retorna la ruta donde se guarda el modelo dentro del directorio privado.
  static Future<String> _privateModelPath() async {
    final dir = await getApplicationDocumentsDirectory();
    return '${dir.path}/$_modelFileName';
  }

  // ── Resolución de ruta en los tres niveles ───────────────────────────────

  /// Busca el modelo en este orden:
  ///   1. Directorio privado de la app.
  ///   2. Ruta guardada en SharedPreferences.
  ///   3. Rutas conocidas de la carpeta Descargas.
  /// Devuelve la ruta si existe, o null si no se encontró en ningún lugar.
  static Future<String?> _resolverRutaModelo() async {
    // 1. Directorio privado
    final privatePath = await _privateModelPath();
    if (await File(privatePath).exists()) return privatePath;

    // 2. Ruta guardada de sesión anterior
    final prefs = await SharedPreferences.getInstance();
    final savedPath = prefs.getString(_prefKeyModelPath);
    if (savedPath != null && savedPath.isNotEmpty) {
      if (await File(savedPath).exists()) return savedPath;
    }

    // 3. Auto-detección en carpetas de Descargas conocidas
    for (final ruta in _rutasDescargas) {
      if (await File(ruta).exists()) return ruta;
    }

    return null; // No encontrado
  }

  // ── Estado del modelo ────────────────────────────────────────────────────

  /// true si el modelo es accesible en CUALQUIERA de las ubicaciones conocidas.
  static Future<bool> modeloDisponible() async {
    final ruta = await _resolverRutaModelo();
    return ruta != null;
  }

  /// Retorna la ruta actual del modelo (null si no está cargado)
  String? get modelPath => _modelPathActual;

  bool get estaListo => _listo;

  // ── Permisos de almacenamiento ───────────────────────────────────────────

  /// Solicita los permisos necesarios para acceder a la carpeta Descargas.
  /// Retorna true si el acceso está garantizado (permiso concedido o ya disponible).
  static Future<bool> solicitarPermisosAlmacenamiento() async {
    // Android 11+ (API 30+): MANAGE_EXTERNAL_STORAGE
    if (await Permission.manageExternalStorage.isGranted) return true;

    final status = await Permission.manageExternalStorage.request();
    if (status.isGranted) return true;

    // Android ≤12: READ_EXTERNAL_STORAGE como fallback
    if (await Permission.storage.isGranted) return true;
    final storStatus = await Permission.storage.request();
    return storStatus.isGranted;
  }

  /// Intenta detectar automáticamente el modelo en Descargas, solicitando
  /// permisos si es necesario.
  /// Retorna true si el modelo quedó accesible después del proceso.
  static Future<bool> autoDetectarConPermisos() async {
    // Primero intentar sin pedir permisos (funciona si ya están concedidos
    // o si el archivo está en el directorio privado)
    final sinPermiso = await _resolverRutaModelo();
    if (sinPermiso != null) return true;

    // Solicitar permisos y reintentar
    final concedido = await solicitarPermisosAlmacenamiento();
    if (!concedido) return false;

    final conPermiso = await _resolverRutaModelo();
    return conPermiso != null;
  }

  // ── Selección y copia del modelo ─────────────────────────────────────────

  /// Abre el selector de archivos para que el usuario elija el .gguf.
  /// Primero intenta usar el archivo directamente (sin copiar).
  /// Si la ruta no es accesible por llama_cpp, lo copia al directorio privado.
  /// Retorna true si se completó exitosamente.
  Future<bool> seleccionarYCopiarModelo() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['gguf'],
      dialogTitle: 'Seleccionar modelo Gemma (.gguf)',
      withData: false, // solo path, no cargar en RAM
    );

    if (result == null || result.files.isEmpty) return false;

    final sourcePath = result.files.single.path;
    if (sourcePath == null) return false;

    // Intentar usar directamente sin copiar
    final sourceFile = File(sourcePath);
    if (await sourceFile.exists()) {
      // Guardar path directo en preferencias
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKeyModelPath, sourcePath);
      _modelPathActual = sourcePath;
      return true;
    }

    // Si no es accesible directamente, copiar al directorio privado
    return await _copiarModelo(sourcePath);
  }

  /// Copia el archivo desde [sourcePath] al directorio privado de la app.
  Future<bool> _copiarModelo(String sourcePath) async {
    try {
      final source = File(sourcePath);
      final destPath = await _privateModelPath();
      final dest = File(destPath);

      // Si ya existe y tiene el mismo tamaño, no copiar de nuevo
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
        final progress = copiedBytes / totalBytes;
        onCopyProgress?.call(progress);
      }

      await output.flush();
      await output.close();

      // Guardar path en preferencias para sesiones futuras
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKeyModelPath, destPath);

      _modelPathActual = destPath;
      return true;
    } catch (e) {
      return false;
    }
  }

  // ── Inicialización del modelo ─────────────────────────────────────────────

  /// Inicializa el modelo GGUF con llama_cpp_dart (LlamaParent + GemmaFormat).
  /// Busca en las 3 ubicaciones conocidas. Si no lo encuentra, lanza excepción.
  Future<void> inicializar() async {
    if (_listo && _llamaParent != null) return;

    final ruta = await _resolverRutaModelo();

    if (ruta == null) {
      throw Exception(
        'Modelo no encontrado.\n'
        'Descargá gemma-2-2b-it-Q4_K_M.gguf en tu carpeta Descargas\n'
        'y toca "Detectar modelo" en la pantalla de IA.\n'
        'O usa "Seleccionar archivo" para buscarlo manualmente.',
      );
    }

    _modelPathActual = ruta;

    // Configurar parámetros — API exacta de llama_cpp_dart 0.2.2
    final loadCommand = LlamaLoad(
      path: _modelPathActual!,
      modelParams: ModelParams(),
      contextParams: ContextParams()..nCtx = 2048,
      samplingParams: SamplerParams()..temp = 0.1,
    );

    // GemmaFormat aplica el chat template <start_of_turn>user\n...<end_of_turn>
    _llamaParent = LlamaParent(loadCommand, GemmaFormat());
    await _llamaParent!.init();

    _listo = true;
    onModelReady?.call();
  }

  // ── Inferencia ────────────────────────────────────────────────────────────

  /// Genera texto a partir de un prompt. Usa el stream de LlamaParent para
  /// recibir tokens y waitForCompletion para saber cuándo terminó.
  Future<String> generar(String prompt) async {
    if (!_listo || _llamaParent == null) await inicializar();

    final buffer = StringBuffer();
    final completer = Completer<String>();

    // Escuchar el stream de tokens ANTES de enviar el prompt
    late StreamSubscription<String> sub;
    sub = _llamaParent!.stream.listen(
      (token) {
        buffer.write(token);
      },
      onError: (e) {
        sub.cancel();
        if (!completer.isCompleted) completer.completeError(e);
      },
    );

    // Enviar prompt y obtener el promptId
    final promptId = await _llamaParent!.sendPrompt(prompt);

    // Esperar a que la generación termine para este promptId
    _llamaParent!.completions.listen((event) {
      if (event.promptId == promptId && !completer.isCompleted) {
        sub.cancel();
        completer.complete(buffer.toString().trim());
      }
    });

    // Timeout de 120 segundos (el modelo corre en CPU del teléfono)
    return completer.future.timeout(
      const Duration(seconds: 120),
      onTimeout: () {
        sub.cancel();
        return buffer.toString().trim();
      },
    );
  }

  // ── Liberación de recursos ────────────────────────────────────────────────

  /// Libera el modelo de la memoria RAM del teléfono.
  Future<void> dispose() async {
    await _llamaParent?.dispose();
    _llamaParent = null;
    _listo = false;
    _modelPathActual = null;
  }
}
