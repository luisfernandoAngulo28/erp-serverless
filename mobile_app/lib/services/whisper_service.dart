import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:whisper_flutter_new/whisper_flutter_new.dart';

/// WhisperService — Transcripción local con whisper.cpp (sin internet).
///
/// whisper_flutter_new espera: ggml-base.bin / ggml-small.bin
/// Se aceptan todos los nombres que puede tener el archivo descargado
/// y se copian al directorio privado con el nombre correcto.
class WhisperService {
  // ── Mapeo: nombre en Descargas → (WhisperModel, nombre destino) ───────────
  static const _modelMap = [
    // Nombres estándar whisper.cpp
    _ModelEntry('ggml-base.bin',      WhisperModel.base,  'ggml-base.bin'),
    _ModelEntry('ggml-small.bin',     WhisperModel.small, 'ggml-small.bin'),
    // Nombres sin guion (ej: whisperbase.bin, whispersmall.bin)
    _ModelEntry('whisperbase.bin',    WhisperModel.base,  'ggml-base.bin'),
    _ModelEntry('whispersmall.bin',   WhisperModel.small, 'ggml-small.bin'),
    // Nombres con extensión .ggml
    _ModelEntry('whisper-base.ggml',  WhisperModel.base,  'ggml-base.bin'),
    _ModelEntry('whisper-small.ggml', WhisperModel.small, 'ggml-small.bin'),
    _ModelEntry('ggml-base.ggml',     WhisperModel.base,  'ggml-base.bin'),
    _ModelEntry('ggml-small.ggml',    WhisperModel.small, 'ggml-small.bin'),
  ];

  static const List<String> _searchDirs = [
    '/storage/emulated/0/Download',
    '/sdcard/Download',
    '/storage/emulated/0/Downloads',
    '/sdcard/Downloads',
  ];

  // ── Cache de modelo listo ─────────────────────────────────────────────────
  static WhisperModel? _modelCache;
  static String? _modelDirCache;

  // ── Umbrales VAD ──────────────────────────────────────────────────────────
  /// Volumen normalizado [0-1] por debajo del cual se considera silencio.
  static const double _umbralSilencio = 0.08;
  /// Tiempo continuo de silencio antes de detener automáticamente.
  static const Duration _duracionSilencio = Duration(milliseconds: 1400);
  /// Volumen mínimo que debe alcanzarse para considerar que hay voz real.
  /// Evita transcribir grabaciones con solo ruido de fondo.
  static const double _umbralRuido = 0.05;

  // ── Grabación ─────────────────────────────────────────────────────────────
  final AudioRecorder _recorder = AudioRecorder();
  bool _grabando = false;
  String? _archivoTemporal;

  // Estado interno VAD
  DateTime? _ultimaVoz;         // última vez que superó el umbral de silencio
  bool _vocDetectada = false;   // true si alguna vez se detectó voz real
  double _volumenPico = 0.0;    // pico de volumen en la grabación actual

  bool get estaGrabando => _grabando;
  String? get archivoTemporal => _archivoTemporal;

  void Function(bool grabando)? onEstadoGrabacion;
  void Function(double volumen)? onVolumen;
  /// Llamado cuando el VAD detecta silencio y detiene la grabación automáticamente.
  void Function()? onSilencioDetectado;

  // ── Detección y preparación del modelo ───────────────────────────────────

  /// Busca el modelo en Downloads, lo copia al dir privado con el nombre
  /// esperado por whisper_flutter_new y retorna (WhisperModel, modelDir).
  /// Retorna null si no hay ningún modelo disponible.
  static Future<({WhisperModel model, String dir})?> _prepararModelo() async {
    if (_modelCache != null && _modelDirCache != null) {
      return (model: _modelCache!, dir: _modelDirCache!);
    }

    final appDir = (await getApplicationSupportDirectory()).path;

    // 1. Verificar si ya están copiados
    for (final entry in _modelMap) {
      final destino = '$appDir/${entry.destName}';
      if (await File(destino).exists()) {
        _modelCache = entry.whisperModel;
        _modelDirCache = appDir;
        return (model: entry.whisperModel, dir: appDir);
      }
    }

    // 2. Buscar en Downloads y copiar
    for (final srcDir in _searchDirs) {
      for (final entry in _modelMap) {
        final origen = '$srcDir/${entry.srcName}';
        if (!await File(origen).exists()) continue;

        final destino = '$appDir/${entry.destName}';
        await File(origen).copy(destino);
        _modelCache = entry.whisperModel;
        _modelDirCache = appDir;
        return (model: entry.whisperModel, dir: appDir);
      }
    }

    return null; // no encontrado
  }

  /// true si hay modelo disponible (ya copiado o en Downloads).
  static Future<bool> modeloDisponible() async {
    final resultado = await _prepararModelo();
    return resultado != null;
  }

  // ── Permisos ──────────────────────────────────────────────────────────────

  static Future<bool> solicitarPermisos() async {
    final status = await Permission.microphone.request();
    return status.isGranted;
  }

