import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

/// WhisperService — Modelo preentrenado de HuggingFace para Speech-to-Text.
///
/// Usa el modelo `openai/whisper-large-v3` vía la Inference API de HuggingFace.
/// Flujo:
///   1. Solicita permiso de micrófono.
///   2. Graba audio en formato WAV usando el paquete `record`.
///   3. Envía el archivo de audio a la Inference API de HuggingFace.
///   4. Devuelve el texto transcrito.
///
/// Ventaja vs STT nativo:
///   • Usa un modelo preentrenado (Whisper), no el motor del SO.
///   • Soporta múltiples idiomas sin configuración adicional.
///   • Demuestra el concepto de "modelo preentrenado desde HuggingFace".
///
/// Referencia: https://huggingface.co/openai/whisper-large-v3
class WhisperService {
  // ── Configuración ──────────────────────────────────────────────────────────
  /// API Key de HuggingFace (Inference API).
  /// Obtener en: https://huggingface.co/settings/tokens
  /// Para demo, se puede usar el endpoint público (con límite de tasa).
  static const String _hfToken = 'hf_demo'; // ← reemplazar con tu token HF

  /// Modelo Whisper en HuggingFace.
  /// Alternativas: openai/whisper-small, openai/whisper-medium
  static const String _modelId = 'openai/whisper-large-v3';

  static String get _inferenceUrl =>
      'https://api-inference.huggingface.co/models/$_modelId';

  // ── Grabación ──────────────────────────────────────────────────────────────
  final AudioRecorder _recorder = AudioRecorder();
  bool _grabando = false;
  String? _archivoTemporal;

  bool get estaGrabando => _grabando;

  // ── Callbacks ──────────────────────────────────────────────────────────────
  /// Llamado cuando cambia el estado de grabación.
  void Function(bool grabando)? onEstadoGrabacion;

  /// Llamado con el volumen del micrófono [0.0 - 1.0] durante grabación.
  void Function(double volumen)? onVolumen;

  // ── Inicialización ─────────────────────────────────────────────────────────

  /// Solicita permisos de micrófono. Retorna true si están concedidos.
  static Future<bool> solicitarPermisos() async {
    final status = await Permission.microphone.request();
    return status.isGranted;
  }

  /// Verifica si el servicio está disponible (permisos + grabadora funcional).
  static Future<bool> estaDisponible() async {
    final tienePermiso = await Permission.microphone.isGranted;
    if (!tienePermiso) return false;
    return await AudioRecorder().hasPermission();
  }

  // ── Grabación de audio ─────────────────────────────────────────────────────

  /// Inicia la grabación de audio en un archivo WAV temporal.
  /// Retorna true si la grabación comenzó correctamente.
  Future<bool> iniciarGrabacion() async {
    if (_grabando) return false;

    // Verificar permiso
    final tienePermiso = await _recorder.hasPermission();
    if (!tienePermiso) {
      final concedido = await solicitarPermisos();
      if (!concedido) return false;
    }

    // Ruta del archivo temporal
    final dir = await getTemporaryDirectory();
    _archivoTemporal = '${dir.path}/whisper_input_${DateTime.now().millisecondsSinceEpoch}.wav';

    // Iniciar grabación en WAV (Whisper acepta WAV, MP3, FLAC, OGG)
    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000, // Whisper opera a 16kHz
        numChannels: 1,    // Mono
        bitRate: 128000,
      ),
      path: _archivoTemporal!,
    );

    _grabando = true;
    onEstadoGrabacion?.call(true);

    // Iniciar monitoreo de amplitud para el indicador visual
    _iniciarMonitoreoVolumen();

    return true;
  }

  /// Detiene la grabación y retorna la ruta del archivo WAV.
  Future<String?> detenerGrabacion() async {
    if (!_grabando) return null;
    final ruta = await _recorder.stop();
    _grabando = false;
    onEstadoGrabacion?.call(false);
    return ruta ?? _archivoTemporal;
  }

  /// Cancela la grabación sin procesar el audio.
  Future<void> cancelarGrabacion() async {
    if (!_grabando) return;
    await _recorder.cancel();
    _grabando = false;
    onEstadoGrabacion?.call(false);
    // Limpiar archivo temporal
    if (_archivoTemporal != null) {
      try {
        final f = File(_archivoTemporal!);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  void _iniciarMonitoreoVolumen() {
    // Monitorear amplitud cada 100ms
    Timer.periodic(const Duration(milliseconds: 100), (timer) async {
      if (!_grabando) {
        timer.cancel();
        return;
      }
      try {
        final amp = await _recorder.getAmplitude();
        // Normalizar: amp.current está en dB (negativo), mapeamos a [0,1]
        final normalizado = ((amp.current + 60) / 60).clamp(0.0, 1.0);
        onVolumen?.call(normalizado);
      } catch (_) {}
    });
  }

  // ── Transcripción ──────────────────────────────────────────────────────────

  /// Transcribe el audio desde [rutaArchivo] usando Whisper en HuggingFace.
  /// Retorna el texto transcrito, o null si hubo error.
  Future<String?> transcribir(String rutaArchivo) async {
    final archivo = File(rutaArchivo);
    if (!await archivo.exists()) return null;

    final bytes = await archivo.readAsBytes();

    // Enviar a la Inference API de HuggingFace
    final response = await http
        .post(
          Uri.parse(_inferenceUrl),
          headers: {
            'Authorization': 'Bearer $_hfToken',
            'Content-Type': 'audio/wav',
          },
          body: bytes,
        )
        .timeout(const Duration(seconds: 30));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      // La API retorna: {"text": "transcripción aquí"}
      return (data['text'] ?? '').toString().trim();
    }

    if (response.statusCode == 503) {
      // Modelo cargando — esperar y reintentar una vez
      await Future.delayed(const Duration(seconds: 10));
      final retry = await http
          .post(
            Uri.parse(_inferenceUrl),
            headers: {
              'Authorization': 'Bearer $_hfToken',
              'Content-Type': 'audio/wav',
            },
            body: bytes,
          )
          .timeout(const Duration(seconds: 30));
      if (retry.statusCode == 200) {
        final data = jsonDecode(retry.body);
        return (data['text'] ?? '').toString().trim();
      }
    }

    return null;
  }

  /// Flujo completo: graba por [duracion] segundos y retorna la transcripción.
  /// Útil para demo o testing rápido.
  Future<String?> grabarYTranscribir({
    Duration duracion = const Duration(seconds: 5),
  }) async {
    final iniciado = await iniciarGrabacion();
    if (!iniciado) return null;

    await Future.delayed(duracion);

    final rutaArchivo = await detenerGrabacion();
    if (rutaArchivo == null) return null;

    final transcripcion = await transcribir(rutaArchivo);

    // Limpiar archivo temporal
    try {
      final f = File(rutaArchivo);
      if (await f.exists()) await f.delete();
    } catch (_) {}

    return transcripcion;
  }

  // ── Limpieza ───────────────────────────────────────────────────────────────

  Future<void> dispose() async {
    if (_grabando) await cancelarGrabacion();
    await _recorder.dispose();
  }
}