  static Future<bool> estaDisponible() async {
    final tienePermiso = await Permission.microphone.isGranted;
    if (!tienePermiso) return false;
    return await AudioRecorder().hasPermission();
  }

  // ── Grabación de audio ────────────────────────────────────────────────────

  Future<bool> iniciarGrabacion() async {
    if (_grabando) return false;

    final tienePermiso = await _recorder.hasPermission();
    if (!tienePermiso) {
      final concedido = await solicitarPermisos();
      if (!concedido) return false;
    }

    // Resetear estado VAD
    _ultimaVoz = DateTime.now();
    _vocDetectada = false;
    _volumenPico = 0.0;

    final dir = await getTemporaryDirectory();
    _archivoTemporal =
        '${dir.path}/whisper_input_${DateTime.now().millisecondsSinceEpoch}.wav';
    // whisper.cpp requiere WAV 16kHz mono
    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
        bitRate: 128000,
      ),
      path: _archivoTemporal!,
    );

    _grabando = true;
    onEstadoGrabacion?.call(true);
    _iniciarMonitoreoVolumen();
    return true;
  }

  Future<String?> detenerGrabacion() async {
    if (!_grabando) return null;
    final ruta = await _recorder.stop();
    _grabando = false;
    onEstadoGrabacion?.call(false);
    return ruta ?? _archivoTemporal;
  }

  Future<void> cancelarGrabacion() async {
    if (!_grabando) return;
    await _recorder.cancel();
    _grabando = false;
    onEstadoGrabacion?.call(false);
    if (_archivoTemporal != null) {
      try {
        final f = File(_archivoTemporal!);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  void _iniciarMonitoreoVolumen() {
    Timer.periodic(const Duration(milliseconds: 100), (timer) async {
      if (!_grabando) {
        timer.cancel();
        return;
      }
      try {
        final amp = await _recorder.getAmplitude();
        final volumen = ((amp.current + 60) / 60).clamp(0.0, 1.0);
        onVolumen?.call(volumen);

        // Actualizar pico de volumen (para noise gate)
        if (volumen > _volumenPico) _volumenPico = volumen;

        if (volumen >= _umbralSilencio) {
          // Hay voz activa
          _ultimaVoz = DateTime.now();
          _vocDetectada = true;
        } else {
          // Silencio: comprobar si ya pasó el tiempo umbral
          final tiempoSilencio = DateTime.now().difference(_ultimaVoz!);
          if (_vocDetectada && tiempoSilencio >= _duracionSilencio) {
            timer.cancel();
            // Detener PRIMERO para que el recorder haga flush del WAV a disco.
            // Solo después notificar a la UI — así el archivo está completo
            // cuando _transcribirUltimaGrabacion() lo lea.
            if (!_grabando) return; // usuario ya detuvo manualmente
            await detenerGrabacion();
            onSilencioDetectado?.call();
          }
        }
      } catch (_) {}
    });
  }

  // ── Transcripción local ───────────────────────────────────────────────────

  /// Transcribe [rutaArchivo] con el modelo .ggml local (sin internet).
  /// Retorna null si el audio no supera el umbral de ruido (grabación vacía).
  Future<String?> transcribir(String rutaArchivo) async {
    final archivo = File(rutaArchivo);
    if (!await archivo.exists()) return null;

    // Noise gate: si el pico de volumen nunca superó el umbral, es ruido de fondo
    if (_volumenPico < _umbralRuido) return null;

    final modeloInfo = await _prepararModelo();
    if (modeloInfo == null) {
      throw Exception(
        'No se encontró modelo Whisper.\n'
        'Descarga whisper-base.ggml o whisper-small.ggml en tu carpeta Descargas.',
      );
    }

    final whisper = Whisper(
      model: modeloInfo.model,
      modelDir: modeloInfo.dir,
    );

    final result = await whisper.transcribe(
      transcribeRequest: TranscribeRequest(
        audio: rutaArchivo,
        isTranslate: false,
        language: 'es',
      ),
    );

    return result.text.trim();
  }

  /// Graba [duracion] segundos y retorna la transcripción.
  Future<String?> grabarYTranscribir({
    Duration duracion = const Duration(seconds: 5),
  }) async {
    final iniciado = await iniciarGrabacion();
    if (!iniciado) return null;

    await Future.delayed(duracion);

    final rutaArchivo = await detenerGrabacion();
    if (rutaArchivo == null) return null;

    final transcripcion = await transcribir(rutaArchivo);

    try {
      final f = File(rutaArchivo);
      if (await f.exists()) await f.delete();
    } catch (_) {}

    return transcripcion;
  }

  // ── Limpieza ──────────────────────────────────────────────────────────────

  Future<void> dispose() async {
    if (_grabando) await cancelarGrabacion();
    await _recorder.dispose();
  }
}

/// Entrada del mapa de modelos.
class _ModelEntry {
  final String srcName;
  final WhisperModel whisperModel;
  final String destName;
  const _ModelEntry(this.srcName, this.whisperModel, this.destName);
}
